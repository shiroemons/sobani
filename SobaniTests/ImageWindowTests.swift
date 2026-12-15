import Cocoa
import Testing
@testable import Sobani

extension WindowDetailTests {
    @Test func detailActionsRequireTheSameSingleSelectionInTheVisibleTab() throws {
        let delegate = AppDelegate()
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 60, height: 40)
        let windows = (1...2).map { delegate.makeImageWindow(image: image, displayName: "test.png", windowId: $0) }
        delegate.zOrderedWindows = windows
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        defer {
            model.setPanelVisible(false)
            windows.forEach { $0.dismiss() }
        }
        model.selectedWindowIds = [1]
        let detail = WindowDetailView(viewModel: model)
        let flip = detail.selectionAction(id: 1, action: model.flipWindow)
        flip()
        #expect(windows[0].imageView.isFlippedHorizontally)
        let reset = detail.selectionAction(id: 1, action: model.resetDisplay)
        for selection: Set<Int> in [[], [2], [1, 2]] {
            model.selectedWindowIds = selection
            reset()
            #expect(windows[0].imageView.isFlippedHorizontally)
        }
        model.selectedWindowIds = [1]
        let opacity = detail.opacityBinding(detail.selectedWindows.opacity)
        model.selectedTab = .settings
        opacity.wrappedValue = 0.25
        #expect(windows[0].imageView.opacityLevel == 1)
        reset()
        #expect(windows[0].imageView.isFlippedHorizontally)
        model.selectedTab = nil
        #expect(model.activeTab == .images)
        reset()
        #expect(!windows[0].imageView.isFlippedHorizontally)
        model.setPanelVisible(false)
        flip()
        #expect(!windows[0].imageView.isFlippedHorizontally)
        #expect(!windows[1].imageView.isFlippedHorizontally)
    }
}

@Suite("ImageWindow Static Methods Tests")
struct ImageWindowTests {

    // MARK: - calculateWindowSize Tests

    @Test("画像がmaxHeight以下の場合はスケールアップされる")
    func calculateWindowSizeBelowMax() {
        let imageSize = NSSize(width: 200, height: 300)
        let maxHeight: CGFloat = 600
        let result = ImageWindow.calculateWindowSize(imageSize: imageSize, maxHeight: maxHeight)
        #expect(abs(result.height - 600) < AppConstants.floatingPointTolerance)
        // アスペクト比維持: 200/300 * 600 = 400
        #expect(abs(result.width - 400) < AppConstants.floatingPointTolerance)
    }

    @Test("画像がmaxHeight超過の場合はmaxHeightに縮小される")
    func calculateWindowSizeAboveMax() {
        let imageSize = NSSize(width: 400, height: 1200)
        let maxHeight: CGFloat = 600
        let result = ImageWindow.calculateWindowSize(imageSize: imageSize, maxHeight: maxHeight)
        #expect(abs(result.height - 600) < AppConstants.floatingPointTolerance)
        // アスペクト比維持: 400/1200 * 600 = 200
        #expect(abs(result.width - 200) < AppConstants.floatingPointTolerance)
    }

    @Test("正方形画像のウィンドウサイズ計算")
    func calculateWindowSizeSquare() {
        let imageSize = NSSize(width: 500, height: 500)
        let maxHeight: CGFloat = 600
        let result = ImageWindow.calculateWindowSize(imageSize: imageSize, maxHeight: maxHeight)
        #expect(abs(result.height - 600) < AppConstants.floatingPointTolerance)
        #expect(abs(result.width - 600) < AppConstants.floatingPointTolerance)
    }

    @Test("横長画像のウィンドウサイズ計算")
    func calculateWindowSizeLandscape() {
        let imageSize = NSSize(width: 1000, height: 500)
        let maxHeight: CGFloat = 600
        let result = ImageWindow.calculateWindowSize(imageSize: imageSize, maxHeight: maxHeight)
        #expect(abs(result.height - 600) < AppConstants.floatingPointTolerance)
        // アスペクト比維持: 1000/500 * 600 = 1200
        #expect(abs(result.width - 1200) < AppConstants.floatingPointTolerance)
    }

    @MainActor @Test("初期表示と差し替えで同じ画像比率と寸法制限を使う", arguments: [
        CGSize(width: 500, height: 500), CGSize(width: 800, height: 400), CGSize(width: 200, height: 800),
        CGSize(width: 16_384, height: 1), CGSize(width: 1, height: 16_384)
    ])
    func initialSizeMatchesReplacement(sourceSize: CGSize) {
        let image = NSImage(size: sourceSize)
        let initial = ImageWindow(image: image)
        let replacement = ImageWindow(image: NSImage(size: CGSize(width: 32, height: 32)))
        defer {
            initial.dismiss()
            replacement.dismiss()
        }
        replacement.applyImage(image)
        let size = initial.imageView.frame.size
        #expect(size == replacement.imageView.frame.size)
        #expect(size == ImageWindow.calculateWindowSize(imageSize: sourceSize, maxHeight: AppConstants.defaultWindowHeight))
        #expect(size.width >= 1 && size.height >= 1)
        #expect(initial.imageView.aspectRatio == sourceSize.width / sourceSize.height)
        #expect(replacement.imageView.aspectRatio == initial.imageView.aspectRatio)
    }

    // MARK: - anchoredFrames Tests

    @Test("ウィンドウは整数に丸められ、回転後の画像を覆い、画像の中心はアンカーと一致する", arguments: [0.0, 17.0, 45.0, 90.0, 233.0])
    func anchoredFramesKeepsCenterAndCoversImage(rotation: Double) {
        let center = CGPoint(x: 640.3, y: 401.7)
        let imageSize = NSSize(width: 301.5, height: 200.25)
        let frames = ImageWindow.anchoredFrames(
            imageCenter: center, imageSize: imageSize, rotationAngle: CGFloat(rotation)
        )
        let window = frames.windowFrame
        #expect(abs(window.minX - window.minX.rounded()) < AppConstants.floatingPointTolerance)
        #expect(abs(window.minY - window.minY.rounded()) < AppConstants.floatingPointTolerance)
        #expect(abs(window.width - window.width.rounded()) < AppConstants.floatingPointTolerance)
        #expect(abs(window.minX + frames.imageViewFrame.midX - center.x) < AppConstants.floatingPointTolerance)
        #expect(abs(window.minY + frames.imageViewFrame.midY - center.y) < AppConstants.floatingPointTolerance)
        // 丸めによる誤差（1px 未満）を除き、回転後の外接矩形を覆う
        let boundingBox = GeometryUtils.rotatedBoundingBox(
            width: imageSize.width, height: imageSize.height, angleDegrees: CGFloat(rotation)
        )
        #expect(window.minX <= center.x - boundingBox.width / 2 + 1)
        #expect(window.maxX >= center.x + boundingBox.width / 2 - 1)
        #expect(window.minY <= center.y - boundingBox.height / 2 + 1)
        #expect(window.maxY >= center.y + boundingBox.height / 2 - 1)
    }

    @Test("回転を繰り返しても画像の中心がずれない")
    func anchoredFramesRepeatedRotationDoesNotDrift() {
        let start = CGPoint(x: 700.5, y: 350.25)
        var center = start
        let imageSize = NSSize(width: 321, height: 457)
        for step in 0..<500 {
            let angle = CGFloat(step) * 0.73
            let frames = ImageWindow.anchoredFrames(imageCenter: center, imageSize: imageSize, rotationAngle: angle)
            center = CGPoint(
                x: frames.windowFrame.minX + frames.imageViewFrame.midX,
                y: frames.windowFrame.minY + frames.imageViewFrame.midY
            )
        }
        #expect(abs(center.x - start.x) < AppConstants.floatingPointTolerance)
        #expect(abs(center.y - start.y) < AppConstants.floatingPointTolerance)
    }

    // MARK: - spawnOrigin Tests

    @Test("新規ウィンドウはメイン画面の原点を考慮して中央に配置される")
    func spawnOriginUsesScreenOrigin() {
        // プライマリではない位置（原点が (1920, -200)）にあるメイン画面
        let screenFrame = NSRect(x: 1920, y: -200, width: 1600, height: 1000)
        let result = ImageWindow.spawnOrigin(
            windowSize: NSSize(width: 400, height: 600), screenFrame: screenFrame,
            offset: CGVector(dx: 10, dy: -20)
        )
        // 中央: x = 1920 + (1600 - 400) / 2 = 2520, y = -200 + (1000 - 600) / 2 = 0
        #expect(abs(result.x - 2530) < AppConstants.floatingPointTolerance)
        #expect(abs(result.y - (-20)) < AppConstants.floatingPointTolerance)
    }

    // MARK: - clampedImageSize Tests

    @Test("範囲内の高さはそのまま縦横比を保つ")
    func clampedImageSizeWithinRange() {
        let result = ImageWindow.clampedImageSize(height: 300, aspectRatio: 2.0)
        #expect(abs(result.height - 300) < AppConstants.floatingPointTolerance)
        #expect(abs(result.width - 600) < AppConstants.floatingPointTolerance)
    }

    @Test("高さは最小・最大にクランプされ幅は縦横比に従う", arguments: [
        (CGFloat(10), AppConstants.minImageHeight),
        (CGFloat(100_000), AppConstants.maxImageHeight)
    ])
    func clampedImageSizeClamps(height: CGFloat, expectedHeight: CGFloat) {
        let result = ImageWindow.clampedImageSize(height: height, aspectRatio: 0.5)
        #expect(abs(result.height - expectedHeight) < AppConstants.floatingPointTolerance)
        #expect(abs(result.width - expectedHeight * 0.5) < AppConstants.floatingPointTolerance)
    }

    // MARK: - areaPreservingImageSize Tests

    @Test("面積を保ったまま新しい縦横比に合わせる")
    func areaPreservingImageSizeKeepsArea() throws {
        let current = NSSize(width: 400, height: 400)
        let result = try #require(
            ImageWindow.areaPreservingImageSize(currentSize: current, aspectRatio: 4.0)
        )
        #expect(abs(result.width * result.height - 160_000) < AppConstants.floatingPointTolerance)
        #expect(abs(result.width / result.height - 4.0) < AppConstants.floatingPointTolerance)
    }

    @Test("極端な横長（50:1）でも高さは最小値を下回らない")
    func areaPreservingImageSizeClampsToMinHeight() throws {
        let current = NSSize(width: 400, height: 600)
        let result = try #require(
            ImageWindow.areaPreservingImageSize(currentSize: current, aspectRatio: 50)
        )
        #expect(abs(result.height - AppConstants.minImageHeight) < AppConstants.floatingPointTolerance)
        #expect(abs(result.width - AppConstants.minImageHeight * 50) < AppConstants.floatingPointTolerance)
    }

    @Test("不正な縦横比では nil", arguments: [CGFloat(0), CGFloat(-1), CGFloat.infinity, CGFloat.nan])
    func areaPreservingImageSizeInvalidAspect(aspectRatio: CGFloat) {
        let result = ImageWindow.areaPreservingImageSize(
            currentSize: NSSize(width: 100, height: 100), aspectRatio: aspectRatio
        )
        #expect(result == nil)
    }

    @Test func overflowingHeightClampsInZoomDirection() {
        #expect(ImageWindow.clampedImageSize(height: .infinity, aspectRatio: 1).height == AppConstants.maxImageHeight)
        #expect(ImageWindow.clampedImageSize(height: .nan, aspectRatio: 1).height == AppConstants.minImageHeight)
    }

    @Test @MainActor func opacityChangesPreserveSingleStepsAndRejectNonFiniteValues() {
        let window = ImageWindow(image: NSImage(size: NSSize(width: 10, height: 10)))
        window.applyOpacity(0.3)
        window.applyOpacity(0.29)
        window.applyOpacity(.nan)
        window.setCustomGhostAlpha(0.3)
        window.setCustomGhostAlpha(0.29)
        window.setCustomGhostAlpha(.infinity)
        #expect(window.imageView.opacityLevel == 0.29)
        #expect(window.customGhostAlpha == 0.29)
    }

    // MARK: - formatLocalizedDisplayName Tests

    @Test("デフォルト名と一致する場合はローカライズ名を返す")
    func formatLocalizedDisplayNameDefault() {
        let result = ImageWindow.formatLocalizedDisplayName(
            displayName: "default", defaultName: "default", localizedDefault: "デフォルト"
        )
        #expect(result == "デフォルト")
    }

    @Test("デフォルト名と不一致の場合はそのまま返す")
    func formatLocalizedDisplayNameCustom() {
        let result = ImageWindow.formatLocalizedDisplayName(
            displayName: "my_image", defaultName: "default", localizedDefault: "デフォルト"
        )
        #expect(result == "my_image")
    }

    @Test("空文字列の場合はそのまま返す")
    func formatLocalizedDisplayNameEmpty() {
        let result = ImageWindow.formatLocalizedDisplayName(
            displayName: "", defaultName: "default", localizedDefault: "デフォルト"
        )
        #expect(result.isEmpty)
    }

    // MARK: - menuTitleLocalizationKey Tests

    @Test("有効なタグで対応するキーを返す")
    func menuTitleLocalizationKeyValid() {
        let result = ImageWindow.menuTitleLocalizationKey(forTag: MenuItemTag.quit.rawValue)
        #expect(result == "menu.quit")
    }

    @Test("無効なタグでnilを返す")
    func menuTitleLocalizationKeyInvalid() {
        let result = ImageWindow.menuTitleLocalizationKey(forTag: 9999)
        #expect(result == nil)
    }

    @Test("複数のタグで正しいキーが返る")
    func menuTitleLocalizationKeyMultiple() {
        let changeImageTag = MenuItemTag.changeImageSubmenu.rawValue
        #expect(ImageWindow.menuTitleLocalizationKey(forTag: changeImageTag) == "image.change")
        #expect(
            ImageWindow.menuTitleLocalizationKey(forTag: MenuItemTag.flipContext.rawValue)
                == "adjust.flip"
        )
        #expect(
            ImageWindow.menuTitleLocalizationKey(forTag: MenuItemTag.close.rawValue)
                == "menu.close_image"
        )
    }
}

extension WindowSessionTests {
    @Test func dropsAndWindowMenusUseTheRestoredImageLibrary() throws {
        session.restoreWindowSession(images: images)
        let first = try #require(session.zOrderedWindows.first)
        let url = directory.appendingPathComponent("dropped.png")
        var failures: [String] = []
        session.presentAlert = {
            failures.append($0.informativeText)
            return .alertFirstButtonReturn
        }
        first.imageView.onDropImage?(url, true)
        #expect(failures.count == 1)
        #expect(session.zOrderedWindows.count == 1)
        try createTestPNGData().write(to: url)
        first.imageView.onDropImage?(url, false)
        #expect(first.displayName == "dropped.png")
        #expect(images.registeredImageNames() == ["dropped.png"])
        first.imageView.onDropImage?(url, true)
        #expect(session.zOrderedWindows.count == 2)
        let second = try #require(session.zOrderedWindows.first)
        #expect(second !== first)
        #expect(second.imageManager === images)
        #expect(images.registeredImageNames().count == 2)
        first.imageView.onMouseDown?()
        #expect(session.zOrderedWindows.first === first)

        let item = NSMenuItem()
        item.representedObject = second.displayName
        first.selectRegisteredImage(item)
        #expect(first.imageView.sourceImage === second.imageView.sourceImage)
        first.resetToDefault()
        #expect(first.imageView.sourceImage === images.defaultImage())
        first.addNewWindowWithImage(item)
        #expect(session.zOrderedWindows.first?.displayName == second.displayName)
        first.addNewWindow()
        #expect(session.zOrderedWindows.first?.displayName == AppConstants.defaultImageName)
        #expect(session.zOrderedWindows.count == 4)
        #expect(failures.count == 1)
    }

    @Test func replaceImageOnlyAfterSuccessfulRegistration() throws {
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = ImageWindow(image: source, imageManager: images)
        window.delegate = session
        defer { window.dismiss() }
        window.enterCropMode()
        let name = window.displayName
        let url = directory.appendingPathComponent("replacement.png")
        var failures: [String] = []
        session.presentAlert = {
            failures.append($0.informativeText)
            return .alertFirstButtonReturn
        }
        session.selectImageFile = { _ in url }
        window.changeImage()
        #expect(failures.count == 1)
        #expect(failures.first?.hasPrefix("replacement.png\n\n") == true)
        #expect(window.isEditingCrop)
        #expect(window.imageView.sourceImage === source)
        #expect(window.displayName == name)

        try createTestPNGData().write(to: url)
        window.changeImage()
        #expect(failures.count == 1)
        #expect(!window.isEditingCrop)
        #expect(window.displayName == url.lastPathComponent)
        let saved = try #require(images.registeredImage(named: window.displayName))
        #expect(window.imageView.sourceImage === saved.image)
    }
}

@Suite("画像ウィンドウのメニュー")
@MainActor
struct ImageWindowMenuTests {
    @Test func containerRoutesClicksToOpaquePixelsUnlessAdjusting() throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64, transparentRight: true)
        let window = ImageWindow(image: image)
        defer { window.dismiss() }
        let container = try #require(window.window.contentView)
        let left = CGPoint(x: container.bounds.width / 4, y: container.bounds.midY)
        let right = CGPoint(x: container.bounds.width * 0.75, y: container.bounds.midY)
        #expect(container.hitTest(left) === window.imageView)
        #expect(container.hitTest(right) == nil)
        window.toggleFlip()
        #expect(container.hitTest(left) == nil)
        #expect(container.hitTest(right) === window.imageView)
        window.showAdjustmentPanel()
        #expect(container.hitTest(left) === window.imageView)
        window.showAdjustmentPanel()
        #expect(container.hitTest(left) == nil)
    }

    @Test func contextMenuReusesOpacitySliderAndRefreshesItsLanguage() throws {
        let window = ImageWindow(image: NSImage(size: CGSize(width: 32, height: 32)))
        defer { window.dismiss() }
        let menu = try #require(window.imageView.menu)
        window.menuNeedsUpdate(menu)
        let container = try #require(menu.item(withMenuTag: .opacitySliderContext)?.view)
        let slider = try #require(SliderMenuItemFactory.slider(in: container))
        slider.doubleValue = 0.5
        let action = try #require(slider.action)
        try #require(NSApp.sendAction(action, to: slider.target, from: slider))
        #expect(window.imageView.opacityLevel == 0.5)
        SliderMenuItemFactory.update(container, value: 1, title: "旧言語")
        window.menuNeedsUpdate(menu)
        #expect(slider.accessibilityLabel() == L("adjust.opacity"))
        #expect(container.subviews.contains { ($0 as? NSTextField)?.stringValue == L("adjust.opacity") })
        #expect(slider.doubleValue == 0.5)
    }

    @Test func contextSubmenusLoadOnlyOnDemandAndReflectEdits() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 32, height: 32)
        let window = ImageWindow(image: image, imageManager: manager)
        defer {
            window.dismiss()
            try? FileManager.default.removeItem(at: directory)
        }
        let menu = try #require(window.imageView.menu)
        #expect(menu.numberOfItems == 0)
        window.toggleFlip()
        menu.delegate?.menuNeedsUpdate?(menu)
        let quit = try #require(menu.item(withMenuTag: .quit))
        let alternate = try #require(menu.item(withMenuTag: .quitWithoutSaving))
        #expect(quit.action == #selector(ImageWindow.quitApp))
        #expect(quit.keyEquivalentModifierMask == [.command])
        #expect(alternate.action == #selector(ImageWindow.quitAppWithoutSaving))
        #expect(alternate.isAlternate && alternate.keyEquivalentModifierMask == [.command, .option])
        let change = try #require(menu.item(withMenuTag: .changeImageSubmenu)?.submenu)
        let add = try #require(menu.item(withMenuTag: .addNewWindowSubmenu)?.submenu)
        let other = try #require(menu.item(withMenuTag: .otherSubmenu)?.submenu)
        #expect(menu.item(withMenuTag: .flipContext)?.state == .on)
        #expect([change, add, other].allSatisfy { $0.delegate === window && $0.items.isEmpty })

        let name = try #require(manager.registerImage(image, name: "sample"))
        window.displayName = name
        window.menuNeedsUpdate(change)
        let selected = try #require(change.items.first { $0.representedObject as? String == name })
        #expect(selected.action == #selector(ImageWindow.selectRegisteredImage(_:)))
        #expect(selected.state == .on)
        #expect(add.items.isEmpty && other.items.isEmpty)
        window.menuNeedsUpdate(add)
        #expect(add.items.last?.representedObject as? String == name)
        #expect(add.items.last?.action == #selector(ImageWindow.addNewWindowWithImage(_:)))

        window.applyRotation(45)
        window.applyOpacity(0.5)
        window.menuNeedsUpdate(menu)
        #expect(menu.item(withMenuTag: .otherSubmenu)?.submenu === other)
        try #require(window.imageView.applyCrop(.full.with(shape: .circle)))
        window.menuNeedsUpdate(other)
        #expect(other.item(withMenuTag: .resetCrop)?.isEnabled == true)
        #expect(other.items.first { $0.action == #selector(ImageWindow.resetRotation) }?.isEnabled == true)
        let deletion = try #require(other.items.first { $0.hasSubmenu }?.submenu)
        #expect(deletion.items.first?.representedObject as? String == name)
        window.menuNeedsUpdate(deletion)
        #expect(deletion.items.count == 1)

        try #require(manager.removeRegisteredImage(named: name))
        window.resetCrop()
        window.resetRotation()
        window.resetOpacity()
        window.menuNeedsUpdate(other)
        #expect(other.item(withMenuTag: .resetCrop)?.isEnabled == false)
        #expect(other.items.first { $0.action == #selector(ImageWindow.resetOpacity) }?.isEnabled == false)
        #expect(other.items.first { $0.hasSubmenu }?.isEnabled == false)
        window.menuNeedsUpdate(change)
        #expect(!change.items.contains { $0.representedObject as? String == name })
        window.menuDidClose(menu)
        #expect(!add.items.isEmpty)
        window.menuNeedsUpdate(menu)
        window.contextMenuCleanup.flush()
        #expect(!add.items.isEmpty)
        window.menuDidClose(menu)
        window.contextMenuCleanup.flush()
        #expect([change, add, other].allSatisfy { $0.items.isEmpty })
        window.menuNeedsUpdate(add)
        #expect(!add.items.isEmpty)
        #expect(!add.items.contains { $0.representedObject as? String == name })
    }

    @Test func floatingMenuReusesControlsUntilHidden() throws {
        let window = ImageWindow(image: try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64))
        defer { window.dismiss() }
        window.imageView.onDoubleClick?()
        weak var retainedMenu: FloatingMenuController?
        do {
            let menu = try #require(window.floatingMenuController)
            retainedMenu = menu
            #expect(menu.isVisible)
            menu.dismiss()
            window.floatingMenu(menu, didChangeOpacity: 0.5)
            window.floatingMenuDidSelectFlip(menu)
            #expect(window.imageView.isFlippedHorizontally)
            window.imageView.onDoubleClick?()
            #expect(window.floatingMenuController === menu)
            #expect(menu.currentOpacity == 0.5)
            window.floatingMenuDidSelectGhostMode(menu)
            #expect(window.window.ignoresMouseEvents)
            window.floatingMenuDidSelectResetDisplay(menu)
            #expect(!window.isGhostMode)
            #expect(!window.imageView.isFlippedHorizontally)
            #expect(window.imageView.opacityLevel == 1)
            window.floatingMenuDidSelectHide(menu)
            #expect(!menu.isVisible)
        }
        window.imageView.onDoubleClick?()
        #expect(window.floatingMenuController == nil)
        #expect(retainedMenu == nil)
        window.setHidden(false)
        #expect(window.window.isVisible)
        window.imageView.onDoubleClick?()
        let reopened = try #require(window.floatingMenuController)
        window.floatingMenuDidSelectClose(reopened)
        #expect(!window.window.isVisible && !reopened.isVisible)
    }

    @Test func cropFromMenuBlocksReentryAndDismissesOnHide() throws {
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64)
        let window = ImageWindow(image: image)
        defer { window.dismiss() }
        window.floatingMenuDidSelectCrop(FloatingMenuController())
        let editor = try #require(window.cropEditorController)
        window.enterCropModeAction()
        window.imageView.onDoubleClick?()
        #expect(window.cropEditorController === editor)
        #expect(window.floatingMenuController == nil)
        editor.flipTapped()
        editor.doneTapped()
        #expect(!window.isEditingCrop)
        #expect(window.imageView.savedCrop?.isFlippedInCrop == true)
        window.resetCrop()
        #expect(window.imageView.savedCrop == nil)
        #expect(window.imageView.image === image)
        window.enterCropMode()
        let pending = try #require(window.cropEditorController)
        pending.flipTapped()
        window.floatingMenuDidSelectRemoveBackground(FloatingMenuController())
        #expect(!window.isRemovingBackground)
        pending.cancelTapped()
        #expect(!window.isEditingCrop && window.imageView.savedCrop == nil)
        window.enterCropMode()
        let finalEditor = try #require(window.cropEditorController)
        finalEditor.flipTapped()
        window.setHidden(true)
        #expect(!finalEditor.isVisible)
        #expect(window.cropEditorController == nil)
        #expect(window.imageView.savedCrop == nil)
    }
}

@Suite("ImageWindow Notification Tests")
@MainActor
struct ImageWindowNotificationTests {
    private final class NotificationCapture: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [String] = []

        func record(_ trigger: String?) {
            lock.withLock {
                values.append(trigger ?? "")
            }
        }

        var trigger: String? {
            lock.withLock { values.last }
        }

        var triggers: [String] {
            lock.withLock { values }
        }
    }

    /// `imageWindow` が発行する状態変更通知を記録する。戻り値のオブザーバーはテスト終了時に解除すること。
    private func observeStateChanges(of imageWindow: ImageWindow, into capture: NotificationCapture) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(
            forName: AppConstants.imageWindowStateDidChange,
            object: imageWindow,
            queue: nil
        ) { notification in
            capture.record(notification.userInfo?[AppConstants.notificationTriggerKey] as? String)
        }
    }

    @Test func equivalentRotationDoesNotNotifyAgain() {
        let window = ImageWindow(image: NSImage(size: NSSize(width: 40, height: 20)))
        defer { window.dismiss() }
        let capture = NotificationCapture()
        let observer = observeStateChanges(of: window, into: capture)
        defer { NotificationCenter.default.removeObserver(observer) }
        window.applyRotation(45)
        window.applyRotation(405)
        window.applyRotation(-315)
        #expect(capture.triggers == [AppConstants.SnapshotTrigger.rotation.rawValue])
    }

    @Test func adjustmentPanelFollowsOnlyItsWindowUntilClosed() throws {
        let window = ImageWindow(image: try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 64))
        defer { window.dismiss() }
        window.floatingMenuDidSelectAdjust(FloatingMenuController())
        let panel = try #require(window.adjustmentPanelController)
        #expect(panel.isVisible)
        #expect(window.imageView.isAdjustmentPanelActive)
        window.imageView.scrollRotationHandler?(10)
        #expect(window.imageView.rotationAngle == 10 * AppConstants.dialScrollSensitivity)
        window.rotationPanel(panel, didChangeAngle: 0)
        #expect(window.imageView.rotationAngle == 0)
        let screen = try #require(NSScreen.main)
        window.window.setFrameOrigin(screen.visibleFrame.origin)
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window.window)
        #expect(panel.currentPosition == window.imageFrameInScreen.origin)
        window.adjustmentPanel(panel, didSelectMonitor: screen)
        #expect(screen.visibleFrame.intersects(window.window.frame))
        window.showAdjustmentPanel()
        #expect(!panel.isVisible)
        #expect(window.adjustmentPanelController == nil)
        #expect(window.imageView.scrollRotationHandler == nil)
        #expect(!window.imageView.isAdjustmentPanelActive)
        let previous = panel.currentPosition
        window.showAdjustmentPanel()
        window.window.setFrameOrigin(CGPoint(x: previous.x + 20, y: previous.y))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window.window)
        #expect(panel.currentPosition == previous)
        #expect(window.adjustmentPanelController?.currentPosition == window.imageFrameInScreen.origin)
        window.setHidden(true)
        #expect(window.adjustmentPanelController == nil)
        #expect(!window.imageView.isAdjustmentPanelActive)
    }

    @Test func backgroundRemovalBlocksCropEditor() {
        let window = ImageWindow(image: NSImage(size: NSSize(width: 10, height: 10)))
        window.isRemovingBackground = true
        window.enterCropMode()
        #expect(!window.isEditingCrop)
        #expect(!window.isRemoveBackgroundAvailable)
    }

    @Test(arguments: [true, false])
    func confirmingUnchangedCropKeepsImageAndFractionalSize(hasCrop: Bool) throws {
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 50, height: 50)
        let imageWindow = ImageWindow(image: source)
        defer { imageWindow.dismiss() }
        let crop = CropRect(x: 0.25, y: 0, width: 0.5, height: 1)
        if hasCrop { #expect(imageWindow.imageView.applyCrop(crop)) }
        imageWindow.setPositionAndSize(origin: .zero, size: CGSize(width: 140, height: 234.3))
        let frame = imageWindow.imageFrameInScreen
        let image = imageWindow.imageView.image
        let saved = imageWindow.imageView.savedCrop
        let capture = NotificationCapture()
        let observer = observeStateChanges(of: imageWindow, into: capture)
        defer { NotificationCenter.default.removeObserver(observer) }

        #expect(imageWindow.cropEditorDidConfirm(CropEditorPanelController(), cropRect: saved ?? .full))

        #expect(imageWindow.imageView.image === image)
        #expect(imageWindow.imageView.savedCrop == saved)
        #expect(imageWindow.imageFrameInScreen == frame)
        #expect(capture.triggers == [AppConstants.SnapshotTrigger.editing.rawValue])
    }

    @Test("サイズ変更時に状態変更通知が送られる")
    func sizeChangePostsStateNotification() {
        let image = NSImage(size: NSSize(width: 10, height: 10))
        let imageWindow = ImageWindow(image: image)
        defer { imageWindow.window.orderOut(nil) }

        let capture = NotificationCapture()
        let observer = observeStateChanges(of: imageWindow, into: capture)
        defer { NotificationCenter.default.removeObserver(observer) }

        imageWindow.imageView.onSizeChanged?()

        #expect(capture.trigger == AppConstants.SnapshotTrigger.size.rawValue)
    }

    @Test("setPositionAndSize は画像基準の原点・サイズで配置し位置とサイズの変更を通知する", arguments: [0.0, 30.0])
    func setPositionAndSizeUsesImageSpace(rotation: Double) {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 50)))
        defer { imageWindow.window.orderOut(nil) }
        imageWindow.applyRotation(CGFloat(rotation))

        let capture = NotificationCapture()
        let observer = observeStateChanges(of: imageWindow, into: capture)
        defer { NotificationCenter.default.removeObserver(observer) }

        imageWindow.setPositionAndSize(origin: NSPoint(x: 300, y: 400), size: NSSize(width: 400, height: 200))

        let imageSize = imageWindow.imageView.frame.size
        #expect(abs(imageSize.width - 400) < AppConstants.floatingPointTolerance)
        #expect(abs(imageSize.height - 200) < AppConstants.floatingPointTolerance)
        // captureState と同じく imageView の実際のスクリーン座標で、指定した原点と一致することを確認
        let imageOrigin = imageWindow.imageFrameInScreen.origin
        #expect(abs(imageOrigin.x - 300) < AppConstants.floatingPointTolerance)
        #expect(abs(imageOrigin.y - 400) < AppConstants.floatingPointTolerance)
        #expect(capture.triggers.contains(AppConstants.SnapshotTrigger.position.rawValue))
        #expect(capture.triggers.contains(AppConstants.SnapshotTrigger.size.rawValue))
    }

    @Test("setPositionAndSize はサイズが変わらなければ .size を通知しない")
    func setPositionAndSizeWithoutResize() {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 50)))
        defer { imageWindow.window.orderOut(nil) }
        let currentSize = imageWindow.imageView.frame.size

        let capture = NotificationCapture()
        let observer = observeStateChanges(of: imageWindow, into: capture)
        defer { NotificationCenter.default.removeObserver(observer) }

        imageWindow.setPositionAndSize(origin: NSPoint(x: 10, y: 20), size: currentSize)

        #expect(capture.triggers == [AppConstants.SnapshotTrigger.position.rawValue])
        // 高さを優先して縦横比を維持する場合、要求幅だけが異なってもサイズは変わらない。
        let wider = CGSize(width: currentSize.width + 1, height: currentSize.height)
        imageWindow.setPositionAndSize(origin: NSPoint(x: 15, y: 25), size: wider)
        #expect(imageWindow.imageView.frame.size == currentSize)
        #expect(capture.triggers == Array(repeating: AppConstants.SnapshotTrigger.position.rawValue, count: 2))
    }

    @Test("位置・サイズのリセットは回転・反転・不透明度を保ち、既定の高さで画面中央に置く")
    func resetPositionAndSizeKeepsOtherAdjustments() {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 50)))
        defer { imageWindow.window.orderOut(nil) }
        imageWindow.applyRotation(30)
        imageWindow.toggleFlip()
        imageWindow.applyOpacity(0.5)
        imageWindow.setPositionAndSize(origin: NSPoint(x: 5, y: 5), size: NSSize(width: 300, height: 150))

        imageWindow.resetPositionAndSize()

        let imageSize = imageWindow.imageView.frame.size
        #expect(abs(imageSize.height - AppConstants.defaultWindowHeight) < AppConstants.floatingPointTolerance)
        #expect(abs(imageSize.width - AppConstants.defaultWindowHeight * 2) < AppConstants.floatingPointTolerance)
        #expect(abs(imageWindow.imageView.rotationAngle - 30) < AppConstants.floatingPointTolerance)
        #expect(imageWindow.imageView.isFlippedHorizontally)
        #expect(abs(imageWindow.imageView.opacityLevel - 0.5) < AppConstants.floatingPointTolerance)
        let expectedOrigin = GeometryUtils.centeredOrigin(size: imageSize, in: NSScreen.mainFrameOrFallback)
        let imageOrigin = imageWindow.imageFrameInScreen.origin
        #expect(abs(imageOrigin.x - expectedOrigin.x) < AppConstants.floatingPointTolerance)
        #expect(abs(imageOrigin.y - expectedOrigin.y) < AppConstants.floatingPointTolerance)
    }

    @Test("画面中央への配置は画像を可視領域の中央に置き、位置の変更を通知する", arguments: [0.0, 30.0])
    func centerOnScreenCentersImageAndPostsPosition(rotation: Double) throws {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 50)))
        defer { imageWindow.window.orderOut(nil) }
        imageWindow.applyRotation(CGFloat(rotation))
        let visibleFrame = try #require(imageWindow.window.screen ?? NSScreen.main).visibleFrame
        let sizeBefore = imageWindow.imageView.frame.size

        let capture = NotificationCapture()
        let observer = observeStateChanges(of: imageWindow, into: capture)
        defer { NotificationCenter.default.removeObserver(observer) }

        imageWindow.centerOnScreen()

        let imageFrame = imageWindow.imageFrameInScreen
        #expect(abs(imageFrame.midX - visibleFrame.midX) < AppConstants.floatingPointTolerance)
        #expect(abs(imageFrame.midY - visibleFrame.midY) < AppConstants.floatingPointTolerance)
        #expect(abs(imageFrame.width - sizeBefore.width) < AppConstants.floatingPointTolerance)
        #expect(abs(imageFrame.height - sizeBefore.height) < AppConstants.floatingPointTolerance)
        #expect(capture.triggers == [AppConstants.SnapshotTrigger.position.rawValue])
    }

    @Test("回転を何度変えても画像の位置がずれない")
    func repeatedRotationKeepsImagePosition() {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 333, height: 501)))
        defer { imageWindow.window.orderOut(nil) }
        imageWindow.setPositionAndSize(origin: NSPoint(x: 200.5, y: 300.5), size: NSSize(width: 333, height: 501))
        let before = imageWindow.imageFrameInScreen

        for step in 1...300 {
            imageWindow.applyRotation(CGFloat(step) * 1.37)
        }
        imageWindow.applyRotation(0)

        let after = imageWindow.imageFrameInScreen
        #expect(abs(after.midX - before.midX) < AppConstants.floatingPointTolerance)
        #expect(abs(after.midY - before.midY) < AppConstants.floatingPointTolerance)
    }

    @Test("setPositionAndSize は非有限値を無視する")
    func setPositionAndSizeIgnoresNonFinite() {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 50)))
        defer { imageWindow.window.orderOut(nil) }
        let frameBefore = imageWindow.window.frame

        imageWindow.setPositionAndSize(origin: NSPoint(x: CGFloat.nan, y: 0), size: NSSize(width: 100, height: 50))
        imageWindow.setPositionAndSize(origin: .zero, size: NSSize(width: 100, height: CGFloat.infinity))

        let frameAfter = imageWindow.window.frame
        #expect(abs(frameAfter.minX - frameBefore.minX) < AppConstants.floatingPointTolerance)
        #expect(abs(frameAfter.minY - frameBefore.minY) < AppConstants.floatingPointTolerance)
        #expect(abs(frameAfter.width - frameBefore.width) < AppConstants.floatingPointTolerance)
        #expect(abs(frameAfter.height - frameBefore.height) < AppConstants.floatingPointTolerance)
    }

    @Test("配置の共通入口は非有限の位置・サイズを無視する")
    func placementIgnoresNonFinite() {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 50)))
        defer { imageWindow.window.orderOut(nil) }
        let imageFrameBefore = imageWindow.imageFrameInScreen

        imageWindow.setImageOrigin(NSPoint(x: CGFloat.nan, y: 0))
        imageWindow.adjustWindowForRotation(imageSize: NSSize(width: CGFloat.infinity, height: 50))
        imageWindow.placeImage(center: NSPoint(x: 0, y: -CGFloat.infinity), size: NSSize(width: 100, height: 50))

        let imageFrameAfter = imageWindow.imageFrameInScreen
        #expect(abs(imageFrameAfter.minX - imageFrameBefore.minX) < AppConstants.floatingPointTolerance)
        #expect(abs(imageFrameAfter.minY - imageFrameBefore.minY) < AppConstants.floatingPointTolerance)
        #expect(abs(imageFrameAfter.width - imageFrameBefore.width) < AppConstants.floatingPointTolerance)
        #expect(abs(imageFrameAfter.height - imageFrameBefore.height) < AppConstants.floatingPointTolerance)
    }

    @Test("setPositionAndSize は preferWidth 指定時に幅から縦横比を保ってサイズを更新する")
    func setPositionAndSizeWidthOnlyChange() {
        let imageWindow = ImageWindow(image: NSImage(size: NSSize(width: 200, height: 100)))
        defer { imageWindow.window.orderOut(nil) }
        // 高さに小数端数がある状態でも preferWidth: true で幅編集が確実に反映されることを検証
        imageWindow.setPositionAndSize(origin: NSPoint(x: 50, y: 50), size: NSSize(width: 300.6, height: 150.3))

        imageWindow.setPositionAndSize(
            origin: NSPoint(x: 100, y: 100),
            size: NSSize(width: 400, height: 150),
            preferWidth: true
        )

        let updated = imageWindow.imageView.frame.size
        #expect(abs(updated.width - 400) < AppConstants.floatingPointTolerance)
        #expect(abs(updated.height - 200) < AppConstants.floatingPointTolerance)
    }

    @Test("calculateWindowSize はサイズ 0 や極端な横長でも有効なサイズを返す")
    func calculateWindowSizeEdgeCases() {
        let zeroResult = ImageWindow.calculateWindowSize(imageSize: .zero, maxHeight: 600)
        #expect(zeroResult.width == 600)
        #expect(zeroResult.height == 600)

        let extremeWide = ImageWindow.calculateWindowSize(
            imageSize: NSSize(width: 16_000, height: 100), maxHeight: 600
        )
        #expect(extremeWide.width <= AppConstants.maxImageHeight)
        #expect(extremeWide.height >= 1)
    }
}
