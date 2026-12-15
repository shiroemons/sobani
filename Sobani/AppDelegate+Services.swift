import Cocoa
import os.log

// MARK: - NSServices Provider

private let servicesLogger = Logger(category: "AppDelegate+Services")

extension AppDelegate {
    struct ServiceURLResult {
        let imageURLs: [URL]?
        let errorMessage: String?
        /// 上限（`AppConstants.maxServiceImageCount`）を超えたため開かない画像の数
        var skippedCount = 0
    }

    /// サービス経由で受け取った URL 配列から対応画像を抽出する（上限を超えた分は除外する）
    nonisolated static func extractImageURLsFromService(
        _ urls: [URL]?,
        maxCount: Int = AppConstants.maxServiceImageCount
    ) -> ServiceURLResult {
        guard let urls else {
            return ServiceURLResult(imageURLs: nil, errorMessage: L("service.error.no_file_urls"))
        }
        let (accepted, skipped) = DragDropUtils.filterSupportedImages(urls, limit: maxCount)
        guard !accepted.isEmpty || skipped > 0 else {
            return ServiceURLResult(imageURLs: nil, errorMessage: L("service.error.no_supported_images"))
        }
        return ServiceURLResult(imageURLs: accepted, errorMessage: nil, skippedCount: skipped)
    }

    /// サービスは Info.plist の `NSServices` で宣言し、`servicesProvider` で受け取る。
    /// （`registerServicesMenuSendTypes` はサービスを「利用する」側の宣言のため、提供側では不要）
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard !Self.isRunningUnitTests else { return }
        NSApp.servicesProvider = self
    }

    // swiftlint:disable legacy_objc_type
    @objc func openImageInSobani(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        let urls = DragDropUtils.fileURLs(from: pboard, imagesOnly: false)
        if let message = registerServiceImages(urls) {
            error?.pointee = message as NSString
        }
    }
    // swiftlint:enable legacy_objc_type

    func registerServiceImages(_ urls: [URL]?, in manager: ImageManager = .shared) -> String? {
        let result = Self.extractImageURLsFromService(urls)
        guard let imageURLs = result.imageURLs else { return result.errorMessage }
        if result.skippedCount > 0 {
            servicesLogger.notice(
                "Service request exceeded the limit; skipped \(result.skippedCount, privacy: .public) images"
            )
        }
        NSApp.activate()
        let failedNames = registerImages(at: imageURLs, in: manager)
        if failedNames.count == imageURLs.count { return L("service.error.registration_failed") }
        if !failedNames.isEmpty {
            _ = presentAlert(ImageFileDialog.loadFailedAlert(fileNames: failedNames))
        }
        return nil
    }
}
