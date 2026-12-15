import AppKit
import Testing
@testable import Sobani

@Suite("AppDelegate+Services テスト")
struct AppDelegateServicesTests {
    @Test(arguments: [0, -1])
    func nonPositiveLimitSkipsOnlyImages(limit: Int) {
        let urls = ["a.png", "b.pdf", "c.jpg"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = AppDelegate.extractImageURLsFromService(urls, maxCount: limit)
        #expect(result.imageURLs?.isEmpty == true)
        #expect(result.skippedCount == 2)
    }

    @Test @MainActor func serviceIgnoresNonImagePasteboardItems() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let delegate = AppDelegate()
        delegate.presentAlert = { _ in
            Issue.record("非対応形式の通知はサービス呼び出し側に返す")
            return .alertFirstButtonReturn
        }
        let url = URL.temporaryDirectory.appendingPathComponent("document.pdf")
        board.declareTypes([.fileURL], owner: nil)
        try #require(board.setString(url.absoluteString, forType: .fileURL))
        #expect(DragDropUtils.fileURLs(from: board, imagesOnly: false) == [url])
        delegate.openImageInSobani(board, userData: nil, error: nil)
        #expect(delegate.zOrderedWindows.isEmpty)
    }

    @Test("nil の場合はエラーを返す")
    func extractImageURLs_nil() {
        let result = AppDelegate.extractImageURLsFromService(nil)
        #expect(result.imageURLs == nil)
        #expect(result.errorMessage == L("service.error.no_file_urls"))
    }

    @Test("空配列の場合はエラーを返す")
    func extractImageURLs_empty() {
        let result = AppDelegate.extractImageURLsFromService([])
        #expect(result.imageURLs == nil)
        #expect(result.errorMessage == L("service.error.no_supported_images"))
    }

    @Test("非画像ファイルのみの場合はエラーを返す")
    func extractImageURLs_noSupportedImages() {
        let urls = ["document.pdf", "readme.txt"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = AppDelegate.extractImageURLsFromService(urls)
        #expect(result.imageURLs == nil)
        #expect(result.errorMessage == L("service.error.no_supported_images"))
    }

    @Test("PNG ファイルを正しく抽出する")
    func extractImageURLs_png() {
        let urls = [URL.temporaryDirectory.appendingPathComponent("image.png")]
        let result = AppDelegate.extractImageURLsFromService(urls)
        #expect(result.errorMessage == nil)
        #expect(result.imageURLs?.count == 1)
        #expect(result.imageURLs?[0].lastPathComponent == "image.png")
    }

    @Test("複数の画像フォーマットを正しく抽出する")
    func extractImageURLs_multipleFormats() {
        let urls = ["photo.jpg", "icon.png", "anim.gif", "doc.pdf"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = AppDelegate.extractImageURLsFromService(urls)
        #expect(result.errorMessage == nil)
        #expect(result.imageURLs?.count == 3)
    }

    @Test("HEIC フォーマットも対応している")
    func extractImageURLs_heic() {
        let urls = [URL.temporaryDirectory.appendingPathComponent("photo.heic")]
        let result = AppDelegate.extractImageURLsFromService(urls)
        #expect(result.errorMessage == nil)
        #expect(result.imageURLs?.count == 1)
    }

    @Test("TIFF フォーマットも対応している")
    func extractImageURLs_tiff() {
        let urls = [URL.temporaryDirectory.appendingPathComponent("photo.tiff")]
        let result = AppDelegate.extractImageURLsFromService(urls)
        #expect(result.errorMessage == nil)
        #expect(result.imageURLs?.count == 1)
    }

    @Test("上限を超えた画像は除外され、除外数を返す")
    func extractImageURLs_capsCount() {
        let maxCount = AppConstants.maxServiceImageCount
        let urls = (0..<(maxCount + 5)).map { URL.temporaryDirectory.appendingPathComponent("image\($0).png") }
        let result = AppDelegate.extractImageURLsFromService(urls)
        #expect(result.errorMessage == nil)
        #expect(result.imageURLs?.count == maxCount)
        #expect(result.imageURLs?.first?.lastPathComponent == "image0.png")
        #expect(result.skippedCount == 5)
    }

    @Test("上限以内なら除外しない")
    func extractImageURLs_withinLimitSkipsNothing() {
        let urls = ["a.png", "b.pdf"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = AppDelegate.extractImageURLsFromService(urls, maxCount: 1)
        #expect(result.imageURLs?.count == 1)
        #expect(result.skippedCount == 0)
    }

    @Test("エラーメッセージがローカライズされている")
    func errorMessagesAreLocalized() {
        for key in ["service.error.no_file_urls", "service.error.no_supported_images", "service.error.registration_failed"] {
            #expect(L(key) != key)
        }
    }
}

extension WindowSessionTests {
    @Test func serviceAndNewWindowMenuUseTheSameImageLibrary() throws {
        session.imageManager = images
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let source = directory.appendingPathComponent("service.png")
        try createTestPNGData().write(to: source)
        board.declareTypes([.fileURL], owner: nil)
        try #require(board.setString(source.absoluteString, forType: .fileURL))
        session.openImageInSobani(board, userData: nil, error: nil)
        #expect(session.zOrderedWindows.map(\.displayName) == ["service.png"])
        #expect(images.registeredImageNames() == ["service.png"])

        let menu = NSMenu()
        let add = session.buildNewWindowMenuItem()
        menu.addItem(add)
        let submenu = try #require(add.submenu)
        session.menuNeedsUpdate(submenu)
        let item = try #require(submenu.items.first { $0.representedObject as? String == "service.png" })
        submenu.performActionForItem(at: submenu.index(of: item))
        #expect(session.zOrderedWindows.map(\.displayName) == ["service.png", "service.png"])
        #expect(session.zOrderedWindows.allSatisfy { $0.imageManager === images })
        #expect(images.registeredImageNames() == ["service.png"])
    }

    @Test func serviceDoesNotRegisterFilesBeyondTheLimitWhenEarlierImagesFail() throws {
        session.imageManager = images
        let skipped = directory.appendingPathComponent("skipped.png")
        try createTestPNGData().write(to: skipped)
        let missing = (0..<AppConstants.maxServiceImageCount).map { directory.appendingPathComponent("missing-\($0).png") }
        let result = session.registerServiceImages(missing + [skipped])
        #expect(result == L("service.error.registration_failed"))
        #expect(images.registeredImageNames().isEmpty)
        #expect(session.zOrderedWindows.isEmpty)
    }

    @Test func serviceReportsFailuresWithoutOpeningExtraWindows() throws {
        session.imageManager = images
        let source = directory.appendingPathComponent("valid.png")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try createTestPNGData().write(to: source)
        let missing = directory.appendingPathComponent("missing.png")
        var warnings: [String] = []
        session.presentAlert = { alert in
            warnings.append(alert.informativeText)
            return .alertFirstButtonReturn
        }
        #expect(session.registerServiceImages([missing]) == L("service.error.registration_failed"))
        #expect(warnings.isEmpty)
        #expect(session.zOrderedWindows.isEmpty)
        #expect(session.registerServiceImages([source, missing]) == nil)
        #expect(session.zOrderedWindows.map(\.displayName) == ["valid.png"])
        #expect(warnings.count == 1)
        #expect(warnings.first?.hasPrefix("missing.png\n\n") == true)
    }
}
