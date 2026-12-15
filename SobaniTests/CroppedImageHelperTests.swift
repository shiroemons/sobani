import AppKit
import Testing
@testable import Sobani

/// キャッシュは全体で共有されるため、各テストの init による全破棄が他のテストの途中に挟まらないよう直列に実行する
@MainActor @Suite(.serialized) struct CroppedImageHelperTests {

    // MARK: - Helpers

    private func makeTestImage(width: Int, height: Int) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.red.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        return image
    }

    private func makeCropRect(
        x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat
    ) -> CropRect {
        CropRect(x: x, y: y, width: width, height: height)
    }

    init() {
        CroppedImageHelper.invalidateCache()
    }

    private func thumbnail(from image: NSImage, cropRect: CropRect, imageName: String) throws -> NSImage {
        try #require(CroppedImageHelper.thumbnail(named: imageName, crop: cropRect, maxPixelSize: 640) {
            CropImageSource.extractCGImage(from: image)
        })
    }

    // MARK: - Tests

    @Test(arguments: [16, 640])
    func cacheEvictsOldPreviewsByCountAndBitmapCost(size: Int) throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: size, height: size)
        func preview(_ index: Int) -> NSImage? {
            CroppedImageHelper.thumbnail(named: "image-\(index)", crop: .full, maxPixelSize: 640) {
                CropImageSource.extractCGImage(from: image)
            }
        }
        let oldest = try #require(preview(0))
        let count = size == 16 ? 100 : 16
        for index in 1..<count {
            try #require(preview(index) != nil)
        }
        let latest = try #require(preview(count))
        #expect(preview(count) === latest)
        let regenerated = try #require(preview(0))
        #expect(regenerated !== oldest)
        #expect(regenerated.size == oldest.size)
    }

    @Test func oversizedPreviewDoesNotFlushOtherImages() throws {
        let small = try DraggableImageViewImageReplacementTests.makeImage(width: 32, height: 32)
        let cached = try thumbnail(from: small, cropRect: .full, imageName: "small")
        let large = try DraggableImageViewImageReplacementTests.makeImage(width: 2560, height: 2560)
        let preview = CroppedImageHelper.thumbnail(named: "large", crop: .full, maxPixelSize: 2560) {
            CropImageSource.extractCGImage(from: large)
        }
        #expect(preview?.size == large.size)
        let reused = try thumbnail(from: small, cropRect: .full, imageName: "small")
        #expect(reused === cached)
    }

    @Test func menuAndPresetShareTheCurrentDefaultThumbnail() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 1024, height: 512)
        let name = try #require(manager.registerImage(image, name: "custom"))
        let url = try #require(manager.registeredImageURL(named: name))
        try #require(manager.setCustomDefault(from: url))

        let preview = try #require(CroppedImageHelper.defaultThumbnail(maxPixelSize: 256, in: manager))
        #expect(preview.size == CGSize(width: 256, height: 128))
        let state = WindowState(
            imageName: AppConstants.defaultImageName, originX: 0, originY: 0, width: 100, height: 50, isFlippedHorizontally: false
        )
        let preset = CroppedImageHelper.previews(for: [state], maxPixelSize: 256, in: manager)
        #expect(preset.first?.image === preview)

        try #require(manager.resetCustomDefault())
        let restored = try #require(CroppedImageHelper.defaultThumbnail(maxPixelSize: 256, in: manager))
        #expect(restored !== preview)
        #expect(max(restored.size.width, restored.size.height) <= 256)
    }

    @Test func damagedImageReusesTheCustomDefaultThumbnail() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 1024, height: 512)
        let name = try #require(manager.registerImage(image, name: "photo.png"))
        let url = try #require(manager.registeredImageURL(named: name))
        try #require(manager.setCustomDefault(from: url))
        let cached = try #require(CroppedImageHelper.defaultThumbnail(maxPixelSize: 96, in: manager))
        try Data("invalid".utf8).write(to: url, options: .atomic)
        let state = WindowState(
            imageName: name, originX: 0, originY: 0, width: 100, height: 50, isFlippedHorizontally: false
        )
        let previews = CroppedImageHelper.previews(for: [state], maxPixelSize: 96, in: manager)
        let preview = try #require(previews.first)
        #expect(preview.displayName == AppConstants.defaultImageName)
        #expect(preview.image === cached)
        var changes = CroppedImageHelper.ImageChanges([name], in: manager)
        let affected = changes.affects(preview, savedName: name)
        let unrelated = changes.affects(preview, savedName: "..")
        #expect(affected)
        #expect(!unrelated)
    }

    @Test func missingImageDropsCropWhileCustomDefaultRetainsItsOwnCrop() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 120, height: 60)
        let name = try #require(manager.registerImage(image, name: "custom"))
        let url = try #require(manager.registeredImageURL(named: name))
        let states = ["missing.png", AppConstants.defaultImageName].map {
            WindowState(
                imageName: $0, originX: 0, originY: 0, width: 100, height: 100, isFlippedHorizontally: false,
                cropRect: CropRect(x: 0, y: 0, width: 0.5, height: 1)
            )
        }
        let builtIn = CroppedImageHelper.previews(for: states, in: manager)
        #expect(builtIn.allSatisfy { $0.displayName == AppConstants.defaultImageName && $0.image != nil })
        try #require(manager.setCustomDefault(from: url))
        let custom = CroppedImageHelper.previews(for: states, in: manager)
        #expect(custom.map { $0.image?.size } == [image.size, CGSize(width: 60, height: 60)])
        try #require(manager.resetCustomDefault())
        let restored = CroppedImageHelper.previews(for: states, in: manager)
        #expect(restored.map { $0.image?.size } == builtIn.map { $0.image?.size })
    }

    @Test func largeLayoutKeepsOnlySelectedPreviewAtDetailResolution() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 1024, height: 1024)
        let name = try #require(manager.registerImage(image, name: "preview"))
        let states = (0..<80).map { index in
            WindowState(
                imageName: name, originX: 0, originY: 0, width: 100, height: 100, isFlippedHorizontally: false,
                cropRect: index.isMultiple(of: 2) ? CropRect(x: 0, y: 0, width: 0.75, height: 0.75) : nil
            )
        }
        let preset = LayoutPreset(name: "test", createdAt: Date(), states: states.reversed())
        var previews = CroppedImageHelper.previews(for: states, in: manager)
        var previous: Int?
        for selection in [0, 1, nil] {
            CroppedImageHelper.updatePreviews(&previews, for: preset, selectedIndex: selection, change: .selection(previous: previous), in: manager)
            previous = selection
            #expect(previews.count == states.count)
            for (index, preview) in previews.enumerated() {
                let width = try #require(preview.image?.size.width)
                #expect(index == selection ? width == 640 : (96...198).contains(width))
            }
        }
        CroppedImageHelper.updatePreviews(&previews, for: preset, selectedIndex: 3, change: .images([name]), in: manager)
        #expect(previews[3].image?.size.width == 640)
        #expect(previews[4].image?.size.width == 198)
        #expect(CroppedImageHelper.previewPixelSize(forCount: 1_000) == 96)
    }

    @Test func replacingFileWithSameTimestampRefreshesOriginalAndPreviews() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = try DraggableImageViewImageReplacementTests.makeImage(width: 120, height: 60)
        let second = try DraggableImageViewImageReplacementTests.makeImage(width: 60, height: 120)
        let name = try #require(manager.registerImage(first, name: "cat.png"))
        let url = try #require(manager.registeredImageURL(named: name))
        let stamp = Date(timeIntervalSince1970: 1_650_000_000)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        let states = [crop, nil].map {
            WindowState(imageName: name, originX: 0, originY: 0, width: 100, height: 100, isFlippedHorizontally: false, cropRect: $0)
        }
        let original = try #require(manager.image(named: name))
        let before = CroppedImageHelper.previews(for: states, in: manager)
        #expect(before.map { $0.image?.size } == [CGSize(width: 60, height: 60), first.size])

        let pixels = try #require(second.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let data = try #require(ImageManager.pngData(from: pixels))
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: stamp], ofItemAtPath: url.path)
        let replacement = try #require(manager.image(named: name))
        #expect(replacement !== original)
        let after = CroppedImageHelper.previews(for: states, in: manager)
        #expect(after.map { $0.image?.size } == [CGSize(width: 30, height: 120), second.size])
        #expect(after[0].image !== before[0].image)
    }

    @Test func cacheKeepsSeparateSizesAndLoadsSourceOnlyOnMiss() throws {
        let original = makeTestImage(width: 360, height: 180)
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        var loads = 0
        func thumbnail(_ size: CGFloat) -> NSImage? {
            CroppedImageHelper.thumbnail(named: "sizes", crop: crop, maxPixelSize: size) {
                loads += 1
                return CropImageSource.extractCGImage(from: original)
            }
        }
        let compact = try #require(thumbnail(48))
        #expect(compact.size.width == 48)
        #expect(thumbnail(48) === compact)
        #expect(thumbnail(96)?.size.width == 96)
        #expect(loads == 2)
    }

    @Test func normalizationOnlyAllocatesForMismatchedAspectAndFailsWithoutBuffer() throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100)
        var requests: [CGSize] = []
        func extract() -> CGImage? {
            CropImageSource.extractCGImage(from: image) { width, height, _ in
                requests.append(CGSize(width: width, height: height))
                return nil
            }
        }
        #expect(extract() != nil)
        #expect(requests.isEmpty)
        image.size = CGSize(width: 100, height: 50)
        #expect(extract() == nil)
        #expect(requests == [CGSize(width: 100, height: 50)])
        let normalized = try #require(CropImageSource.extractCGImage(from: image))
        #expect(normalized.width == 100 && normalized.height == 50)
    }

    @Test func previewUsesDisplayAspectAndRejectsOversizedFullResolutionCrop() throws {
        let original = makeTestImage(width: 100, height: 100)
        original.size = NSSize(width: 100, height: 50)
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        let preview = try thumbnail(from: original, cropRect: crop, imageName: "dpi")
        #expect(preview.size.width == preview.size.height)
        let narrow = makeTestImage(width: 16_384, height: 4)
        let oversized = CropRect(x: 0, y: 0, width: 3, height: 1)
        let result = CroppedImageHelper.thumbnail(named: "wide", crop: oversized, maxPixelSize: 640) {
            CropImageSource.extractCGImage(from: narrow)
        }
        #expect(result == nil)
    }

    @Test func cropsOfTheSameImageUseItsDisplayAspectAtBothResolutions() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try DraggableImageViewImageReplacementTests.makeImage(width: 200, height: 200)
        original.size = NSSize(width: 200, height: 100)
        let pixels = try #require(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let data = try #require(ImageManager.pngData(from: pixels))
        let name = try #require(manager.registerPNGData(data, name: "dpi.png", original: original))
        let half = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        let states = [half, half.with(quarterTurns: 1), half].map {
            WindowState(imageName: name, originX: 0, originY: 0, width: 100, height: 100,
                        isFlippedHorizontally: false, cropRect: $0)
        }
        let previews = CroppedImageHelper.previews(for: states, maxPixelSize: 80, selectedIndex: 0, in: manager)
        #expect(previews.map { $0.image?.size } == [
            CGSize(width: 100, height: 100), CGSize(width: 20, height: 80), CGSize(width: 80, height: 80),
        ])
    }

    @Test func missingAndIdentityCropsShareTheSameFullPreview() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 200, height: 100)
        let name = try #require(manager.registerImage(image, name: "full"))
        let states = [nil, CropRect.full].map {
            WindowState(imageName: name, originX: 0, originY: 0, width: 200, height: 100,
                        isFlippedHorizontally: false, cropRect: $0)
        }
        let previews = CroppedImageHelper.previews(for: states, maxPixelSize: 80, in: manager)
        let full = try #require(previews[0].image)
        #expect(full.size == CGSize(width: 80, height: 40))
        #expect(previews[1].image === full)
    }

}

// MARK: - Thumbnail Rendering and Cache

extension CroppedImageHelperTests {
    @Test func testFullCropReturnsSameDimensions() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 1, height: 1)
        let result = try thumbnail(
            from: original, cropRect: crop, imageName: "test"
        )

        let cgImage = try #require(result.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let originalCG = try #require(
            original.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        #expect(cgImage.width == originalCG.width)
        #expect(cgImage.height == originalCG.height)
    }

    @Test func testHalfWidthCrop() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.5, height: 1)
        let result = try thumbnail(
            from: original, cropRect: crop, imageName: "test"
        )

        let cgImage = try #require(result.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let originalCG = try #require(
            original.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        #expect(cgImage.width == originalCG.width / 2)
        #expect(cgImage.height == originalCG.height)
    }

    @Test func testQuarterCropFromCenter() throws {
        let original = makeTestImage(width: 200, height: 200)
        let crop = makeCropRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let result = try thumbnail(
            from: original, cropRect: crop, imageName: "test"
        )

        let cgImage = try #require(result.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let originalCG = try #require(
            original.cgImage(forProposedRect: nil, context: nil, hints: nil)
        )
        #expect(cgImage.width == originalCG.width / 2)
        #expect(cgImage.height == originalCG.height / 2)
    }

    @Test func testCachedResultReturnedOnSecondCall() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.5, height: 1)

        let first = try thumbnail(
            from: original, cropRect: crop, imageName: "cached-test"
        )
        let second = try thumbnail(
            from: original, cropRect: crop, imageName: "cached-test"
        )

        // Both calls should return the same NSImage instance (from cache)
        #expect(first === second)
    }

    @Test func testDifferentImageNamesProduceSeparateCacheEntries() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.5, height: 1)

        let resultA = try thumbnail(
            from: original, cropRect: crop, imageName: "imageA"
        )
        let resultB = try thumbnail(
            from: original, cropRect: crop, imageName: "imageB"
        )

        // Separate cache entries — different instances
        #expect(!(resultA === resultB))
    }

    @Test func testCacheInvalidationClearsCache() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.5, height: 1)

        let before = try thumbnail(
            from: original, cropRect: crop, imageName: "inv-test"
        )
        CroppedImageHelper.invalidateCache()
        let after = try thumbnail(
            from: original, cropRect: crop, imageName: "inv-test"
        )

        // After invalidation, cache is empty — a new image is produced
        #expect(!(before === after))
    }

    /// 画像名を指定した無効化は、その画像名のエントリだけを作り直す
    @Test func testInvalidateCacheForImageNameOnlyAffectsThatName() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.5, height: 1)

        let targetBefore = try thumbnail(
            from: original, cropRect: crop, imageName: "per-name-target"
        )
        let otherBefore = try thumbnail(
            from: original, cropRect: crop, imageName: "per-name-other"
        )
        CroppedImageHelper.invalidateCache(forImageNamed: "per-name-target")
        let targetAfter = try thumbnail(
            from: original, cropRect: crop, imageName: "per-name-target"
        )
        let otherAfter = try thumbnail(
            from: original, cropRect: crop, imageName: "per-name-other"
        )

        #expect(!(targetBefore === targetAfter))
        #expect(otherBefore === otherAfter)
        // 無効化後に作り直したエントリは再びキャッシュから返る
        let targetCached = try thumbnail(
            from: original, cropRect: crop, imageName: "per-name-target"
        )
        #expect(targetAfter === targetCached)
    }

    /// 変換・形状が異なるクロップは別のエントリになる
    @Test func testDifferentTransformsProduceSeparateCacheEntries() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.5, height: 1)

        let plain = try thumbnail(from: original, cropRect: crop, imageName: "transform-test")
        let flipped = try thumbnail(
            from: original, cropRect: crop.with(isFlippedInCrop: true), imageName: "transform-test"
        )
        let circle = try thumbnail(
            from: original, cropRect: crop.with(shape: .circle), imageName: "transform-test"
        )

        #expect(!(plain === flipped))
        #expect(!(plain === circle))
        #expect(!(flipped === circle))
    }

    /// 全体に近いが 1% 未満だけ小さいクロップも、そのまま元画像を返さずに切り出す
    @Test func testNearFullCropIsNotTreatedAsIdentity() throws {
        let original = makeTestImage(width: 200, height: 100)
        let crop = makeCropRect(x: 0, y: 0, width: 0.995, height: 1)
        let result = try thumbnail(
            from: original, cropRect: crop, imageName: "near-full"
        )
        #expect(!(result === original))
    }

    /// 大きな画像のサムネイルは縮小して生成する（長辺が上限を超えない）
    @Test func testLargeImageThumbnailIsDownscaled() throws {
        let original = makeTestImage(width: 4000, height: 2000)
        let crop = makeCropRect(x: 0, y: 0, width: 1, height: 1)
            .with(isFlippedInCrop: true)
        let result = try thumbnail(
            from: original, cropRect: crop, imageName: "large"
        )
        let cgImage = try #require(result.cgImage(forProposedRect: nil, context: nil, hints: nil))
        #expect(max(cgImage.width, cgImage.height) == 640)
        #expect(abs(CGFloat(cgImage.width) / CGFloat(cgImage.height) - 2) < AppConstants.floatingPointTolerance)
    }
}
