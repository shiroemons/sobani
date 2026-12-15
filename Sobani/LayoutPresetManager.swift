import Cocoa
import CryptoKit
import os.log

// MARK: - Layout Preset

struct LayoutPreset: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    var name: String
    let createdAt: Date
    let states: [WindowState]

    /// 保存順は背面から。管理画面の選択・一覧・サムネイルは前面から数える。
    var frontToBackStates: ReversedCollection<[WindowState]> { states.reversed() }

    func state(atFrontIndex index: Int) -> WindowState {
        states[states.count - 1 - index]
    }

    func selectionAfterReload(from previous: [Self], to current: [Self]) -> Self? {
        let candidates = current.filter { $0.id == id }
        if let exact = candidates.first(where: { $0.name == name }) { return exact }
        // 旧版のリネーム失敗で ID が重複した場合は、削除後に別のレイアウトへ切り替えない。
        guard candidates.count == 1, previous.lazy.filter({ $0.id == id }).count == 1 else { return nil }
        return candidates.first
    }

    // 旧形式のファイルも読み込むたびに選択やサムネイルの識別子が変わらないようにする。
    private static func legacyID(name: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(name.utf8)))
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .name)
        self.name = name
        self.id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? Self.legacyID(name: name)
        self.createdAt = try container.decode(Date.self, forKey: .createdAt)
        self.states = try container.decode([WindowState].self, forKey: .states)
    }

    init(id: UUID = UUID(), name: String, createdAt: Date, states: [WindowState]) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.states = states
    }
}

// MARK: - Layout Preset Manager

@MainActor
final class LayoutPresetManager {
    static let shared = LayoutPresetManager()
    private let logger = Logger(category: "LayoutPresetManager")
    private var cachedPresets: [LayoutPreset]?
    let layoutsDirectoryURL: URL?

    /// テストDI用。プロダクションコードでは `shared` を使用すること。
    init(baseDirectory: URL? = nil) {
        if let appDir = AppSupportDirectory.url(baseDirectory: baseDirectory, logger: logger) {
            self.layoutsDirectoryURL = AppSupportDirectory.ensureSubdirectory(
                "layouts", in: appDir, logger: logger
            )
        } else {
            self.layoutsDirectoryURL = nil
        }
    }

    /// キャッシュを破棄し、`notify` が true なら `layoutPresetsDidChange` を通知する（object は self）。
    private func invalidateCache(notify: Bool = true) {
        cachedPresets = nil
        guard notify else { return }
        NotificationCenter.default.post(name: AppConstants.layoutPresetsDidChange, object: self)
    }

    /// ユーザー入力のプリセット名を正規化する（前後の空白・改行を除去）。空になる場合は nil。
    ///
    /// メニュー・管理パネルなど、プリセット名を受け取るすべての経路でこの関数を通すこと。
    nonisolated static func normalizedName(_ name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 2つの URL がファイルシステム上の同一ファイルを指すか。
    ///
    /// 大文字小文字を区別しない APFS や Unicode 正規化の違いでは、文字列が異なっても同じファイルになる。
    nonisolated static func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let key: Set<URLResourceKey> = [.fileResourceIdentifierKey]
        guard let lhsID = try? lhs.resourceValues(forKeys: key).fileResourceIdentifier,
              let rhsID = try? rhs.resourceValues(forKeys: key).fileResourceIdentifier else {
            return false
        }
        return lhsID.isEqual(rhsID)
    }

    private func sanitizedFileName(for name: String) -> String {
        PathSanitizer.safeName(from: name) ?? "unnamed"
    }

    private func presetFileURL(for name: String) -> URL? {
        guard let layoutsDir = layoutsDirectoryURL else { return nil }
        let fileName = sanitizedFileName(for: name) + ".json"
        return layoutsDir.appendingPathComponent(fileName)
    }

    /// - Parameter notify: false なら変更を通知しない（続けて別の変更を行い、最後にまとめて通知する場合）。
    /// - Returns: ファイルへの書き込みに成功したか。
    @discardableResult
    private func persistPreset(_ preset: LayoutPreset, notify: Bool = true) -> Bool {
        guard let url = presetFileURL(for: preset.name) else { return false }
        let sanitized = LayoutPreset(
            id: preset.id, name: preset.name, createdAt: preset.createdAt,
            states: WindowState.sanitizedForPersistence(preset.states, logger: logger)
        )
        let saved = JSONPersistence.save(
            sanitized, to: url, logger: logger,
            errorMessage: "Failed to persist layout preset"
        ) {
            $0.dateEncodingStrategy = .iso8601
        }
        guard saved else { return false }
        invalidateCache(notify: notify)
        return true
    }

    @discardableResult
    func savePreset(name: String, states: [WindowState], allowOverwrite: Bool = true) -> Bool {
        if presetExists(named: name), !allowOverwrite || loadPreset(named: name) == nil { return false }
        let preset = LayoutPreset(name: name, createdAt: Date(), states: states)
        return persistPreset(preset)
    }

    @discardableResult
    func updatePreset(_ preset: LayoutPreset, states: [WindowState]) -> Bool {
        guard !states.isEmpty else { return false }
        // 適用・削除と異なり、更新は確認中に保存された新しい配置を失わせる。
        guard currentPreset(for: preset)?.states == preset.states else {
            invalidateCache()
            return false
        }
        let updated = LayoutPreset(
            id: preset.id, name: preset.name, createdAt: preset.createdAt, states: states
        )
        return persistPreset(updated)
    }

    func loadPresets() -> [LayoutPreset] {
        if let cached = cachedPresets {
            return cached
        }
        guard let layoutsDir = layoutsDirectoryURL else { return [] }
        let fm = FileManager.default
        let files: [String]
        do {
            files = try fm.contentsOfDirectory(atPath: layoutsDir.path)
        } catch {
            logger.error("Failed to list layouts directory at \(layoutsDir.path): \(error.localizedDescription)")
            return []
        }
        var presets: [String: LayoutPreset] = [:]
        for file in files.sorted() where file.hasSuffix(".json") {
            let url = layoutsDir.appendingPathComponent(file)
            if let preset = JSONPersistence.load(
                LayoutPreset.self,
                from: url,
                logger: logger,
                errorMessage: "Skipping invalid layout file \(file)",
                configure: { $0.dateDecodingStrategy = .iso8601 }
            ) {
                // 複製を別名のまま残しても、正規ファイルの削除後に一覧へ復活させない。
                guard let canonical = presetFileURL(for: preset.name),
                      file == canonical.lastPathComponent || Self.isSameFile(url, canonical) else { continue }
                presets[preset.name] = preset
            }
        }
        let result = presets.values.sorted {
            $0.createdAt == $1.createdAt ? $0.name < $1.name : $0.createdAt > $1.createdAt
        }
        cachedPresets = result
        return result
    }

    func loadPreset(named name: String) -> LayoutPreset? {
        guard let url = presetFileURL(for: name) else { return nil }
        let preset = JSONPersistence.load(
            LayoutPreset.self,
            from: url,
            logger: logger,
            errorMessage: "Failed to load layout preset '\(name)'",
            configure: { $0.dateDecodingStrategy = .iso8601 }
        )
        return preset?.name == name ? preset : nil
    }

    /// 選択後の更新は反映し、削除後に同じ名前で作り直されたレイアウトは操作しない。
    func currentPreset(for selection: LayoutPreset) -> LayoutPreset? {
        guard let current = loadPreset(named: selection.name), current.id == selection.id else { return nil }
        return current
    }

    func countPresets(using imageName: String, in manager: ImageManager = .shared) -> Int {
        var matches = [imageName: true]
        return loadPresets().lazy.filter { preset in
            preset.states.contains { state in
                if let result = matches[state.imageName] { return result }
                let result = manager.registeredImageURL(named: state.imageName)?.lastPathComponent == imageName
                matches[state.imageName] = result
                return result
            }
        }.count
    }

    @discardableResult
    func deletePreset(named name: String) -> Bool {
        guard let preset = loadPreset(named: name) else { return false }
        return deletePreset(preset) != nil
    }

    /// 確認中に内容だけが更新された場合、実際に削除した版を取り消しに使う。
    func deletePreset(_ preset: LayoutPreset) -> LayoutPreset? {
        guard let url = presetFileURL(for: preset.name),
              let current = currentPreset(for: preset) else { return nil }
        do {
            try FileManager.default.removeItem(at: url)
            invalidateCache()
            return current
        } catch {
            logger.error("Failed to delete layout preset '\(preset.name)': \(error.localizedDescription)")
            return nil
        }
    }

    @discardableResult
    func restorePreset(_ preset: LayoutPreset) -> Bool {
        guard !presetExists(named: preset.name), !loadPresets().contains(where: { $0.id == preset.id }) else { return false }
        return persistPreset(preset)
    }

    func presetExists(named name: String) -> Bool {
        guard let url = presetFileURL(for: name) else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    /// `name` で保存すると、`excluded` 以外の既存プリセットを上書きしてしまうかを返す。
    ///
    /// リネーム時に自分自身（大文字小文字だけの変更など、同じファイルに解決される名前）を
    /// 「既存」と誤判定しないために使う。
    func presetExists(named name: String, excluding excluded: String?) -> Bool {
        guard presetExists(named: name) else { return false }
        guard let excluded,
              let url = presetFileURL(for: name),
              let excludedURL = presetFileURL(for: excluded) else { return true }
        return !Self.isSameFile(url, excludedURL)
    }

    func renamePreset(from oldName: String, to newName: String) -> Bool {
        guard let preset = loadPreset(named: oldName) else { return false }
        return renamePreset(preset, to: newName)
    }

    func renamePreset(_ preset: LayoutPreset, to newName: String, allowOverwrite: Bool = true) -> Bool {
        let oldName = preset.name
        guard let oldPreset = currentPreset(for: preset),
              let newURL = presetFileURL(for: newName) else { return false }
        let replacing = presetExists(named: newName, excluding: oldName)
        if replacing, !allowOverwrite || loadPreset(named: newName) == nil { return false }
        let previousData: Data?
        do {
            previousData = replacing ? try Data(contentsOf: newURL) : nil
        } catch {
            logger.error("Failed to back up rename target: \(error.localizedDescription)")
            return false
        }
        let renamedPreset = LayoutPreset(
            id: oldPreset.id, name: newName,
            createdAt: oldPreset.createdAt, states: oldPreset.states
        )
        // 新旧のファイルが両方ある途中の状態を通知しないよう、旧ファイルの削除後にまとめて通知する
        guard persistPreset(renamedPreset, notify: false) else { return false }
        // 大文字小文字だけの変更などで新旧が同じファイルに解決される場合、削除すると唯一のファイルが消える
        if sanitizedFileName(for: oldName) != sanitizedFileName(for: newName),
           let oldURL = presetFileURL(for: oldName),
           !Self.isSameFile(oldURL, newURL) {
            guard removeOriginal(oldURL, replacement: newURL, backup: previousData) else { return false }
        }
        invalidateCache()
        return true
    }

    private func removeOriginal(_ url: URL, replacement: URL, backup: Data?) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            logger.warning("Failed to remove old preset: \(error.localizedDescription)")
            do {
                if let backup {
                    try backup.write(to: replacement, options: .atomic)
                } else {
                    try FileManager.default.removeItem(at: replacement)
                }
            } catch {
                logger.error("Failed to roll back rename: \(error.localizedDescription)")
                invalidateCache()
            }
            return false
        }
    }
}
