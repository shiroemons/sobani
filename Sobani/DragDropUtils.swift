import Cocoa
import UniformTypeIdentifiers

@MainActor
enum DragDropUtils {
    static func firstImageURL(from pasteboard: NSPasteboard) -> URL? {
        // NSURL はドラッグ&ドロップ API に必要
        // swiftlint:disable legacy_objc_type
        guard let items = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [
                .urlReadingFileURLsOnly: true,
                .urlReadingContentsConformToTypes: [UTType.image.identifier]
            ]
        ) as? [URL] else { return nil }
        // swiftlint:enable legacy_objc_type
        return items.first(where: isSupportedImageURL)
    }

    nonisolated static func filterSupportedImages(_ urls: [URL]) -> [URL] {
        urls.filter { isSupportedImageURL($0) }
    }

    nonisolated static func isSupportedImageURL(_ url: URL) -> Bool {
        ImageManager.isSupportedExtension(url.pathExtension)
    }
}
