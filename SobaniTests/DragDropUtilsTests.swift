import AppKit
import Testing
@testable import Sobani

/// サポート対象の画像フォーマット判定を検証するテスト
@Suite @MainActor struct DragDropUtilsTests {
    @Test func emptyPasteboardHasNoDropImage() {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(DragDropUtils.firstImageURL(from: pasteboard) == nil)
    }

    // MARK: - isSupportedImageURL Parameterized Tests

    /// サポート対象の各拡張子がtrueを返すことを検証
    @Test(arguments: ["png", "jpg", "jpeg", "gif", "tiff", "heic"])
    func isSupportedImageURL_SupportedFormats(ext: String) {
        #expect(DragDropUtils.isSupportedImageURL(URL.temporaryDirectory.appendingPathComponent("test.\(ext)")))
    }

    /// 非サポート形式がfalseを返すことを検証
    @Test(arguments: ["txt", "pdf", "svg", "bmp"])
    func isSupportedImageURL_UnsupportedFormats(ext: String) {
        #expect(!DragDropUtils.isSupportedImageURL(URL.temporaryDirectory.appendingPathComponent("test.\(ext)")))
    }

    /// 拡張子の大文字小文字を区別しないことを検証
    @Test(arguments: ["PNG", "Jpeg", "HEIC"])
    func isSupportedImageURL_CaseInsensitive(ext: String) {
        #expect(DragDropUtils.isSupportedImageURL(URL.temporaryDirectory.appendingPathComponent("test.\(ext)")))
    }

    // MARK: - filterSupportedImages Tests

    /// 全サポート形式のURLが全件返されることを検証
    @Test func filterSupportedImages_AllSupported() {
        let urls = ["a.png", "b.jpeg", "c.gif", "d.tiff", "e.heic", "f.jpg"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = DragDropUtils.filterSupportedImages(urls, limit: urls.count).accepted
        #expect(result.count == 6)
    }

    /// サポート・非サポート混在時にサポートのみ返されることを検証
    @Test func filterSupportedImages_MixedFormats() {
        let urls = ["a.png", "b.txt", "c.gif", "d.pdf"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = DragDropUtils.filterSupportedImages(urls, limit: 2).accepted
        #expect(result.count == 2)
        #expect(result[0].lastPathComponent == "a.png")
        #expect(result[1].lastPathComponent == "c.gif")
    }

    /// 空配列入力で空配列が返されることを検証
    @Test func filterSupportedImages_EmptyArray() {
        let result = DragDropUtils.filterSupportedImages([], limit: 1).accepted
        #expect(result.isEmpty)
    }

    /// 全非サポート形式で空配列が返されることを検証
    @Test func filterSupportedImages_AllUnsupported() {
        let urls = ["a.txt", "b.pdf", "c.svg"].map { URL.temporaryDirectory.appendingPathComponent($0) }
        let result = DragDropUtils.filterSupportedImages(urls, limit: 1).accepted
        #expect(result.isEmpty)
    }

    // MARK: - isSupportedImageURL Edge Cases

    /// 拡張子なしURLがfalseを返すことを検証
    @Test func isSupportedImageURL_NoExtension() {
        #expect(!DragDropUtils.isSupportedImageURL(URL.temporaryDirectory.appendingPathComponent("imagefile")))
    }

    /// 二重拡張子(test.png.txt)がfalseを返すことを検証
    @Test func isSupportedImageURL_DoubleExtension() {
        #expect(!DragDropUtils.isSupportedImageURL(URL.temporaryDirectory.appendingPathComponent("test.png.txt")))
    }

    /// 隠しファイル(.hidden.png)がtrueを返すことを検証
    @Test func isSupportedImageURL_HiddenFile() {
        #expect(DragDropUtils.isSupportedImageURL(URL.temporaryDirectory.appendingPathComponent(".hidden.png")))
    }
}
