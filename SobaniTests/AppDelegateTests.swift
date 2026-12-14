import Cocoa
import Testing
@testable import Sobani

@Suite("AppDelegate Tests")
struct AppDelegateTests {

    // MARK: - migrateWindowIds Tests

    @Test @MainActor func idsRemainStableWhenTheLargestIdIsInUse() {
        let last = Int(Int32.max)
        let result = AppDelegate.migrateWindowIds(existingIds: [last, 0, 1, 0, 3], legacyId: 0)
        #expect(result.assignments.map(\.newId) == [2, 4])
        #expect(result.nextId == 5)
        let reordered = AppDelegate.migrateWindowIds(existingIds: [last, 4, 3, 2, 1], legacyId: 0)
        #expect(reordered.assignments.isEmpty)
        let delegate = AppDelegate()
        delegate.nextWindowId = last
        let window = ImageWindow(image: NSImage(size: NSSize(width: 10, height: 10)))
        defer { window.dismiss() }
        window.windowId = 2
        delegate.zOrderedWindows = [window]
        let issued = (0..<4).map { _ in delegate.issueWindowId() }
        #expect(issued == [last, 1, 3, 4])
    }

    @Test func invalidAndDuplicateIDsAreReassignedBeforeRestore() {
        let result = AppDelegate.migrateWindowIds(existingIds: [7, 7, 0, -1, .max, 3], legacyId: 0)
        #expect(result.assignments.map(\.oldIndex) == [1, 2, 3, 4])
        #expect(result.assignments.map(\.newId) == [8, 9, 10, 11])
        #expect(result.nextId == 12)
    }

    @Test("migrateWindowIds: 全てのIDが有効な場合 → 割り当てなし")
    func migrateWindowIdsAllValid() {
        let result = AppDelegate.migrateWindowIds(existingIds: [1, 2, 3], legacyId: 0)
        #expect(result.assignments.isEmpty)
        #expect(result.nextId == 4)
    }

    @Test("migrateWindowIds: legacyIdを含む場合 → 新しいIDを割り当て")
    func migrateWindowIdsWithLegacy() {
        let result = AppDelegate.migrateWindowIds(existingIds: [1, 0, 3], legacyId: 0)
        #expect(result.assignments.count == 1)
        #expect(result.assignments[0].oldIndex == 1)
        #expect(result.assignments[0].newId == 4)
        #expect(result.nextId == 5)
    }

    @Test("migrateWindowIds: 空配列の場合 → 割り当てなし、nextId=1")
    func migrateWindowIdsEmpty() {
        let result = AppDelegate.migrateWindowIds(existingIds: [], legacyId: 0)
        #expect(result.assignments.isEmpty)
        #expect(result.nextId == 1)
    }

    @Test("migrateWindowIds: 全てlegacyIdの場合 → 全要素に新IDを割り当て")
    func migrateWindowIdsAllLegacy() {
        let result = AppDelegate.migrateWindowIds(existingIds: [0, 0, 0], legacyId: 0)
        #expect(result.assignments.count == 3)
        #expect(result.assignments[0] == (oldIndex: 0, newId: 1))
        #expect(result.assignments[1] == (oldIndex: 1, newId: 2))
        #expect(result.assignments[2] == (oldIndex: 2, newId: 3))
        #expect(result.nextId == 4)
    }

    @Test("migrateWindowIds: 連番でないIDの場合 → maxから連番を割り当て")
    func migrateWindowIdsNonSequential() {
        let result = AppDelegate.migrateWindowIds(existingIds: [5, 0, 10], legacyId: 0)
        #expect(result.assignments.count == 1)
        #expect(result.assignments[0].oldIndex == 1)
        #expect(result.assignments[0].newId == 11)
        #expect(result.nextId == 12)
    }
}

@Suite("AppDelegate Image Resolution Tests")
@MainActor
final class AppDelegateImageResolutionTests {
    private let tempDirectory: URL
    let imageManager: ImageManager

    init() throws {
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SobaniTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        imageManager = ImageManager(baseDirectory: tempDirectory)
    }

    deinit {
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    @Test("読み込める登録画像はキャッシュ済みの画像と登録名で表示する")
    func resolvedImageUsesCachedRegisteredImage() throws {
        let source = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let name = try #require(imageManager.registerImage(source, name: "sample.png"))

        let resolved = AppDelegate.resolvedImage(named: name, in: imageManager)

        #expect(resolved.displayName == name)
        #expect(resolved.image === imageManager.image(named: name))
    }

    @Test(arguments: ["missing.png", "", AppConstants.defaultImageName])
    func resolvedImageFallsBackToDefault(name: String) {
        let resolved = AppDelegate.resolvedImage(named: name, in: imageManager)

        #expect(resolved.displayName == AppConstants.defaultImageName)
        #expect(resolved.image === imageManager.defaultImage())
    }

    @Test func restoredWindowsShareMatchingCrops() throws {
        let delegate = AppDelegate()
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 100)
        let name = try #require(imageManager.registerImage(image, name: "source.png"))
        let other = try #require(imageManager.registerImage(image, name: "other.png"))
        let crop = CropRect.full.with(shape: .circle)
        let states = (1...4).map { index in
            WindowState(
                imageName: index == 3 ? other : name, originX: 100, originY: 100, width: 200, height: 200,
                isFlippedHorizontally: index.isMultiple(of: 2), windowId: index,
                cropRect: index == 2 ? crop.with(width: 0.5) : crop, isHidden: true
            )
        }
        delegate.restoreWindows(states, images: imageManager)
        defer {
            delegate.teardownStatePersistenceObservers()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let windows = delegate.zOrderedWindows
        try #require(windows.map(\.windowId) == [4, 3, 2, 1])
        let rendered = try #require(windows[0].imageView.image)
        #expect(windows[3].imageView.image === rendered)
        #expect(windows[1].imageView.image !== rendered)
        #expect(windows[2].imageView.image?.size.width == 50)
        #expect(windows[0].imageView.isFlippedHorizontally)
        #expect(!windows[3].imageView.isFlippedHorizontally)
        windows[0].imageView.resetCrop()
        #expect(windows[0].imageView.image !== rendered)
        #expect(windows[3].imageView.image === rendered)
        #expect(windows[3].imageView.savedCrop == crop)
    }

    @Test func missingRotatedImageUsesVisibleDefaultInPreviewAndWindow() throws {
        let state = WindowState(
            imageName: UUID().uuidString, originX: -350, originY: 100, width: 100, height: 1000,
            isFlippedHorizontally: true, rotationAngle: 90, opacityLevel: 0.5,
            cropRect: CropRect(x: 0, y: 0, width: 0.5, height: 1)
        )
        let screens = [ScreenInfo(frame: NSRect(x: 0, y: 0, width: 1600, height: 1200), displayID: 1, isMain: true)]
        #expect(state.isPositionVisible(on: screens))
        let delegate = AppDelegate()
        let thumbnails = CroppedImageHelper.previews(for: [state, state], maxPixelSize: 96)
        #expect(thumbnails[0].displayName == AppConstants.defaultImageName)
        #expect(thumbnails[0].image === thumbnails[1].image)
        let thumbnail = try #require(thumbnails[0].image)
        #expect(max(thumbnail.size.width, thumbnail.size.height) <= 96)
        let window = try #require(delegate.createImageWindows(from: [state]).first)
        defer { window.dismiss() }
        let result = try #require(window.restore(from: state, screens: screens))
        let preview = state.forDisplayedImage(named: AppConstants.defaultImageName).resolvedForRestore(on: screens)
        #expect(result == preview)
        #expect(result.wasAdjusted)
        #expect(window.imageFrameInScreen == preview.state.frame)
        #expect(window.imageView.rotationAngle == 0)
        #expect(!window.imageView.isFlippedHorizontally)
        #expect(window.imageView.savedCrop == nil)
        #expect(window.imageView.opacityLevel == 0.5)
    }
}

@Suite("SliderMenuItemFactory Tests")
@MainActor
struct SliderMenuItemFactoryTests {
    private final class Target: NSObject {
        @objc func changed(_ sender: NSSlider) {}
    }

    @Test("2 行のスライダー項目でスライダーと % 表示を取得・更新できる（スライダーの tag はウィンドウ番号のまま）")
    func twoRowItemLookupAndUpdate() throws {
        let target = Target()
        // % 表示ラベルの識別タグと同じ値をスライダーの tag（ウィンドウ番号）に入れても取り違えない
        let item = SliderMenuItemFactory.makeTwoRowItem(
            iconSymbol: AppConstants.opacitySymbol,
            text: "label",
            slider: SliderMenuItemFactory.SliderSpec(
                value: 0.5, range: 0...1, target: target, action: #selector(Target.changed(_:)), tag: 1
            )
        )
        let container = try #require(item.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        let percentLabel = try #require(SliderMenuItemFactory.percentLabel(in: container))
        #expect(slider.tag == 1)
        #expect(percentLabel.stringValue == FormatUtils.formatOpacity(0.5))

        SliderMenuItemFactory.update(container, value: 0.8)
        #expect(abs(slider.doubleValue - 0.8) < AppConstants.floatingPointTolerance)
        #expect(percentLabel.stringValue == FormatUtils.formatOpacity(0.8))
    }

    @Test("スライダーを無効にすると % 表示が薄くなり、有効に戻すと元に戻る")
    func setSliderEnabledDimsPercentLabel() throws {
        let target = Target()
        let item = SliderMenuItemFactory.makeSingleRowItem(
            iconSymbol: AppConstants.ghostModeSymbol,
            text: "label",
            slider: SliderMenuItemFactory.SliderSpec(
                value: 0.3, range: 0...1, target: target, action: #selector(Target.changed(_:))
            )
        )
        let container = try #require(item.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        let percentLabel = try #require(SliderMenuItemFactory.percentLabel(in: container))

        SliderMenuItemFactory.setSliderEnabled(false, in: container)
        #expect(!slider.isEnabled)
        #expect(percentLabel.alphaValue < 1.0)

        SliderMenuItemFactory.setSliderEnabled(true, in: container)
        #expect(slider.isEnabled)
        #expect(abs(percentLabel.alphaValue - 1.0) < AppConstants.floatingPointTolerance)
    }
}
