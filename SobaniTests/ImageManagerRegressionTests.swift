import AppKit
import Combine
import Foundation
import ImageIO
import SwiftUI
import Testing
import UniformTypeIdentifiers

@testable import Sobani

extension WindowSessionTests {
    enum ExternalRemoval: CaseIterable {
        case unchanged
        case beforeConfirmation
        case duringConfirmation
    }

    @Test(arguments: ExternalRemoval.allCases)
    func registeredImageDetailsConfirmBeforeRemovingTheOpenImage(_ removal: ExternalRemoval) async throws {
        let name = try #require(images.registerPNGData(createTestPNGData(), name: "photo.png"))
        let url = try #require(images.registeredImageURL(named: name))
        var messages: [String] = []
        session.presentAlert = { alert in
            messages.append(alert.messageText)
            return .alertFirstButtonReturn
        }
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.selectedTab = .registeredImages
        model.setPanelVisible(true)
        model.selectedRegisteredImageName = name
        let host = ManagementPanelTestHost(RegisteredImagesView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let scroll = try #require(host.view.descendants(of: NSScrollView.self).first { !($0.documentView is NSTableView) })
        let document = try #require(scroll.documentView)
        // 詳細の下部で横幅いっぱいに並ぶ「追加」「削除」のフォーカス枠を使う。
        let actions = document.descendants(of: NSView.self).filter {
            !$0.bounds.isEmpty && $0.bounds.width > document.bounds.width / 2 && $0.bounds.width < document.bounds.width
        }
        try #require(actions.count == 2)
        try host.click(actions[0])
        try await host.waitForLayout { self.session.zOrderedWindows.first?.displayName == name }
        try host.click(actions[1])
        try await host.pressConfirmationButton(L("management.cancel"))
        #expect(images.registeredImageNames() == [name])
        if removal == .beforeConfirmation { try FileManager.default.removeItem(at: url) }
        try host.click(actions[1])
        if removal == .duringConfirmation {
            try await host.waitForLayout { host.panel.attachedSheet != nil }
            try FileManager.default.removeItem(at: url)
        }
        if removal != .beforeConfirmation {
            try await host.pressConfirmationButton(L("registered_images.delete"))
        }
        try await host.waitForLayout { model.registeredImageNames.isEmpty }
        #expect(host.panel.attachedSheet == nil)
        #expect(images.registeredImageNames().isEmpty)
        #expect(model.selectedRegisteredImageName == nil)
        #expect(messages == (removal == .unchanged ? [] : [L("registered_images.delete_failed")]))
        #expect(session.zOrderedWindows.first?.displayName == (removal == .unchanged ? AppConstants.defaultImageName : name))
    }

    @Test func contextMenuDeletionRechecksFileAfterConfirmation() throws {
        let data = try createTestPNGData()
        let name = try #require(images.registerPNGData(data, name: "photo.png"))
        let url = try #require(images.registeredImageURL(named: name))
        try #require(session.createNewWindow(imageName: name, in: images))
        let window = try #require(session.zOrderedWindows.first)
        let saved = WindowStateManager.captureState(from: window, displayAnchor: nil)
        try #require(session.presetManager.savePreset(name: "Work", states: [saved]))
        let sender = NSMenuItem()
        sender.representedObject = name
        var messages: [String] = []
        var response = NSApplication.ModalResponse.alertSecondButtonReturn
        var replaceBeforeDeleting = false
        session.presentAlert = { alert in
            messages.append(alert.messageText)
            if alert.messageText == L("registered_images.delete_confirm_title") {
                #expect(alert.informativeText == String(format: L("registered_images.delete_usage"), name, 1, 1))
                if replaceBeforeDeleting {
                    do {
                        try data.write(to: url, options: .atomic)
                    } catch {
                        Issue.record(error)
                    }
                }
            }
            return response
        }
        window.deleteRegisteredImage(sender)
        #expect(images.registeredImageNames() == [name])
        #expect(window.displayName == name)
        response = .alertFirstButtonReturn
        replaceBeforeDeleting = true
        window.deleteRegisteredImage(sender)
        #expect(messages.last == L("registered_images.delete_failed"))
        #expect(images.registeredImageNames() == [name])
        #expect(window.displayName == name)
        replaceBeforeDeleting = false
        window.deleteRegisteredImage(sender)
        #expect(images.registeredImageNames().isEmpty)
        #expect(window.displayName == AppConstants.defaultImageName)
        window.deleteRegisteredImage(sender)
        #expect(messages.count == 5)
        #expect(messages.last == L("registered_images.delete_failed"))
    }
}

@Suite @MainActor final class ImageManagerRegressionTests {
    let tempDirectory: URL
    let imageManager: ImageManager

    init() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniRegressionTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: tempDirectory, withIntermediateDirectories: true
        )
        imageManager = ImageManager(baseDirectory: tempDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    private func createSourceDirectory() throws -> URL {
        let sourceDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniRegressionSource-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        return sourceDir
    }

    @Test func hiddenNamesRemainVisibleAfterRestart() throws {
        let url = tempDirectory.appendingPathComponent(".hidden.png")
        let data = try createTestPNGData()
        try data.write(to: url)
        #expect(imageManager.registeredImageNames().isEmpty)
        #expect(imageManager.registerImage(from: url) == "_hidden.png")
        #expect(imageManager.registerPNGData(data, name: ".hidden.png") == "_hidden_1.png")
        let reloaded = ImageManager(baseDirectory: tempDirectory)
        #expect(reloaded.registeredImageNames() == ["_hidden.png", "_hidden_1.png"])
        #expect(imageManager.registeredImageNames() == reloaded.registeredImageNames())
    }

    @Test func resetAfterExternalRemovalClearsDefaultCache() throws {
        let bundled = try #require(NSImage(named: "default_image"))
        #expect(imageManager.defaultImage() === bundled)
        #expect(!imageManager.hasCustomDefault)
        let url = tempDirectory.appendingPathComponent("custom.png")
        try createTestPNGData().write(to: url)
        try #require(imageManager.setCustomDefault(from: url))
        let custom = try #require(imageManager.defaultImage())
        #expect(custom !== bundled)
        try FileManager.default.removeItem(at: #require(imageManager.customDefaultURL))
        try #require(imageManager.resetCustomDefault())
        #expect(imageManager.defaultImage() === bundled)
    }

    @Test func sharedOriginalIsReleasedAfterLastDisplayCloses() throws {
        let data = try createTestPNGData()
        let name = try #require(imageManager.registerPNGData(data, name: "shared.png"))
        weak var reference: NSImage?
        try autoreleasepool {
            let image = try #require(imageManager.image(named: name))
            reference = image
            #expect(imageManager.image(named: name) === image)
        }
        #expect(reference == nil)
    }

    @Test func resetDoesNotDeleteDirectoryOrDiscardCachedImage() throws {
        let url = try #require(imageManager.customDefaultURL)
        try createTestPNGData().write(to: url)
        let original = try #require(imageManager.defaultImage())
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        #expect(!imageManager.resetCustomDefault())
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(imageManager.defaultImage() === original)
    }

}

// MARK: - Registered Image Selection

extension ImageManagerRegressionTests {
    @Test func reselectingOriginalPreservesCropUntilFileChanges() throws {
        let data = try createTestPNGData()
        let name = try #require(imageManager.registerPNGData(data, name: "Cat.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        let alias = url.deletingLastPathComponent().appendingPathComponent("cat.png")
        let lookup = FileManager.default.fileExists(atPath: alias.path) ? alias.lastPathComponent : name
        let resolved = AppDelegate.resolvedImage(named: lookup, in: imageManager)
        #expect(resolved.displayName == name)
        let window = ImageWindow(image: resolved.image, imageManager: imageManager)
        defer { window.dismiss() }
        window.displayName = name
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        try #require(window.imageView.applyCrop(crop))
        #expect(window.selectRegisteredImage(named: lookup))
        #expect(window.imageView.savedCrop == crop)
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 100)], ofItemAtPath: url.path)
        #expect(window.selectRegisteredImage(named: name))
        #expect(window.imageView.savedCrop == nil)
        #expect(window.imageView.image !== resolved.image)
    }

    @Test func removedSelectionDoesNotOpenADefaultWindowOrReplaceTheExistingImage() throws {
        let name = try #require(imageManager.registerImage(createTestImage(), name: "removed.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        let delegate = AppDelegate()
        var alerts: [String] = []
        delegate.presentAlert = { alert in
            #expect(alert.messageText == L("image.error.load_failed"))
            alerts.append(alert.informativeText)
            return .alertFirstButtonReturn
        }
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: imageManager)
        model.setPanelVisible(true)
        defer {
            model.setPanelVisible(false)
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        model.selectedRegisteredImageName = name
        try FileManager.default.removeItem(at: url)
        model.addFromRegisteredImage(name: name)
        #expect(alerts.count == 1)
        #expect(alerts.first?.contains(name) == true)
        #expect(delegate.zOrderedWindows.isEmpty)
        #expect(model.selectedRegisteredImageName == nil)
        #expect(model.registeredImageNames.isEmpty)

        let original = createTestImage()
        let window = delegate.makeImageWindow(image: original, displayName: "kept.png", windowId: 1, in: imageManager)
        defer { window.dismiss() }
        let changed = window.selectRegisteredImage(named: name)
        #expect(!changed)
        #expect(alerts.count == 2)
        #expect(alerts.last?.hasPrefix(name + "\n\n") == true)
        #expect(window.displayName == "kept.png")
        #expect(window.imageView.sourceImage === original)
    }

}

// MARK: - Registration and Validation

extension ImageManagerRegressionTests {
    private func createTestImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 10, height: 10))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 10, height: 10).fill()
        image.unlockFocus()
        return image
    }

    @Test func registerImage_InvalidImageData_ReturnsNil() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let url = sourceDir.appendingPathComponent("broken.png")
        try Data("not an image".utf8).write(to: url)

        let result = imageManager.registerImage(from: url)

        #expect(result == nil)
        #expect(!imageManager.registeredImageNames().contains("broken.png"))
    }

    @Test func registerImage_NSImage_UniqueNaming() {
        let image = createTestImage()

        let first = imageManager.registerImage(image, name: "direct_duplicate.png")
        let second = imageManager.registerImage(image, name: "direct_duplicate.png")

        #expect(first == "direct_duplicate.png")
        #expect(second == "direct_duplicate_1.png")
        #expect(imageManager.registeredImageNames().contains("direct_duplicate.png"))
        #expect(imageManager.registeredImageNames().contains("direct_duplicate_1.png"))
    }

    @Test func setCustomDefault_CopyFailure_PreservesExistingFile() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }

        let sourceURL = sourceDir.appendingPathComponent("default.png")
        try createTestPNGData().write(to: sourceURL)
        imageManager.setCustomDefault(from: sourceURL)
        let defaultURL = try #require(imageManager.customDefaultURL)
        let originalData = try Data(contentsOf: defaultURL)

        let missingURL = sourceDir.appendingPathComponent("missing.png")
        imageManager.setCustomDefault(from: missingURL)

        #expect(imageManager.hasCustomDefault)
        #expect(try Data(contentsOf: defaultURL) == originalData)
    }

    // MARK: - Validation

    private func createPNGData(width: Int, height: Int) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    @Test func confirmationCannotDeleteReplacementWithSameNameAndTimestamp() throws {
        let data = try createPNGData(width: 48, height: 32)
        let name = try #require(imageManager.registerPNGData(data, name: "selected.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        let stamp = Date(timeIntervalSince1970: 1_650_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let confirmed = try #require(imageManager.registeredFile(named: name))
        let replacement = try createPNGData(width: 32, height: 48)
        try replacement.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        #expect(!imageManager.removeRegisteredImage(named: name, matching: confirmed))
        #expect(try Data(contentsOf: url) == replacement)
        #expect(imageManager.registeredImageNames() == [name])
        let current = try #require(imageManager.registeredFile(named: name))
        #expect(imageManager.removeRegisteredImage(named: name, matching: current))
        #expect(imageManager.registeredImageNames().isEmpty)
    }

    @Test func registeredPreviewsRespectVisibilitySizeAndFileReplacement() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: imageManager)
        let data = try createPNGData(width: 600, height: 300)
        let name = try #require(imageManager.registerPNGData(data, name: "preview.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        func load(_ size: CGFloat = AppConstants.managementPreviewMaxHeight) -> NSImage? {
            model.imagePreview(name: name, maxPixelSize: size)
        }
        #expect(load() == nil)
        model.setPanelVisible(true)
        #expect(load(CroppedImageHelper.compactPixelSize)?.size == NSSize(width: 96, height: 48))
        let preview = try #require(load())
        #expect(preview.size == NSSize(width: 300, height: 150))
        #expect(load() === preview)
        model.setPanelVisible(false)
        #expect(load() == nil)

        let modified = try #require(ImageManager.ImageFile(url: url)).modified
        try createPNGData(width: 300, height: 600).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        let updated = try #require(load())
        #expect(updated.size == NSSize(width: 150, height: 300))
    }

    @Test func inPlaceResizeWithPreservedDateInvalidatesImagesAndDeletionConfirmation() throws {
        let data = try createPNGData(width: 64, height: 32)
        let name = try #require(imageManager.registerPNGData(data, name: "photo.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        let timestamp = Date(timeIntervalSinceReferenceDate: 750_000_000)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: url.path)
        let before = try #require(imageManager.registeredFile(named: name))
        let original = try #require(imageManager.image(named: name))
        let preview = try #require(imageManager.thumbnail(for: before, maxPixelSize: 32))
        try createPNGData(width: 128, height: 512).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: timestamp], ofItemAtPath: url.path)
        let after = try #require(imageManager.registeredFile(named: name))
        #expect(before.modified == after.modified)
        #expect(before.number == after.number)
        #expect(before.byteCount != after.byteCount)
        #expect(!imageManager.removeRegisteredImage(named: name, matching: before))
        #expect(imageManager.image(named: name) !== original)
        let resized = try #require(imageManager.thumbnail(for: after, maxPixelSize: 32))
        #expect(resized !== preview)
        #expect(resized.size == CGSize(width: 8, height: 32))
        #expect(imageManager.thumbnail(for: after, maxPixelSize: 32) === resized)
    }

    @Test func truncatedPNGIsRejectedForRegistrationAndDisplayUntilRepaired() throws {
        let data = try createPNGData(width: 64, height: 32)
        let name = try #require(imageManager.registerPNGData(data, name: "partial.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        let pixels = try #require(data.range(of: Data("IDAT".utf8)))
        let incomplete = data.prefix(pixels.upperBound)
        try incomplete.write(to: url)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        #expect(properties[kCGImagePropertyPixelWidth] as? Int == 64)
        #expect(!ImageManager.isValidImageFile(at: url))
        #expect(imageManager.registerPNGData(incomplete, name: "broken.png") == nil)
        #expect(imageManager.image(named: name) == nil)
        #expect(imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: 32) == nil)
        try data.write(to: url)
        #expect(imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: 32)?.size == CGSize(width: 32, height: 16))
    }

    @Test func oversizedReplacementIsRejectedForOriginalAndThumbnailUntilRepaired() throws {
        let valid = try createPNGData(width: 64, height: 32)
        let name = try #require(imageManager.registerPNGData(valid, name: "photo.png"))
        let url = try #require(imageManager.registeredImageURL(named: name))
        let original = try #require(imageManager.image(named: name))
        let preview = try #require(imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: 32))
        let oversized = try createPNGData(width: 1, height: AppConstants.maxImagePixelDimension + 1)
        try oversized.write(to: url, options: .atomic)
        #expect(imageManager.image(named: name) == nil)
        #expect(imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: 32) == nil)
        #expect(imageManager.registeredImageNames() == [name])
        try valid.write(to: url, options: .atomic)
        let repaired = try #require(imageManager.image(named: name))
        #expect(repaired.size == original.size)
        #expect(imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: 32)?.size == preview.size)
    }

    @Test func invalidPNGDataNeverCreatesARegistration() throws {
        let oversized = try createPNGData(width: AppConstants.maxImagePixelDimension + 1, height: 1)
        let tiff = try #require(createTestImage().tiffRepresentation)
        for data in [Data(), Data("broken".utf8), tiff, oversized] {
            #expect(imageManager.registerPNGData(data, name: "bad.png") == nil)
        }
        #expect(imageManager.registeredImageNames().isEmpty)
        #expect(ImageManager(baseDirectory: tempDirectory).registeredImageNames().isEmpty)
    }

    /// 縦横・総ピクセル数の上限判定を検証
    @Test func isAcceptableImageSizeBoundaries() {
        let maxSide = AppConstants.maxImagePixelDimension
        #expect(ImageManager.isAcceptableImageSize(width: 1, height: 1))
        #expect(ImageManager.isAcceptableImageSize(width: maxSide, height: AppConstants.maxImagePixelCount / maxSide))
        #expect(!ImageManager.isAcceptableImageSize(width: maxSide + 1, height: 1))
        #expect(!ImageManager.isAcceptableImageSize(width: 1, height: maxSide + 1))
        #expect(!ImageManager.isAcceptableImageSize(width: maxSide, height: maxSide))
        #expect(!ImageManager.isAcceptableImageSize(width: 0, height: 1))
    }

    /// 寸法が上限を超える画像は登録されないことを検証
    @Test func registerImage_OversizedImage_ReturnsNil() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let url = sourceDir.appendingPathComponent("tall.png")
        try createPNGData(width: 1, height: AppConstants.maxImagePixelDimension + 1).write(to: url)

        #expect(ImageManager.isValidImageFile(at: url) == false)
        #expect(imageManager.registerImage(from: url) == nil)
        #expect(imageManager.registeredImageNames().isEmpty)
    }

    /// シンボリックリンク経由の登録でリンクではなく実体がコピーされることを検証
    @Test func registerImage_Symlink_CopiesTarget() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let targetURL = sourceDir.appendingPathComponent("target.png")
        let pngData = try createTestPNGData()
        try pngData.write(to: targetURL)
        let linkURL = sourceDir.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: linkURL, withDestinationURL: targetURL)

        let savedName = try #require(imageManager.registerImage(from: linkURL))

        #expect(savedName == "link.png")
        let savedURL = tempDirectory.appendingPathComponent("images").appendingPathComponent(savedName)
        let attributes = try FileManager.default.attributesOfItem(atPath: savedURL.path)
        #expect(attributes[.type] as? FileAttributeType == .typeRegular)
        #expect(try Data(contentsOf: savedURL) == pngData)
    }

    /// カスタムデフォルトに画像以外・非対応拡張子を指定しても設定されないことを検証
    @Test(arguments: ["fake.png", "image.txt"])
    func setCustomDefault_InvalidFile_ReturnsFalse(fileName: String) throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let url = sourceDir.appendingPathComponent(fileName)
        if fileName.hasSuffix(".png") {
            try Data("not an image".utf8).write(to: url)
        } else {
            try createTestPNGData().write(to: url)
        }

        #expect(!imageManager.setCustomDefault(from: url))
        #expect(!imageManager.hasCustomDefault)
    }

    /// 正常な画像でカスタムデフォルトの設定が成功を返すことを検証
    @Test func setCustomDefault_ValidImage_ReturnsTrue() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let url = sourceDir.appendingPathComponent("default.png")
        try createTestPNGData().write(to: url)

        #expect(imageManager.setCustomDefault(from: url))
        #expect(imageManager.hasCustomDefault)
    }

    // MARK: - registerImage(NSImage)

    /// NSImage登録で拡張子が.pngに揃えられ、PNGデータとして保存されることを検証
    @Test func registerImage_NSImage_ForcesPNGExtension() throws {
        let savedName = try #require(imageManager.registerImage(createTestImage(), name: "photo.jpg"))

        #expect(savedName == "photo.png")
        let savedURL = tempDirectory.appendingPathComponent("images").appendingPathComponent(savedName)
        let source = try #require(CGImageSourceCreateWithURL(savedURL as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
    }

    /// エンコード済みPNGデータの登録でも拡張子が.pngに揃い、重複名はリネームされることを検証
    @Test func registerPNGData_ForcesPNGExtensionAndUniqueName() throws {
        let cgImage = try #require(createTestImage().cgImage(forProposedRect: nil, context: nil, hints: nil))
        let pngData = try #require(ImageManager.pngData(from: cgImage))

        let first = imageManager.registerPNGData(pngData, name: "photo_nobg.jpg")
        let second = imageManager.registerPNGData(pngData, name: "photo_nobg.jpg")

        #expect(first == "photo_nobg.png")
        #expect(second == "photo_nobg_1.png")
        #expect(imageManager.registeredImageNames().contains("photo_nobg_1.png"))
        let savedURL = tempDirectory.appendingPathComponent("images").appendingPathComponent("photo_nobg.png")
        let source = try #require(CGImageSourceCreateWithURL(savedURL as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        let saved = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(saved.width == cgImage.width)
        #expect(saved.height == cgImage.height)
    }

    /// pngFileNameが最終要素の拡張子を.pngに置き換えることを検証
    @Test(arguments: [
        ("photo.jpg", "photo.png"), ("a_nobg.png", "a_nobg.png"), ("noext", "noext.png"),
        ("dir/sub.tiff", "sub.png"), (".hidden", ".hidden.png"),
    ])
    func pngFileName_ReplacesExtension(name: String, expected: String) {
        #expect(ImageManager.pngFileName(for: name) == expected)
    }

    @Test(arguments: ["", ".", "..", "a/.."])
    func pngFileName_RejectsInvalidName(name: String) {
        #expect(ImageManager.pngFileName(for: name) == nil)
    }

    // MARK: - Cache

    /// パス付きの名前でもサニタイズ後のファイル名でキャッシュされ、削除で無効化されることを検証
    @Test func imageCache_UsesSanitizedNameAsKey() throws {
        let sourceDir = try createSourceDirectory()
        defer { try? FileManager.default.removeItem(at: sourceDir) }
        let url = sourceDir.appendingPathComponent("cached.png")
        try createTestPNGData().write(to: url)
        imageManager.registerImage(from: url)

        let viaPath = try #require(imageManager.loadRegisteredImageCached(named: "sub/cached.png"))
        let viaName = try #require(imageManager.loadRegisteredImageCached(named: "cached.png"))
        #expect(viaPath === viaName)

        imageManager.removeRegisteredImage(named: "cached.png")
        #expect(imageManager.loadRegisteredImageCached(named: "sub/cached.png") == nil)
    }
}

extension ImageManagerRegressionTests {
    @Test func registeringBesideDanglingLinksPreservesTheirNamesAndTargets() throws {
        let fm = FileManager.default
        let images = tempDirectory.appendingPathComponent("images")
        let missing = tempDirectory.appendingPathComponent("missing.png")
        let occupied = ["photo.png", "photo_1.png"]
        for name in occupied {
            try fm.createSymbolicLink(at: images.appendingPathComponent(name), withDestinationURL: missing)
        }
        let data = try createTestPNGData()
        let source = tempDirectory.appendingPathComponent("photo.png")
        try data.write(to: source)
        #expect(imageManager.registerImage(from: source) == "photo_2.png")
        #expect(imageManager.registerPNGData(data, name: "photo.png") == "photo_3.png")
        #expect(imageManager.registeredImageNames() == ["photo_2.png", "photo_3.png"])
        for name in occupied {
            #expect(try fm.destinationOfSymbolicLink(atPath: images.appendingPathComponent(name).path) == missing.path)
        }
        #expect(!fm.fileExists(atPath: missing.path))
    }

    @Test func unavailableImageDirectoryPreservesFilesAndRecoversAfterRestoration() throws {
        let fm = FileManager.default
        let data = try createTestPNGData()
        let source = tempDirectory.appendingPathComponent("photo.png")
        try data.write(to: source)
        let name = try #require(imageManager.registerImage(from: source))
        #expect(imageManager.registeredImageNames() == [name])
        let directory = tempDirectory.appendingPathComponent("images")
        let moved = tempDirectory.appendingPathComponent("moved")
        try fm.moveItem(at: directory, to: moved)
        let marker = Data("preserve".utf8)
        try marker.write(to: directory)
        var changes: [Set<String>] = []
        let observation = imageManager.changedImageNames.sink { changes.append($0) }
        defer { observation.cancel() }

        #expect(imageManager.registeredImageNames().isEmpty)
        #expect(imageManager.registerImage(from: source) == nil)
        #expect(imageManager.registerPNGData(data, name: name) == nil)
        #expect(changes.isEmpty)
        #expect(try Data(contentsOf: directory) == marker)
        #expect(try Data(contentsOf: source) == data)
        try fm.removeItem(at: directory)
        try fm.moveItem(at: moved, to: directory)
        #expect(imageManager.registeredImageNames() == [name])
        #expect(imageManager.image(named: name) != nil)
    }

    @Test func readOnlyDefaultDirectoryPreservesTheDisplayedImageAndSuppressesChanges() throws {
        let fm = FileManager.default
        let original = try createPNGData(width: 8, height: 12)
        let replacement = try createPNGData(width: 12, height: 8)
        let source = tempDirectory.appendingPathComponent("photo.png")
        try original.write(to: source)
        try #require(imageManager.setCustomDefault(from: source))
        let defaultURL = try #require(imageManager.customDefaultURL)
        let displayed = try #require(imageManager.image(named: AppConstants.defaultImageName))
        try replacement.write(to: source)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: tempDirectory.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tempDirectory.path) }
        var changes: [Set<String>] = []
        let observation = imageManager.changedImageNames.sink { changes.append($0) }
        defer { observation.cancel() }

        #expect(!imageManager.setCustomDefault(from: source))
        #expect(!imageManager.resetCustomDefault())
        #expect(changes.isEmpty)
        #expect(imageManager.image(named: AppConstants.defaultImageName) === displayed)
        #expect(try Data(contentsOf: defaultURL) == original)
    }

    @Test func registrationCannotOpenAnImageRemovedByAChangeObserver() throws {
        let source = tempDirectory.appendingPathComponent("photo.png")
        let data = try createTestPNGData()
        try data.write(to: source)
        let destination = try #require(imageManager.registeredImageURL(named: "photo.png"))
        let observation = imageManager.changedImageNames.sink { names in
            #expect(names == ["photo.png"])
            do {
                try FileManager.default.removeItem(at: destination)
            } catch {
                Issue.record(error)
            }
        }
        defer { observation.cancel() }
        #expect(imageManager.registerAndLoadImage(from: source) == nil)
        #expect(imageManager.registeredImageNames().isEmpty)
        #expect(try Data(contentsOf: source) == data)
    }

    @Test func registeringAnOversizedOriginalSkipsPNGEncoding() throws {
        let data = try createPNGData(width: AppConstants.maxImagePixelDimension + 1, height: 1)
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let pixels = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let image = NSImage(cgImage: pixels, size: NSSize(width: pixels.width, height: pixels.height))
        #expect(ImageManager.pngData(from: pixels) == nil)
        #expect(imageManager.registerImage(image, name: "wide.png") == nil)
        #expect(imageManager.registeredImageNames().isEmpty)
    }

    @Test func registeringManyImagesKeepsOnlyDisplayedOriginalsAlive() throws {
        let data = try createTestPNGData()
        let pinnedName = try #require(imageManager.registerPNGData(data, name: "pinned.png"))
        let displayed = try #require(imageManager.image(named: pinnedName))
        weak var lastReleased: NSImage?
        for index in 1...40 {
            try autoreleasepool {
                let name = try #require(imageManager.registerPNGData(data, name: "\(index).png"))
                let original = try #require(imageManager.image(named: name))
                lastReleased = original
            }
            #expect(lastReleased == nil)
        }
        #expect(imageManager.image(named: pinnedName) === displayed)
        #expect(imageManager.registeredImageNames().count == 41)
    }
}

extension ImageManagerRegressionTests {
    @Test func visibleListKeepsSelectionWhenRowsMoveAndClearsItWhenTheImageIsRemoved() throws {
        let data = try createPNGData(width: 160, height: 80)
        let selected = try #require(imageManager.registerPNGData(data, name: "b.png"))
        let delegate = AppDelegate()
        let window = delegate.makeImageWindow(image: createTestImage(), displayName: selected, windowId: 1)
        delegate.zOrderedWindows = [window]
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: imageManager)
        model.selectedTab = .registeredImages
        model.setPanelVisible(true)
        model.selectedRegisteredImageName = selected
        let host = NSHostingController(rootView: RegisteredImagesView(viewModel: model))
        let panel = NSPanel(contentViewController: host)
        defer {
            panel.orderOut(nil)
            model.setPanelVisible(false)
            window.dismiss()
        }
        panel.setContentSize(CGSize(width: AppConstants.managementPanelWidth, height: AppConstants.managementPanelHeight))
        panel.orderFront(nil)
        host.view.layoutSubtreeIfNeeded()
        let added = try #require(imageManager.registerPNGData(data, name: "a.png"))
        host.view.layoutSubtreeIfNeeded()
        #expect(model.registeredImageNames == [added, selected])
        #expect(model.selectedRegisteredImageName == selected)
        #expect(model.windowCountUsingImage(named: selected) == 1)
        model.selectedRegisteredImageName = added
        host.view.layoutSubtreeIfNeeded()
        #expect(model.windowCountUsingImage(named: added) == 0)
        try #require(imageManager.removeRegisteredImage(named: added))
        host.view.layoutSubtreeIfNeeded()
        #expect(model.registeredImageNames == [selected])
        #expect(model.selectedRegisteredImageName == nil)
    }

    @Test func visiblePreviewReflectsReplacementEvenWhenTheFileListIsUnchanged() throws {
        let landscape = try createPNGData(width: 600, height: 300)
        let portrait = try createPNGData(width: 300, height: 600)
        let name = try #require(imageManager.registerPNGData(landscape, name: "same.png"))
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: imageManager)
        model.setPanelVisible(true)
        var displayedSize: CGSize?
        let preview = PanelImagePreview(viewModel: model, name: name, maxPixelSize: 96) { image in
            displayedSize = image?.size
            return RoundedThumbnail(image: image)
        }
        let host = NSHostingController(rootView: preview)
        let panel = NSPanel(contentViewController: host)
        defer {
            panel.orderOut(nil)
            model.setPanelVisible(false)
        }
        panel.orderFront(nil)
        host.view.layoutSubtreeIfNeeded()
        #expect(displayedSize == CGSize(width: 96, height: 48))
        imageManager.batchingChanges {
            #expect(imageManager.removeRegisteredImage(named: name))
            #expect(imageManager.registerPNGData(portrait, name: name) == name)
        }
        host.view.layoutSubtreeIfNeeded()
        #expect(model.registeredImageNames == [name])
        #expect(displayedSize == CGSize(width: 48, height: 96))
    }

    @Test func defaultPreviewTracksChangesAndResetWithoutOpenImageWindows() throws {
        let source = tempDirectory.appendingPathComponent("source.png")
        try createPNGData(width: 600, height: 300).write(to: source)
        try #require(imageManager.setCustomDefault(from: source))
        let delegate = AppDelegate(imageManager: imageManager)
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        var displayed: NSImage?
        let preview = PanelImagePreview(
            viewModel: model,
            name: AppConstants.defaultImageName,
            maxPixelSize: 96
        ) { image in
            displayed = image
            return ImagePreviewBox(image: image)
        }
        let host = ManagementPanelTestHost(preview)
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        #expect(displayed?.size == CGSize(width: 96, height: 48))

        try createPNGData(width: 300, height: 600).write(to: source)
        delegate.selectImageFile = { _ in source }
        delegate.changeDefaultImageFromMenu()
        host.view.layoutSubtreeIfNeeded()
        #expect(displayed?.size == CGSize(width: 48, height: 96))

        delegate.resetDefaultImage()
        host.view.layoutSubtreeIfNeeded()
        let bundled = try #require(
            CroppedImageHelper.defaultThumbnail(maxPixelSize: 96, in: imageManager)
        )
        #expect(displayed === bundled)
        #expect(delegate.zOrderedWindows.isEmpty)
    }
}
