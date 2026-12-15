import Cocoa
import UniformTypeIdentifiers

@MainActor
enum DragDropUtils {
    static func firstImageURL(from pasteboard: NSPasteboard) -> URL? {
        fileURLs(from: pasteboard, imagesOnly: true)?.first(where: isSupportedImageURL)
    }

    static func fileURLs(from pasteboard: NSPasteboard, imagesOnly: Bool) -> [URL]? {
        var options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if imagesOnly { options[.urlReadingContentsConformToTypes] = [UTType.image.identifier] }
        // NSPasteboard の読み取りクラスには NSURL が必要。
        // swiftlint:disable:next legacy_objc_type
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
    }

    nonisolated static func filterSupportedImages(_ urls: [URL], limit: Int) -> (accepted: [URL], skipped: Int) {
        var accepted: [URL] = []
        var skipped = 0
        for url in urls where isSupportedImageURL(url) {
            if accepted.count < limit {
                accepted.append(url)
            } else {
                skipped += 1
            }
        }
        return (accepted, skipped)
    }

    nonisolated static func isSupportedImageURL(_ url: URL) -> Bool {
        ImageManager.isSupportedExtension(url.pathExtension)
    }
}
