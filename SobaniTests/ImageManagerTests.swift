import AppKit
import Combine
import Foundation
import ImageIO
import Testing

@testable import Sobani

@MainActor func createTestPNGData() throws -> Data {
    let image = NSImage(size: NSSize(width: 10, height: 10))
    image.lockFocus()
    NSColor.red.setFill()
    NSRect(x: 0, y: 0, width: 10, height: 10).fill()
    image.unlockFocus()
    let tiffData = try #require(image.tiffRepresentation)
    let bitmap = try #require(NSBitmapImageRep(data: tiffData))
    return try #require(bitmap.representation(using: .png, properties: [:]))
}

/// 画像の登録・読み込み・削除、カスタムデフォルト画像の管理、サポート形式のフィルタリング、パストラバーサル防止を検証するテスト
@Suite @MainActor final class ImageManagerTests {
    let tempDirectory: URL
    let imageManager: ImageManager

    init() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: tempDirectory, withIntermediateDirectories: true
        )
        imageManager = ImageManager(baseDirectory: tempDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    // MARK: - Helpers

    @discardableResult
    private func createTestImageFile(named name: String, in directory: URL? = nil) throws -> URL {
        let dir = directory ?? tempDirectory
        let url = dir.appendingPathComponent(name)
        let data = try createTestPNGData()
        try data.write(to: url)
        return url
    }

    private func createSourceDirectory() throws -> URL {
        let sourceDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniTestsSource-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        return sourceDir
    }

}

extension ImageManagerTests {

    @Test func nestedBatchesNotifyOnceAndResumeImmediateNotifications() throws {
        let first = try createTestImageFile(named: "a.png")
        let second = try createTestImageFile(named: "b.png")
        var changes: [Set<String>] = []
        let subscription = imageManager.changedImageNames.sink { changes.append($0) }
        defer { subscription.cancel() }

        imageManager.batchingChanges {
            #expect(!imageManager.removeRegisteredImage(named: "missing.png"))
        }
        #expect(changes.isEmpty)
        imageManager.batchingChanges {
            imageManager.registerImage(from: first)
            imageManager.batchingChanges {
                imageManager.registerImage(from: second)
            }
            #expect(changes.isEmpty)
            #expect(imageManager.removeRegisteredImage(named: "a.png"))
        }
        #expect(changes == [["a.png", "b.png"]])
        #expect(imageManager.removeRegisteredImage(named: "b.png"))
        #expect(changes == [["a.png", "b.png"], ["b.png"]])
    }

    @Test(arguments: [1, 2, 3, 4, 5, 6, 7, 8])
    func squareImageAppliesOrientationBeforeEditing(_ orientation: Int) throws {
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 20, height: 20, transparentRight: true)
        let pixels = try #require(source.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let url = tempDirectory.appendingPathComponent("oriented.tiff")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.tiff" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, pixels, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        try #require(CGImageDestinationFinalize(destination))
        let name = try #require(imageManager.registerImage(from: url))
        let loaded = try #require(imageManager.image(named: name))
        let preview = try #require(imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: 10))
        for image in [loaded, preview] {
            let extracted = try #require(DraggableImageView.extractCGImage(from: image))
            let bitmap = NSBitmapImageRep(cgImage: extracted)
            let edge = bitmap.pixelsWide - 3
            let topLeft = try #require(bitmap.colorAt(x: 2, y: 2))
            let topRight = try #require(bitmap.colorAt(x: edge, y: 2))
            let bottomRight = try #require(bitmap.colorAt(x: edge, y: edge))
            let opaqueAtTopLeft = [1, 4, 5, 6].contains(orientation)
            #expect((topLeft.alphaComponent > 0.5) == opaqueAtTopLeft)
            #expect((bottomRight.alphaComponent > 0.5) != opaqueAtTopLeft)
            #expect((topRight.alphaComponent > 0.5) == [2, 3, 5, 6].contains(orientation))
        }
    }

    /// 空ディレクトリで空配列が返されることを検証
    @Test func registeredImageNames_EmptyDirectory() {
        let names = imageManager.registeredImageNames()
        #expect(names.isEmpty)
    }

    /// サポート外の拡張子がフィルタリングされることを検証
    @Test func registeredImageNames_FiltersUnsupportedExtensions() throws {
        let imagesDir = tempDirectory.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)

        try createTestImageFile(named: "test.png", in: imagesDir)
        try createTestImageFile(named: "test.jpg", in: imagesDir)
        try "not an image".write(
            to: imagesDir.appendingPathComponent("test.txt"), atomically: true, encoding: .utf8
        )
        try "not an image".write(
            to: imagesDir.appendingPathComponent("test.pdf"), atomically: true, encoding: .utf8
        )

        let names = imageManager.registeredImageNames()
        #expect(names == ["test.jpg", "test.png"])
    }

    /// 画像名がアルファベット順にソートされることを検証
    @Test func registeredImageNames_SortedAlphabetically() throws {
        let imagesDir = tempDirectory.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)

        try createTestImageFile(named: "charlie.png", in: imagesDir)
        try createTestImageFile(named: "alpha.png", in: imagesDir)
        try createTestImageFile(named: "bravo.png", in: imagesDir)

        let names = imageManager.registeredImageNames()
        #expect(names == ["alpha.png", "bravo.png", "charlie.png"])
    }

    // MARK: - registerImage Tests

    /// 画像ファイルがimagesディレクトリにコピーされることを検証
    @Test func registerImage_CopiesFile() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "myimage.png", in: sourceDir)

        let savedName = imageManager.registerImage(from: sourceURL)
        #expect(savedName == "myimage.png")

        let names = imageManager.registeredImageNames()
        #expect(names.contains("myimage.png"))
    }

    /// 重複ファイル名に連番サフィックスが付与されることを検証
    @Test func registerImage_UniqueNaming() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "duplicate.png", in: sourceDir)

        let name1 = imageManager.registerImage(from: sourceURL)
        #expect(name1 == "duplicate.png")

        let name2 = imageManager.registerImage(from: sourceURL)
        #expect(name2 == "duplicate_1.png")

        let name3 = imageManager.registerImage(from: sourceURL)
        #expect(name3 == "duplicate_2.png")
    }

    // MARK: - removeRegisteredImage Tests

    /// 登録済み画像が正しく削除されることを検証
    @Test func removeRegisteredImage_DeletesFile() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "todelete.png", in: sourceDir)
        imageManager.registerImage(from: sourceURL)

        #expect(imageManager.registeredImageNames().contains("todelete.png"))

        imageManager.removeRegisteredImage(named: "todelete.png")

        #expect(!imageManager.registeredImageNames().contains("todelete.png"))
    }

    // MARK: - loadRegisteredImage Tests

    /// 登録済み画像が正しく読み込まれることを検証
    @Test func loadRegisteredImage_ReturnsImage() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "loadme.png", in: sourceDir)
        imageManager.registerImage(from: sourceURL)

        let image = imageManager.loadRegisteredImage(named: "loadme.png")
        #expect(image != nil)
    }

    /// 存在しない画像名でnilが返されることを検証
    @Test func loadRegisteredImage_NonExistent_ReturnsNil() {
        let image = imageManager.loadRegisteredImage(named: "nonexistent.png")
        #expect(image == nil)
    }

    // MARK: - Custom Default Tests

    /// カスタムデフォルト画像が正しく設定されることを検証
    @Test func setCustomDefault_CreatesFile() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "default.png", in: sourceDir)

        #expect(!imageManager.hasCustomDefault)

        imageManager.setCustomDefault(from: sourceURL)

        #expect(imageManager.hasCustomDefault)

        let defaultURL = tempDirectory.appendingPathComponent("default.png")
        #expect(FileManager.default.fileExists(atPath: defaultURL.path))
    }

    /// カスタムデフォルト画像がリセットされることを検証
    @Test func resetCustomDefault_RemovesFile() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "default.png", in: sourceDir)
        imageManager.setCustomDefault(from: sourceURL)

        #expect(imageManager.hasCustomDefault)

        imageManager.resetCustomDefault()

        #expect(!imageManager.hasCustomDefault)
    }

    // MARK: - registerImage Extension Guard Tests

    /// 外部パスからの画像登録でコピーと名前返却が正しく動作することを検証
    @Test func registerImage_FromExternalPath_CopiesAndReturnsName() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "external.png", in: sourceDir)

        let savedName = imageManager.registerImage(from: sourceURL)
        #expect(savedName == "external.png")

        let names = imageManager.registeredImageNames()
        #expect(names.contains("external.png"))
    }

    /// 異なるソースからの同名画像に一意な名前が付与されることを検証
    @Test func registerImage_DuplicateFromDifferentSource_GetsUniqueName() throws {
        let sourceDir1 = try createSourceDirectory()
        let sourceDir2 = try createSourceDirectory()
        defer {
            try? FileManager.default.removeItem(at: sourceDir1)
            try? FileManager.default.removeItem(at: sourceDir2)
        }

        let sourceURL1 = try createTestImageFile(named: "photo.png", in: sourceDir1)
        let sourceURL2 = try createTestImageFile(named: "photo.png", in: sourceDir2)

        let name1 = imageManager.registerImage(from: sourceURL1)
        #expect(name1 == "photo.png")

        let name2 = imageManager.registerImage(from: sourceURL2)
        #expect(name2 == "photo_1.png")
    }

    /// サポート対象の拡張子で画像が正常に登録されることを検証
    @Test(arguments: ["png", "jpg", "jpeg", "gif", "tiff", "heic"])
    func registerImage_SupportedExtension_Succeeds(ext: String) throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let data = try createTestPNGData()
        let url = sourceDir.appendingPathComponent("testimage.\(ext)")
        try data.write(to: url)

        let result = imageManager.registerImage(from: url)
        #expect(result != nil, "拡張子 .\(ext) の登録が成功すべき")
        #expect(result == "testimage.\(ext)")
    }

    /// サポート外の拡張子でnilが返されることを検証
    @Test(arguments: ["txt", "pdf", "svg", "bmp", "webp"])
    func registerImage_UnsupportedExtension_ReturnsNil(ext: String) throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let url = sourceDir.appendingPathComponent("document.\(ext)")
        try "not an image".write(to: url, atomically: true, encoding: .utf8)

        let registered = imageManager.registerImage(from: url)
        #expect(registered == nil, "拡張子 .\(ext) の登録は拒否すべき")
    }

    // MARK: - Custom Default Tests

    /// hasCustomDefaultの状態遷移が正しいことを検証
    @Test func hasCustomDefault_Correctness() throws {
        #expect(!imageManager.hasCustomDefault)

        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "default.png", in: sourceDir)
        imageManager.setCustomDefault(from: sourceURL)
        #expect(imageManager.hasCustomDefault)

        imageManager.resetCustomDefault()
        #expect(!imageManager.hasCustomDefault)
    }

    // MARK: - [H-3] Path Traversal Prevention Tests

    /// パストラバーサルを含む画像名でnilが返されることを検証
    @Test func loadRegisteredImage_PathTraversal_ReturnsNil() {
        // "../" を含む名前では nil を返すことを確認
        #expect(imageManager.loadRegisteredImage(named: "../secret.png") == nil)
        #expect(imageManager.loadRegisteredImage(named: "../../etc/passwd") == nil)
        #expect(imageManager.loadRegisteredImage(named: "/etc/passwd") == nil)
        #expect(imageManager.loadRegisteredImage(named: "") == nil)
        #expect(imageManager.loadRegisteredImage(named: ".") == nil)
    }

    /// パストラバーサルでimagesディレクトリ外のファイルが削除されないことを検証
    @Test func removeRegisteredImage_PathTraversal_DoesNotDeleteOutsideDir() throws {
        // imagesDir の外にファイルを作成し、パストラバーサルで削除されないことを確認
        let outsideDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniTestsOutside-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: outsideDir) }

        let targetFile = outsideDir.appendingPathComponent("should_not_be_deleted.png")
        try? createTestPNGData().write(to: targetFile)

        // パストラバーサルを試みる
        let dirName = outsideDir.lastPathComponent
        let traversalName = "../SobaniTestsOutside-\(dirName)/should_not_be_deleted.png"
        imageManager.removeRegisteredImage(named: traversalName)

        // ファイルは削除されていないことを確認
        #expect(FileManager.default.fileExists(atPath: targetFile.path))
    }

    /// パストラバーサル防止後も正常なファイル名で画像が読み込めることを検証
    @Test func loadRegisteredImage_ValidName_ReturnsImage() throws {
        // 正常なファイル名は引き続き動作することを確認
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "valid.png", in: sourceDir)
        imageManager.registerImage(from: sourceURL)

        let image = imageManager.loadRegisteredImage(named: "valid.png")
        #expect(image != nil)
    }

    // MARK: - Copy Failure Tests

    /// 存在しないソースからの登録でnilが返されることを検証
    @Test func registerImage_CopyFailure_ReturnsNil() {
        // 存在しないソースからのコピーは nil を返すことを確認
        let nonexistentURL = tempDirectory.appendingPathComponent("nonexistent.png")
        let result = imageManager.registerImage(from: nonexistentURL)
        #expect(result == nil)
    }

    // MARK: - registerImage(NSImage) Tests

    /// 有効なNSImageの直接登録でファイル名が返されることを検証
    @Test func registerImage_NSImage_ValidImage_ReturnsFileName() throws {
        let image = NSImage(size: NSSize(width: 10, height: 10))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 10, height: 10).fill()
        image.unlockFocus()

        let result = imageManager.registerImage(image, name: "direct_image.png")
        #expect(result != nil)
        #expect(result == "direct_image.png")

        let names = imageManager.registeredImageNames()
        #expect(names.contains("direct_image.png"))
    }

    /// パストラバーサルや無効なnameでNSImage直接登録がnilを返すことを検証
    @Test func registerImage_NSImage_PathTraversal_ReturnsNil() {
        let image = NSImage(size: NSSize(width: 10, height: 10))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 10, height: 10).fill()
        image.unlockFocus()

        // 空文字列と "." は PathSanitizer が拒否するため nil
        #expect(imageManager.registerImage(image, name: "") == nil)
        #expect(imageManager.registerImage(image, name: ".") == nil)
        // "../secret.png" は PathSanitizer がサニタイズして "secret.png" として保存する
        // （パストラバーサルは防止されるが、サニタイズ後の名前で登録される）
    }

    // MARK: - Cache Tests

    /// registeredImageNames()が同一オブジェクトを返すことでキャッシュが機能していることを検証
    @Test func registeredImageNames_Cache_ReturnsSameResult() throws {
        let imagesDir = tempDirectory.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try createTestImageFile(named: "cache_test.png", in: imagesDir)

        let first = imageManager.registeredImageNames()
        let second = imageManager.registeredImageNames()
        #expect(first == second)
    }

    /// registerImage後にキャッシュがクリアされ最新の一覧が返されることを検証
    @Test func registeredImageNames_Cache_InvalidatedOnRegister() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let beforeNames = imageManager.registeredImageNames()
        #expect(beforeNames.isEmpty)

        let sourceURL = try createTestImageFile(named: "new_image.png", in: sourceDir)
        imageManager.registerImage(from: sourceURL)

        let afterNames = imageManager.registeredImageNames()
        #expect(afterNames.contains("new_image.png"))
    }

    /// removeRegisteredImage後にキャッシュがクリアされ最新の一覧が返されることを検証
    @Test func registeredImageNames_Cache_InvalidatedOnRemove() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "to_remove.png", in: sourceDir)
        imageManager.registerImage(from: sourceURL)
        #expect(imageManager.registeredImageNames().contains("to_remove.png"))

        imageManager.removeRegisteredImage(named: "to_remove.png")
        #expect(!imageManager.registeredImageNames().contains("to_remove.png"))
    }

    /// registerImage(NSImage)後にキャッシュがクリアされ最新の一覧が返されることを検証
    @Test func registeredImageNames_Cache_InvalidatedOnRegisterNSImage() throws {
        let beforeNames = imageManager.registeredImageNames()
        #expect(beforeNames.isEmpty)

        let image = NSImage(size: NSSize(width: 10, height: 10))
        image.lockFocus()
        NSColor.green.setFill()
        NSRect(x: 0, y: 0, width: 10, height: 10).fill()
        image.unlockFocus()
        imageManager.registerImage(image, name: "nsimage_cache.png")

        let afterNames = imageManager.registeredImageNames()
        #expect(afterNames.contains("nsimage_cache.png"))
    }

    // MARK: - Incremental Cache Update Tests

    @Test func reopeningMenuReflectsExternalMovesAndInterleavedRegistrations() throws {
        let delegate = AppDelegate()
        let parent = delegate.buildNewWindowMenuItem()
        let menu = NSMenu()
        menu.addItem(parent)
        let submenu = try #require(parent.submenu)
        func names() -> [String] {
            delegate.updateStatusSubmenu(submenu, imageNames: imageManager.registeredImageNames)
            return submenu.items.compactMap { $0.representedObject as? String }
        }

        let data = try createTestPNGData()
        let name = try #require(imageManager.registerPNGData(data, name: "b.png"))
        let source = try #require(imageManager.registeredImageURL(named: name))
        #expect(names() == [name])
        let moved = tempDirectory.appendingPathComponent(name)
        try FileManager.default.moveItem(at: source, to: moved)
        #expect(names().isEmpty)
        try FileManager.default.moveItem(at: moved, to: source)
        let added = try #require(imageManager.registerPNGData(data, name: "a.png"))
        #expect(names() == [added, name])
        let renamed = try #require(imageManager.registeredImageURL(named: "renamed.png"))
        try FileManager.default.moveItem(at: source, to: renamed)
        try #require(imageManager.removeRegisteredImage(named: added))
        #expect(names() == ["renamed.png"])
    }

    @Test func cachedNamesStaySortedWhenAnExternallyRemovedImageIsRegisteredAgain() throws {
        let data = try createTestPNGData()
        #expect(imageManager.registeredImageNames().isEmpty)
        for name in ["c.png", "a.png", "b.png"] {
            try #require(imageManager.registerPNGData(data, name: name) == name)
        }
        let expected = ["a.png", "b.png", "c.png"]
        #expect(imageManager.registeredImageNames() == expected)
        let url = try #require(imageManager.registeredImageURL(named: "b.png"))
        try FileManager.default.removeItem(at: url)
        try #require(imageManager.registerPNGData(data, name: "b.png") == "b.png")
        #expect(imageManager.registeredImageNames() == expected)
        #expect(ImageManager(baseDirectory: tempDirectory).registeredImageNames() == expected)
    }

    /// 画像削除後にキャッシュから除去され一覧に反映されることを検証
    @Test func testRemoveFromCacheRemovesName() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = try createTestImageFile(named: "remove_cache_test.png", in: sourceDir)
        imageManager.registerImage(from: sourceURL)

        // Ensure cache is populated
        let before = imageManager.registeredImageNames()
        #expect(before.contains("remove_cache_test.png"))

        imageManager.removeRegisteredImage(named: "remove_cache_test.png")

        let after = imageManager.registeredImageNames()
        #expect(!after.contains("remove_cache_test.png"))
    }

    // MARK: - supportedExtensions Tests

    /// supportedExtensionsが全サポート形式を含むことを検証
    @Test func supportedExtensions_containsAllFormats() {
        let expected = Set(["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic"])
        #expect(Set(ImageManager.supportedExtensions) == expected)
    }
}

extension ImageManagerTests {
    /// 250バイト近い同名PNGを複数回登録しても255バイト制限を超えず保存できることを検証
    @Test func registerPNGData_LongDuplicateNameStaysWithinByteLimit() throws {
        let pngData = try createMinimalPNGData()
        let longBase = String(repeating: "あ", count: 90)
        let first = try #require(imageManager.registerPNGData(pngData, name: "\(longBase).png"))
        let second = try #require(imageManager.registerPNGData(pngData, name: "\(longBase).png"))
        #expect(first != second)
        #expect(first.utf8.count <= 255)
        #expect(second.utf8.count <= 255)
    }

    /// removeRegisteredImage が存在しないファイルで false、存在するファイルで true を返すことを検証
    @Test func removeRegisteredImage_ReturnsSuccessBool() throws {
        let pngData = try createMinimalPNGData()
        let saved = try #require(imageManager.registerPNGData(pngData, name: "removable.png"))
        #expect(imageManager.removeRegisteredImage(named: saved) == true)
        #expect(imageManager.removeRegisteredImage(named: saved) == false)
    }

    /// registeredImageNames が隠しファイル（._*）とディレクトリを除外することを検証
    @Test func registeredImageNames_ExcludesHiddenFilesAndDirectories() throws {
        let imagesDir = tempDirectory.appendingPathComponent("images")
        try FileManager.default.createDirectory(at: imagesDir, withIntermediateDirectories: true)
        try createTestImageFile(named: "valid.png", in: imagesDir)
        try createTestImageFile(named: "._appledouble.png", in: imagesDir)
        try FileManager.default.createDirectory(
            at: imagesDir.appendingPathComponent("folder.png"),
            withIntermediateDirectories: true
        )
        #expect(imageManager.registeredImageNames() == ["valid.png"])
    }

    private func createMinimalPNGData() throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .png, properties: [:]))
    }
}
