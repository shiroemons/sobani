import AppKit
import Observation
import os.log

@MainActor @Observable
final class ImageSetLibrary {
    private let logger = Logger(category: "ImageSets")
    private let url: URL?
    private var blocked = false
    private(set) var collections: [ImageSet] = []
    var error: String?
    @ObservationIgnored var onUpdate: (() -> Void)?

    init(directory: URL?) {
        url = directory?.appendingPathComponent("image_sets.json")
        guard let url else {
            blocked = true
            return
        }
        let saved = JSONPersistence.load(
            [ImageSet].self, from: url, logger: logger, onUnrecoverableRead: { self.blocked = true }
        ) ?? []
        if saved.allSatisfy(\.isValid), Set(saved.map(\.id)).count == saved.count {
            collections = saved
        } else {
            blocked = true
        }
        if blocked { error = "画像セットを読み込めません。保存済みのデータを保護するため上書きを停止しました。" }
    }

    subscript(id: UUID?) -> ImageSet? { collections.first { $0.id == id } }

    @discardableResult
    func save(_ updated: [ImageSet]) -> Bool {
        guard !blocked, let url, updated.allSatisfy(\.isValid),
              Set(updated.map(\.id)).count == updated.count,
              JSONPersistence.save(updated, to: url, logger: logger) else {
            error = "画像セットを保存できませんでした。設定値と保存先を確認してください。"
            return false
        }
        collections = updated
        onUpdate?()
        return true
    }

    @discardableResult
    func put(_ set: ImageSet) -> Bool {
        var updated = collections
        if let index = updated.firstIndex(where: { $0.id == set.id }) {
            updated[index] = set
        } else {
            updated.append(set)
        }
        return save(updated)
    }

    func detach(file: String) -> Bool {
        var updated = collections
        for index in updated.indices {
            let removed = updated[index].items.filter { $0.file == file }
            updated[index].remove(Set(removed.map(\.id)))
        }
        return updated == collections || save(updated)
    }

    func uniqueName(_ proposed: String) -> String {
        var name = proposed
        var suffix = 2
        while collections.contains(where: { $0.name == name }) {
            name = "\(proposed) \(suffix)"
            suffix += 1
        }
        return name
    }
}

extension ImageSetLibrary {
    private struct Archive: Codable {
        let version: Int
        var set: ImageSet
        var images: [String: Data]
    }

    func export(_ set: ImageSet, to url: URL, images: ImageManager) throws {
        var archive = Archive(version: 1, set: set, images: [:])
        for item in set.items where archive.images[item.file] == nil {
            guard let file = images.registeredFile(named: item.file) else { throw CocoaError(.fileNoSuchFile) }
            archive.images[item.file] = try Data(contentsOf: file.url, options: .mappedIfSafe)
        }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(archive).write(to: url, options: .atomic)
    }

    func loadArchive(from url: URL, images: ImageManager) throws -> ImageSet {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let archive = try PropertyListDecoder().decode(Archive.self, from: data)
        guard archive.version == 1, archive.set.isValid else { throw CocoaError(.fileReadCorruptFile) }
        var set = archive.set
        set.id = UUID()
        set.name = uniqueName(set.name)
        var registered: [String: String] = [:]
        do {
            for index in set.items.indices {
                let name = set.items[index].file
                if registered[name] == nil {
                    guard let payload = archive.images[name], let added = images.registerArchivedImage(payload, name: name) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    registered[name] = added
                }
                if let added = registered[name] { set.items[index].file = added }
            }
            guard put(set) else { throw CocoaError(.fileWriteUnknown) }
            return set
        } catch {
            let leftover = registered.values.filter { !images.removeRegisteredImage(named: $0) }
            if !leftover.isEmpty {
                throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: "登録を取り消せなかった画像\n" + leftover.joined(separator: "\n")])
            }
            throw error
        }
    }
}
