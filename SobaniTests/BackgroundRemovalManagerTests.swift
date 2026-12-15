import AppKit
import Combine
import CoreImage
import Foundation
import Testing
import Vision

@testable import Sobani

@Suite(.serialized)
@MainActor struct BackgroundRemovalManagerTests {

    // MARK: - Helpers

    private func createTestImage(pixelWidth: Int) throws -> NSImage {
        let size = NSSize(width: pixelWidth, height: pixelWidth)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: pixelWidth, pixelsHigh: pixelWidth,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.red.setFill()
        NSRect(origin: .zero, size: size).fill()
        NSGraphicsContext.restoreGraphicsState()
        let image = NSImage(size: size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - Error Description Tests

    /// 全エラーケースの説明文が空でなくローカライズ済みであることを検証
    @Test func errorDescription_AllCasesNonEmptyAndLocalized() throws {
        let allErrors: [BackgroundRemovalError] = [
            .cgImageConversionFailed,
            .noForegroundDetected,
            .maskGenerationFailed,
            .filterOutputFailed,
            .finalImageConversionFailed, .cancelled,
        ]
        for error in allErrors {
            let description = try #require(error.errorDescription)
            #expect(!description.isEmpty)
            #expect(!description.hasPrefix("background_removal.error."),
                    "errorDescription should be a localized string, not the key itself: \(error)")
        }
    }

    // MARK: - removeBackground Tests

    /// 空画像に対してcgImageConversionFailedエラーが返されることを検証
    @Test func removeBackgroundWithEmptyImage() async {
        let emptyImage = NSImage()

        let result: Result<BackgroundRemovalResult, BackgroundRemovalError> =
            await withCheckedContinuation { continuation in
                BackgroundRemovalManager.shared.removeBackground(from: emptyImage) { result in
                    continuation.resume(returning: result)
                }
            }
        switch result {
        case .failure(let error):
            #expect(error == .cgImageConversionFailed)
        case .success:
            Issue.record("Expected failure for empty image")
        }
    }

    @Test(arguments: [1, 100])
    func uniformImageCompletesWithVision(pixelWidth: Int) async throws {
        let source = try createTestImage(pixelWidth: pixelWidth)
        switch await removeBackground(from: source, using: .shared) {
        case .success(let result):
            #expect(result.image.size == source.size)
        case .failure(let error):
            // 単色の画像から前景を抽出できるかは OS のモデルに依存する。
            #expect(error == .noForegroundDetected || error == .maskGenerationFailed)
        }
    }

    @Test func removalRegistersOriginalPixelsAndKeepsWindowCrop() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let images = ImageManager(baseDirectory: directory)
        let window = ImageWindow(image: try createTestImage(pixelWidth: 100), imageManager: images)
        defer {
            window.dismiss()
            try? FileManager.default.removeItem(at: directory)
        }
        window.displayName = "sample.png"
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        try #require(window.imageView.applyCrop(crop))
        let processor = BackgroundRemovalManager { image, _ in
            CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        await withCheckedContinuation { continuation in
            window.removeBackground(using: processor) { continuation.resume() }
        }
        #expect(images.registeredImageNames() == ["sample_nobg.png"])
        #expect(window.displayName == "sample_nobg.png")
        #expect(images.loadRegisteredImage(named: window.displayName)?.size.width == 100)
        #expect(window.imageView.savedCrop == crop)
        #expect(window.imageView.image?.size.width == 50)
        #expect(!window.isRemovingBackground)
        #expect(window.spinnerOverlay == nil)
    }

    @Test(arguments: [1, 100], [true, false])
    func removeBackgroundAppliesMaskAndPreservesSizes(pixelWidth: Int, opaque: Bool) async throws {
        let source = try createTestImage(pixelWidth: pixelWidth)
        source.size = NSSize(width: 50, height: 50)
        let manager = BackgroundRemovalManager { image, _ in
            CIImage(color: opaque ? .white : .black).cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        let result = try await removeBackground(from: source, using: manager).get()
        let png = try #require(NSBitmapImageRep(data: result.pngData))

        #expect(result.image.size == source.size)
        #expect(png.pixelsWide == pixelWidth)
        #expect(png.pixelsHigh == pixelWidth)
        let pixel = try #require(png.colorAt(x: 0, y: 0))
        #expect(pixel.alphaComponent == (opaque ? 1 : 0))
        if opaque { #expect(pixel.redComponent == 1) }
    }

    /// removeBackgroundの完了コールバックがメインスレッドで呼ばれることを検証
    @Test func removeBackground_CompletionOnMainThread() async {
        let emptyImage = NSImage()

        let isMainThread: Bool = await withCheckedContinuation { continuation in
            BackgroundRemovalManager.shared.removeBackground(from: emptyImage) { _ in
                continuation.resume(returning: Thread.isMainThread)
            }
        }
        #expect(isMainThread, "Completion should be called on main thread")
    }

    @Test(arguments: [BackgroundRemovalError.noForegroundDetected, .maskGenerationFailed])
    func foregroundMaskErrorsReachTheCaller(error: BackgroundRemovalError) async throws {
        let manager = BackgroundRemovalManager { _, _ in throw error }
        let source = try createTestImage(pixelWidth: 10)
        await #expect(throws: error) { try await removeBackground(from: source, using: manager).get() }
    }

    @Test func unexpectedMaskErrorBecomesMaskGenerationFailure() async throws {
        let manager = BackgroundRemovalManager { _, _ in throw CocoaError(.fileReadUnknown) }
        let source = try createTestImage(pixelWidth: 10)
        await #expect(throws: BackgroundRemovalError.maskGenerationFailed) {
            try await removeBackground(from: source, using: manager).get()
        }
    }

    @Test(arguments: [BackgroundRemovalError.noForegroundDetected, .cancelled])
    func windowKeepsOriginalAndOnlyAlertsOnFailure(error: BackgroundRemovalError) async throws {
        let source = try createTestImage(pixelWidth: 20)
        let window = ImageWindow(image: source)
        let delegate = AppDelegate()
        window.delegate = delegate
        defer { window.dismiss() }
        var warnings: [String] = []
        delegate.presentAlert = {
            #expect(!window.isRemovingBackground && window.spinnerOverlay == nil)
            warnings.append($0.informativeText)
            return .alertFirstButtonReturn
        }
        let processor = BackgroundRemovalManager { _, _ in throw error }
        await withCheckedContinuation { continuation in
            window.removeBackground(using: processor) { continuation.resume() }
        }
        #expect(warnings == (error == .cancelled ? [] : [error.localizedDescription]))
        #expect(window.imageView.sourceImage === source)
        #expect(window.backgroundRemovalRequest == nil && window.spinnerOverlay == nil)
    }

    @Test(arguments: [true, false])
    func failedSaveOrReplacedSourceNeverAppliesRemoval(replaceSource: Bool) async throws {
        let destination = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: destination)
        defer { try? FileManager.default.removeItem(at: destination) }
        let images = ImageManager(baseDirectory: destination)
        let source = try createTestImage(pixelWidth: 20)
        let replacement = try createTestImage(pixelWidth: 30)
        let window = ImageWindow(image: source, imageManager: images)
        defer { window.dismiss() }
        let delegate = AppDelegate()
        window.delegate = delegate
        var warnings: [String] = []
        delegate.presentAlert = {
            warnings.append($0.informativeText)
            return .alertFirstButtonReturn
        }
        let processor = BackgroundRemovalManager { image, _ in
            CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        await withCheckedContinuation { continuation in
            window.removeBackground(using: processor) { continuation.resume() }
            if replaceSource { window.imageView.image = replacement }
        }
        #expect(warnings == (replaceSource ? [] : [L("background_removal.error.save_failed")]))
        #expect(window.imageView.sourceImage === (replaceSource ? replacement : source))
        #expect(window.displayName == AppConstants.defaultImageName)
        #expect(!window.isRemovingBackground && window.spinnerOverlay == nil)
    }

    @Test func cancellationDuringMaskGenerationDiscardsTheMask() async throws {
        let manager = BackgroundRemovalManager { _, progress in
            progress.cancel()
            return CIImage(color: .white)
        }
        let source = try createTestImage(pixelWidth: 10)
        await #expect(throws: BackgroundRemovalError.cancelled) { try await removeBackground(from: source, using: manager).get() }
    }
}

extension BackgroundRemovalManagerTests {
    @Test(arguments: [false, true])
    func failedCropRollsBackNewImageAndPreservesTheWindow(fileAlreadyRemoved: Bool) async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let images = ImageManager(baseDirectory: directory)
        let source = try createTestImage(pixelWidth: 20)
        let window = ImageWindow(image: source, imageManager: images)
        defer {
            window.dismiss()
            try? FileManager.default.removeItem(at: directory)
        }
        window.displayName = "sample.png"
        let crop = CropRect.full.with(width: 0)
        window.imageView.restoreCrop(crop, reusing: nil)
        try #require(window.imageView.savedCrop == crop && window.imageView.cropRect == nil)
        let delegate = AppDelegate()
        window.delegate = delegate
        var warnings: [String] = []
        delegate.presentAlert = {
            warnings.append($0.informativeText)
            return .alertFirstButtonReturn
        }
        let name = "sample_nobg.png"
        let file = try #require(images.registeredImageURL(named: name))
        var notifications: [Set<String>] = []
        let subscription = images.changedImageNames.sink { names in
            notifications.append(names)
            if fileAlreadyRemoved, notifications.count == 1 {
                do {
                    try FileManager.default.removeItem(at: file)
                } catch {
                    Issue.record(error)
                }
            }
        }
        defer { subscription.cancel() }
        let processor = BackgroundRemovalManager { image, _ in CIImage(cgImage: image) }
        await withCheckedContinuation { continuation in
            window.removeBackground(using: processor) { continuation.resume() }
        }
        #expect(notifications == Array(repeating: Set([name]), count: fileAlreadyRemoved ? 1 : 2))
        #expect(images.registeredImageNames().isEmpty)
        #expect(warnings == [L("crop.apply_failed")])
        #expect(window.imageView.sourceImage === source)
        #expect(window.imageView.savedCrop == crop)
        #expect(window.displayName == "sample.png")
    }

    private func removeBackground(
        from source: NSImage, using manager: BackgroundRemovalManager
    ) async -> Result<BackgroundRemovalResult, BackgroundRemovalError> {
        await withCheckedContinuation { continuation in
            manager.removeBackground(from: source) { continuation.resume(returning: $0) }
        }
    }

    @Test(arguments: [true, false])
    func changingImageOrDismissingCancelsBackgroundRemoval(replaceImage: Bool) async throws {
        let source = try createTestImage(pixelWidth: 10)
        let replacement = try createTestImage(pixelWidth: 20)
        let window = ImageWindow(image: source)
        defer { window.dismiss() }

        await withCheckedContinuation { continuation in
            window.removeBackground { continuation.resume() }
            #expect(window.isRemovingBackground)
            #expect(window.spinnerOverlay?.superview != nil)
            if replaceImage {
                window.applyImage(replacement)
            } else {
                window.dismiss()
            }
            #expect(!window.isRemovingBackground)
            #expect(window.spinnerOverlay == nil)
        }

        #expect(!window.isRemovingBackground)
        #expect(window.imageView.sourceImage === (replaceImage ? replacement : source))
        #expect(window.backgroundRemovalRequest == nil)
    }

    @Test func dismissingFromEditingNotificationCancelsBackgroundRemoval() async throws {
        let window = ImageWindow(image: try createTestImage(pixelWidth: 10))
        let observer = NotificationCenter.default.addObserver(
            forName: AppConstants.imageWindowStateDidChange, object: window, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                if window.isRemovingBackground { window.dismiss() }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        await withCheckedContinuation { continuation in
            window.removeBackground { continuation.resume() }
            #expect(!window.isRemovingBackground)
            #expect(window.spinnerOverlay == nil)
            #expect(window.backgroundRemovalRequest == nil)
        }
    }

    /// 全エラーケースの説明文が一意であることを検証
    @Test func errorDescriptions_AreUnique() throws {
        let descriptions = BackgroundRemovalError.allCases.compactMap { $0.errorDescription }
        let uniqueDescriptions = Set(descriptions)
        #expect(descriptions.count == uniqueDescriptions.count,
                "Each error case should have a unique description")
    }

    /// CaseIterable に含まれるエラーケース数が期待通りであることを検証
    @Test func allCases_ContainsExpectedCount() {
        #expect(BackgroundRemovalError.allCases.count == 6)
    }

    @Test func cancellingBeforeExtractionReleasesTheQueuedImage() async {
        let result: Result<BackgroundRemovalResult, BackgroundRemovalError> = await withCheckedContinuation { continuation in
            weak var pendingImage: NSImage?
            autoreleasepool {
                let image = NSImage(size: NSSize(width: 128, height: 128))
                pendingImage = image
                let request = BackgroundRemovalManager.shared.removeBackground(from: image) { result in
                    continuation.resume(returning: result)
                }
                // メインアクターを譲る前なのでワーカーはまだ画像を取り出せない。
                request.cancel()
            }
            #expect(pendingImage == nil)
        }
        if case .failure(let error) = result {
            #expect(error == .cancelled)
        } else {
            Issue.record("取り消した画像に結果が返った")
        }
    }

    /// removeBackgroundを複数回連続で呼び出してもクラッシュせず安定して完了することを検証
    @Test func removeBackground_MultipleCallsStable() async {
        let emptyImage = NSImage()
        for _ in 0..<3 {
            let result: Result<BackgroundRemovalResult, BackgroundRemovalError> =
                await withCheckedContinuation { continuation in
                    BackgroundRemovalManager.shared.removeBackground(from: emptyImage) { result in
                        continuation.resume(returning: result)
                    }
                }
            #expect({
                if case .failure(.cgImageConversionFailed) = result { return true }
                return false
            }())
        }
    }
}

extension BackgroundRemovalManagerTests {
    private struct MaskObservation: ForegroundMaskObservation {
        let allInstances: IndexSet
        let mask: CVPixelBuffer?

        func generateScaledMaskForImage(
            forInstances instances: IndexSet, from requestHandler: VNImageRequestHandler
        ) throws -> CVPixelBuffer {
            #expect(instances == allInstances)
            guard let mask else { throw CocoaError(.fileReadUnknown) }
            return mask
        }
    }

    @Test func renderRejectsMissingOutputEmptyExtentAndOversizedPNG() {
        let manager = BackgroundRemovalManager(ciContext: CIContext(options: [.useSoftwareRenderer: true]))
        let image = CIImage(color: .white)
        let extent = CGRect(x: 0, y: 0, width: 1, height: 1)
        let progress = Progress(totalUnitCount: 1)
        #expect(throws: BackgroundRemovalError.filterOutputFailed) {
            try manager.render(nil, extent: extent, progress: progress)
        }
        #expect(throws: BackgroundRemovalError.finalImageConversionFailed) {
            try manager.render(image, extent: .zero, progress: progress)
        }
        let width = AppConstants.maxImagePixelDimension + 1
        #expect(throws: BackgroundRemovalError.finalImageConversionFailed) {
            try manager.render(image, extent: CGRect(x: 0, y: 0, width: width, height: 1), progress: progress)
        }
        progress.cancel()
        #expect(throws: BackgroundRemovalError.cancelled) {
            try manager.render(image, extent: extent, progress: progress)
        }
    }

    @Test func scalesAllForegroundInstancesAndReportsAnUnavailableMask() throws {
        let source = try createTestImage(pixelWidth: 10)
        let pixels = try #require(CropImageSource.extractCGImage(from: source))
        let handler = VNImageRequestHandler(cgImage: pixels, options: [:])
        #expect(throws: BackgroundRemovalError.noForegroundDetected) {
            try BackgroundRemovalManager.scaledForegroundMask(from: nil, handler: handler)
        }
        let empty = MaskObservation(allInstances: [], mask: nil)
        #expect(throws: BackgroundRemovalError.noForegroundDetected) {
            try BackgroundRemovalManager.scaledForegroundMask(from: empty, handler: handler)
        }
        let instances = IndexSet([1, 3])
        let unavailable = MaskObservation(allInstances: instances, mask: nil)
        #expect(throws: BackgroundRemovalError.maskGenerationFailed) {
            try BackgroundRemovalManager.scaledForegroundMask(from: unavailable, handler: handler)
        }
        var buffer: CVPixelBuffer?
        try #require(CVPixelBufferCreate(kCFAllocatorDefault, 10, 10, kCVPixelFormatType_OneComponent8, nil, &buffer) == kCVReturnSuccess)
        let observation = MaskObservation(allInstances: instances, mask: buffer)
        let mask = try BackgroundRemovalManager.scaledForegroundMask(from: observation, handler: handler)
        #expect(mask.extent == CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(mask.pixelBuffer === buffer)
    }
}

extension WindowSessionTests {
    @Test func cancellingRemovalFromPanelKeepsTheSourceAndRestoresActions() throws {
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = session.makeImageWindow(image: source, displayName: "photo.png", windowId: 1, in: images)
        session.zOrderedWindows = [window]
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        model.removeBackground(windowId: 1)
        try #require(window.isRemovingBackground)
        window.cancelPendingBackgroundRemoval()
        #expect(window.imageView.sourceImage === source)
        #expect(window.spinnerOverlay == nil)
        #expect(model.canRemoveBackground(windowId: 1))
        #expect(images.registeredImageNames().isEmpty)
    }

    @Test func windowMenuRechecksVisibilityAndTransparencyBeforeApplyingActions() throws {
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = session.makeImageWindow(image: source, displayName: "photo.png", windowId: 11, in: images)
        session.zOrderedWindows = [window]
        let menu = NSMenu()
        session.updateWindowActions(menu, windowID: window.windowId)
        let adjustment = try #require(menu.items.first { $0.action == #selector(AppDelegate.showAdjustmentPanelByWindowId(_:)) })
        let remove = try #require(menu.items.first { $0.action == #selector(AppDelegate.removeBackgroundByWindowId(_:)) })
        try #require(remove.isEnabled && adjustment.isEnabled)
        menu.performActionForItem(at: menu.index(of: adjustment))
        #expect(window.adjustmentPanelController?.isVisible == true)
        window.setHidden(true)
        session.showAdjustmentPanelByWindowId(adjustment)
        session.removeBackgroundByWindowId(remove)
        #expect(window.adjustmentPanelController == nil)
        #expect(!window.isRemovingBackground)
        window.setHidden(false)
        let transparent = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64, transparentRight: true)
        try #require(window.imageView.setOriginalImage(transparent))
        try #require(!window.isRemoveBackgroundAvailable)
        session.removeBackgroundByWindowId(remove)
        #expect(!window.isRemovingBackground)
        #expect(window.imageView.sourceImage === transparent)
        try #require(window.imageView.setOriginalImage(source))
        session.removeBackgroundByWindowId(remove)
        #expect(window.isRemovingBackground)
        window.cancelPendingBackgroundRemoval()
        #expect(window.backgroundRemovalRequest == nil && window.spinnerOverlay == nil)
    }

    @Test func backgroundRemovalUpdatesTheDisplayedImageAndAvailability() async throws {
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = session.makeImageWindow(image: source, displayName: "photo.png", windowId: 1, in: images)
        session.zOrderedWindows = [window]
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.backgroundRemovalManager = BackgroundRemovalManager { image, _ in
            CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        model.removeBackground(windowId: 1)
        #expect(!window.isRemovingBackground)
        model.setPanelVisible(true)
        model.selectedWindowIds = [1]
        let host = ManagementPanelTestHost(WindowDetailView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try #require(model.canRemoveBackground(windowId: 1))
        model.removeBackground(windowId: 1)
        #expect(window.isRemovingBackground)
        #expect(!model.canRemoveBackground(windowId: 1))
        try await host.waitForLayout { model.windows.first?.imageName == "photo_nobg.png" }
        #expect(!window.isRemovingBackground)
        #expect(!model.canRemoveBackground(windowId: 1))
        #expect(model.registeredImageNames == ["photo_nobg.png"])
    }
}
