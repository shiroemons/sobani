import AppKit
import Testing
@testable import Sobani

@Suite @MainActor struct OnboardingWindowControllerTests {

    // MARK: - navigationButtonConfig Tests

    /// 最初のステップではback非表示、skip・next表示を検証
    @Test func navigationButtonConfig_firstStep() {
        let config = OnboardingWindowController.navigationButtonConfig(
            currentStep: 0, totalSteps: 4
        )
        #expect(config.showBack == false)
        #expect(config.showSkip == true)
        #expect(config.showNext == true)
        #expect(config.showStart == false)
        #expect(config.showClose == false)
    }

    /// 中間ステップではback・skip・next表示を検証
    @Test func navigationButtonConfig_middleStep() {
        let config = OnboardingWindowController.navigationButtonConfig(
            currentStep: 1, totalSteps: 4
        )
        #expect(config.showBack == true)
        #expect(config.showSkip == true)
        #expect(config.showNext == true)
        #expect(config.showStart == false)
        #expect(config.showClose == false)
    }

    /// 最終ステップではstart・close表示、skip・next非表示を検証
    @Test func navigationButtonConfig_lastStep() {
        let config = OnboardingWindowController.navigationButtonConfig(
            currentStep: 3, totalSteps: 4
        )
        #expect(config.showBack == true)
        #expect(config.showSkip == false)
        #expect(config.showNext == false)
        #expect(config.showStart == true)
        #expect(config.showClose == true)
    }

    /// totalSteps=1の場合、最初かつ最終ステップとして扱われることを検証
    @Test func navigationButtonConfig_singleStep() {
        let config = OnboardingWindowController.navigationButtonConfig(
            currentStep: 0, totalSteps: 1
        )
        #expect(config.showBack == false)
        #expect(config.showSkip == false)
        #expect(config.showNext == false)
        #expect(config.showStart == true)
        #expect(config.showClose == true)
    }

    // MARK: - pageIndicatorDotFrames Tests

    /// 4ステップで正しい数のフレームが返ることを検証
    @Test func pageIndicatorDotFrames_fourSteps_returnsCorrectCount() {
        let frames = OnboardingWindowController.pageIndicatorDotFrames(
            totalSteps: 4, containerWidth: 400, dotSize: 8, dotSpacing: 12
        )
        #expect(frames.count == 4)
    }

    /// 各フレームのサイズがdotSizeに一致することを検証
    @Test func pageIndicatorDotFrames_dotSizeMatchesFrameSize() {
        let dotSize: CGFloat = 8
        let frames = OnboardingWindowController.pageIndicatorDotFrames(
            totalSteps: 4, containerWidth: 400, dotSize: dotSize, dotSpacing: 12
        )
        for frame in frames {
            #expect(frame.width == dotSize)
            #expect(frame.height == dotSize)
        }
    }

    /// フレームが中央揃えになっていることを検証
    @Test func pageIndicatorDotFrames_centeredInContainer() throws {
        let containerWidth: CGFloat = 400
        let dotSize: CGFloat = 8
        let dotSpacing: CGFloat = 12
        let totalSteps = 4
        let frames = OnboardingWindowController.pageIndicatorDotFrames(
            totalSteps: totalSteps, containerWidth: containerWidth,
            dotSize: dotSize, dotSpacing: dotSpacing
        )
        let firstFrame = try #require(frames.first)
        let lastFrame = try #require(frames.last)
        let totalWidth = CGFloat(totalSteps) * dotSize + CGFloat(totalSteps - 1) * dotSpacing
        let expectedStartX = (containerWidth - totalWidth) / 2
        #expect(abs(firstFrame.origin.x - expectedStartX) < AppConstants.floatingPointTolerance)
        let expectedEndX = expectedStartX + totalWidth
        let lastEndX = lastFrame.origin.x + lastFrame.width
        #expect(abs(lastEndX - expectedEndX) < AppConstants.floatingPointTolerance)
    }

    /// 1ステップの場合、1つのフレームが中央に配置されることを検証
    @Test func pageIndicatorDotFrames_singleStep() throws {
        let containerWidth: CGFloat = 400
        let dotSize: CGFloat = 8
        let frames = OnboardingWindowController.pageIndicatorDotFrames(
            totalSteps: 1, containerWidth: containerWidth, dotSize: dotSize, dotSpacing: 12
        )
        #expect(frames.count == 1)
        let frame = try #require(frames.first)
        let expectedX = (containerWidth - dotSize) / 2
        #expect(abs(frame.origin.x - expectedX) < AppConstants.floatingPointTolerance)
    }

    // MARK: - step3HotkeyRows Tests

    /// Step 3 の行が全操作について、設定されたショートカットと操作名から作られることを検証
    @Test func step3HotkeyRows_reflectConfiguredShortcuts() {
        let customKeyCode: UInt16 = 46  // kVK_ANSI_M
        let rows = OnboardingWindowController.step3HotkeyRows(enabled: true, shortcut: { action in
            action == .toggleVisibility
                ? (keyCode: customKeyCode, modifiers: [.command, .shift])
                : (keyCode: AppConstants.optionHKeyCode, modifiers: .option)
        }, displayKey: displayDefaultLayoutShortcut)
        let actions = AppDelegate.KeyboardAction.allCases
        #expect(rows.count == actions.count)
        #expect(rows.map(\.description) == actions.map(\.label))
        #expect(rows.first?.key == "⇧⌘M")
        #expect(rows.dropFirst().allSatisfy { $0.key == "⌥H" })
    }

    /// 操作を絞った場合はその操作の行だけが作られることを検証
    @Test func step3HotkeyRows_onlyRequestedActions() {
        let rows = OnboardingWindowController.step3HotkeyRows(actions: [.toggleManagement], enabled: true, shortcut: { _ in
            (keyCode: AppConstants.optionMKeyCode, modifiers: .option)
        }, displayKey: displayDefaultLayoutShortcut)
        #expect(rows == [
            OnboardingWindowController.HotkeyRow(
                key: "⌥M", description: AppDelegate.KeyboardAction.toggleManagement.label
            )
        ])
    }

    @Test func disabledHotkeysDoNotAppearAndFailedRegistrationsAreMarked() {
        let action = AppDelegate.KeyboardAction.toggleVisibility
        let disabled = OnboardingWindowController.step3HotkeyRows(actions: [action], enabled: false, shortcut: { _ in
            (keyCode: AppConstants.optionHKeyCode, modifiers: .option)
        })
        let unavailable = OnboardingWindowController.step3HotkeyRows(actions: [action], enabled: true, shortcut: { _ in nil })
        #expect(disabled.isEmpty)
        #expect(unavailable.first?.key == L("onboarding.hotkey.unavailable"))
    }

    private func displayDefaultLayoutShortcut(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> String {
        KeyCodeMapper.shortcutDisplayString(keyCode: keyCode, modifiers: modifiers, layoutCharacter: { _ in nil })
    }

    // MARK: - Lifecycle Tests

    @Test func changesRefreshTheCurrentPageAndStartClosesBeforeCallingFinish() async throws {
        let suite = "onboarding-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = OnboardingManager(defaults: defaults)
        let controller = OnboardingWindowController(onboardingManager: manager)
        var events: [String] = []
        controller.onFinish = { events.append("finish") }
        controller.show { events.append("complete") }
        defer { controller.contentContainer?.window?.close() }
        let container = try #require(controller.contentContainer)
        let window = try #require(container.window)
        window.title = ""
        NotificationCenter.default.post(name: .languageDidChange, object: nil)
        #expect(window.title == L("onboarding.title"))
        try controller.press("onboarding.button.next")
        try controller.press("onboarding.button.next")
        let title = L("onboarding.step3.title")
        let label = try #require(container.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == title })
        label.stringValue = ""
        NotificationCenter.default.post(name: CarbonHotkeyManager.registrationDidChange, object: CarbonHotkeyManager.shared)
        #expect(container.subviews.contains { ($0 as? NSTextField)?.stringValue == title })
        try controller.press("onboarding.button.next")
        try controller.press("onboarding.button.start")
        #expect(!manager.shouldShowOnboarding)
        #expect(!controller.isVisible)
        #expect(events == ["complete"])
        for _ in 0..<100 where events.count == 1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(events == ["complete", "finish"])
    }

    @Test func reopeningKeepsProgressAndAddingImageCompletesGuideFirst() throws {
        let suite = "onboarding-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let manager = OnboardingManager(defaults: defaults)
        let controller = OnboardingWindowController(onboardingManager: manager)
        var events: [String] = []
        controller.onAddImage = { events.append("add") }
        controller.onFinish = { events.append("finish") }
        controller.show { events.append("complete") }
        defer { controller.contentContainer?.window?.close() }
        let container = try #require(controller.contentContainer)
        let press = controller.press
        func hasTitle(_ key: String) -> Bool {
            container.subviews.contains { ($0 as? NSTextField)?.stringValue == L(key) }
        }
        #expect(hasTitle("onboarding.step1.title"))
        try press("onboarding.button.next")
        controller.show { events.append("replacement") }
        #expect(controller.contentContainer === container)
        #expect(hasTitle("onboarding.step2.title"))
        try press("onboarding.button.next")
        #expect(hasTitle("onboarding.step3.title"))
        try press("onboarding.button.prev")
        #expect(hasTitle("onboarding.step2.title"))
        try press("onboarding.button.next")
        try press("onboarding.button.next")
        #expect(hasTitle("onboarding.step4.title"))
        #expect(manager.shouldShowOnboarding)
        try press("onboarding.step4.cta")
        #expect(!manager.shouldShowOnboarding)
        #expect(!controller.isVisible)
        #expect(controller.contentContainer == nil)
        #expect(events == ["complete", "add"])

        controller.show { events.append("skipped") }
        try press("onboarding.button.skip")
        #expect(events == ["complete", "add", "skipped"])
    }

    /// 表示前は非表示扱いで、最前面化も何もしないことを検証
    @Test func isVisible_falseBeforeShow() {
        let controller = OnboardingWindowController()
        #expect(controller.isVisible == false)
        controller.bringToFront()
        #expect(controller.isVisible == false)
    }
}

extension WindowSessionTests {
    @MainActor private final class StatusButtonTarget: NSObject {
        var clicks = 0
        @objc func clicked(_ sender: NSButton) { clicks += 1 }
    }

    @Test("画像横から開いたガイドは登録済みのキーに追従し、閉じた後に選んだ操作だけを実行する", arguments: [true, false])
    func guideFollowsRegisteredShortcutsAndCompletesBeforeAction(addImage: Bool) async throws {
        let recorder = CarbonHotkeyManagerTests.Recorder()
        session.hotkeyManager = CarbonHotkeyManager(backend: recorder.backend)
        let shortcut = AppDelegate.HotkeyBinding(action: .toggleVisibility, keyCode: 122, modifiers: .option)
        session.hotkeyManager.registerAll(config: .init(bindings: [shortcut]))
        let welcome = try showFirstLaunch()
        welcome.start()
        #expect(welcome.showingTips)
        #expect(!images.hasCustomDefault)
        #expect(session.zOrderedWindows.first?.imageView.sourceImage === welcome.mascot)
        welcome.openGuide()
        #expect(session.firstLaunchController == nil)
        let guide = try #require(session.onboardingController)
        let container = try #require(guide.contentContainer)
        func shows(_ text: String) -> Bool {
            container.descendants(of: NSTextField.self).contains { $0.stringValue == text }
        }
        try guide.press("onboarding.button.next")
        #expect(shows("⌥F1"))
        try guide.press("onboarding.button.next")
        #expect(shows("⌥F1"))
        #expect(shows(L("onboarding.hotkey.unavailable")))
        session.hotkeySettings.isEnabled = false
        session.hotkeyManager.unregisterAll()
        #expect(!shows("⌥F1"))
        #expect(shows(L("onboarding.hotkey.disabled")))
        try guide.press("onboarding.button.prev")
        #expect(!shows("⌥F1"))
        #expect(shows(L("onboarding.hotkey.unavailable")))
        #expect(shows(L("onboarding.hotkey.disabled")))
        try guide.press("onboarding.button.next")
        try guide.press("onboarding.button.next")

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let target = StatusButtonTarget()
        item.button?.target = target
        item.button?.action = #selector(StatusButtonTarget.clicked(_:))
        session.statusItem = item
        defer { NSStatusBar.system.removeStatusItem(item) }
        var selections = 0
        let file = directory.appendingPathComponent("guide.png")
        try createTestPNGData().write(to: file)
        session.selectImageFile = { [weak session] panel in
            #expect(session?.onboardingController == nil)
            #expect(panel.title == L("dialog.select_default_image"))
            selections += 1
            return file
        }
        try guide.press(addImage ? "onboarding.step4.cta" : "onboarding.button.start")
        #expect(session.onboardingController == nil)
        #expect(!session.onboardingManager.shouldShowOnboarding)
        if !addImage {
            let deadline = ContinuousClock.now + .seconds(2)
            while target.clicks == 0, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        #expect(target.clicks == (addImage ? 0 : 1))
        #expect(selections == (addImage ? 1 : 0))
        #expect(images.hasCustomDefault == addImage)
    }
}

extension WindowSessionTests {
    private func showFirstLaunch(images source: ImageManager? = nil) throws -> FirstLaunchController {
        session.onboardingManager.reset()
        session.restoreWindowSession(images: source ?? images)
        return try #require(session.firstLaunchController)
    }

    @Test func closingThePickerKeepsTheMascotAndTheGuideCanBeReopened() throws {
        let welcome = try showFirstLaunch()
        #expect(session.zOrderedWindows.isEmpty)
        let file = directory.appendingPathComponent("unconfirmed.png")
        try createTestPNGData().write(to: file)
        #expect(welcome.drop([file]))
        welcome.close()
        #expect(session.firstLaunchController == nil)
        #expect(!session.onboardingManager.shouldShowOnboarding)
        #expect(!images.hasCustomDefault)
        #expect(session.zOrderedWindows.count == 1)
        #expect(session.zOrderedWindows.first?.imageView.sourceImage === welcome.mascot)
        session.showOnboarding()
        let guide = try #require(session.onboardingController)
        #expect(guide.isVisible)
        #expect(guide.onFinish != nil)
        session.showOnboarding()
        #expect(session.onboardingController === guide)
        guide.contentContainer?.window?.close()
        #expect(session.onboardingController == nil)
        session.showOnboarding()
        let reopened = try #require(session.onboardingController)
        #expect(reopened.isVisible)
        #expect(reopened !== guide)
    }

    @Test(arguments: ["custom", "registered", "finished", "earlier"])
    func existingUsersKeepTheirDefaultWithoutChoosingAgain(_ setup: String) throws {
        let manager = session.onboardingManager
        manager.reset()
        if setup == "custom" || setup == "registered" {
            let file = directory.appendingPathComponent("existing.png")
            try createTestPNGData().write(to: file)
            if setup == "custom" {
                try #require(images.setCustomDefault(from: file))
            } else {
                try #require(images.registerImage(from: file) != nil)
            }
        } else {
            let version = setup == "earlier" ? 1 : AppConstants.Onboarding.currentVersion
            session.preferences.defaults.set(version, forKey: AppConstants.Onboarding.completedVersionKey)
        }
        let previous = try #require(images.defaultImage())
        session.restoreWindowSession(images: images)
        #expect(session.firstLaunchController == nil)
        #expect(!manager.shouldShowOnboarding)
        #expect(session.zOrderedWindows.first?.imageView.sourceImage === previous)
        #expect(images.hasCustomDefault == (setup == "custom"))
    }

    @Test func firstImageIsOnlyCommittedAfterPreviewAndCanBeChangedFromTips() async throws {
        let welcome = try showFirstLaunch()
        let panel = welcome.panel
        let file = directory.appendingPathComponent("photo.png")
        try createTestPNGData().write(to: file)
        session.selectImageFile = { dialog in
            #expect(dialog.title == L("dialog.select_default_image"))
            #expect(!dialog.allowsMultipleSelection)
            return file
        }
        #expect(!welcome.usesCustomImage)
        #expect(!welcome.showingTips)
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        try await host.waitForLayout { panel.isVisible && host.view.frame.width == AppConstants.Onboarding.width }
        try host.click(at: CGPoint(x: host.view.bounds.width * 0.75, y: host.view.bounds.midY))
        try await host.waitForLayout { welcome.usesCustomImage }
        #expect(welcome.usesCustomImage)
        #expect(welcome.candidate?.file.url.lastPathComponent == file.lastPathComponent)
        #expect(!images.hasCustomDefault)
        #expect(session.onboardingManager.shouldShowOnboarding)
        #expect(session.zOrderedWindows.isEmpty)
        let preview = try #require(welcome.candidate?.preview)
        session.selectImageFile = { _ in nil }
        welcome.chooseFile()
        #expect(panel.isVisible)
        #expect(welcome.candidate?.preview === preview)
        let alternate = welcome.alternateLanguage
        welcome.switchLanguage()
        #expect(session.preferences.language == alternate)
        #expect(welcome.alternateLanguage != alternate)
        #expect(welcome.usesCustomImage)
        #expect(welcome.candidate?.preview === preview)
        welcome.selectMascot()
        #expect(!welcome.usesCustomImage)
        welcome.selectCustomImage()
        welcome.start()
        let window = try #require(session.zOrderedWindows.first)
        #expect(welcome.showingTips)
        #expect(!session.onboardingManager.shouldShowOnboarding)
        #expect(window.window.isVisible)
        #expect(!panel.frame.intersects(window.window.frame))
        #expect(panel.visibleScreenFrame.contains(panel.frame))
        #expect(window.imageView.sourceImage === images.defaultImage())
        #expect(images.hasCustomDefault)
        window.hideThisWindow()
        welcome.showPicker()
        #expect(welcome.usesCustomImage)
        welcome.selectMascot()
        #expect(images.hasCustomDefault)
        welcome.start()
        #expect(!images.hasCustomDefault)
        #expect(session.zOrderedWindows.count == 1)
        #expect(!window.isHidden)
        #expect(window.imageView.sourceImage === welcome.mascot)
        welcome.close()
        #expect(session.firstLaunchController == nil)
        #expect(window.window.isVisible)
    }

    @Test func invalidOrChangedDropCanBeRetriedWithoutCompletingSetup() async throws {
        let welcome = try showFirstLaunch()
        let file = directory.appendingPathComponent("drop.png")
        try createTestPNGData().write(to: file)
        #expect(!welcome.drop([file, file]))
        #expect(welcome.selectionError == .multipleImages)
        #expect(welcome.selectionError?.message == L("welcome.one_image"))
        #expect(welcome.drop([file]))
        #expect(welcome.selectionError == nil)
        let invalid = directory.appendingPathComponent("broken.png")
        try Data("broken".utf8).write(to: invalid)
        #expect(!welcome.drop([invalid]))
        #expect(welcome.selectionError == .unreadable)
        #expect(welcome.selectionError?.message.contains("\(AppConstants.maxImagePixelDimension)") == true)
        let panel = welcome.panel
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        try await host.waitForLayout { panel.isVisible && host.view.frame.width == AppConstants.Onboarding.width }
        #expect(welcome.candidate?.file.url.lastPathComponent == file.lastPathComponent)
        try FileManager.default.removeItem(at: file)
        welcome.start()
        #expect(welcome.selectionError == .changed)
        #expect(welcome.selectionError?.message == L("welcome.changed"))
        #expect(!images.hasCustomDefault)
        #expect(welcome.panel.isVisible)
        #expect(session.onboardingManager.shouldShowOnboarding)
        try createTestPNGData().write(to: file)
        #expect(welcome.drop([file]))
        let destination = try #require(images.customDefaultURL)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        welcome.start()
        #expect(welcome.selectionError == .saveFailed)
        #expect(welcome.selectionError?.message == L("welcome.save_failed"))
        #expect(welcome.usesCustomImage)
        #expect(!welcome.showingTips)
        #expect(session.zOrderedWindows.isEmpty)
        #expect(session.onboardingManager.shouldShowOnboarding)
        try FileManager.default.removeItem(at: destination)
        welcome.start()
        #expect(welcome.showingTips)
        #expect(images.hasCustomDefault)
        #expect(session.zOrderedWindows.count == 1)
    }

    @Test func unavailableMascotLeavesThePickerOpenForAnotherChoice() throws {
        let source = ImageManager(baseDirectory: directory, loadBundledImage: { nil })
        let welcome = try showFirstLaunch(images: source)
        welcome.start()
        #expect(welcome.selectionError == .unreadable)
        #expect(welcome.panel.isVisible)
        #expect(session.onboardingManager.shouldShowOnboarding)
        let file = directory.appendingPathComponent("other.png")
        try createTestPNGData().write(to: file)
        #expect(welcome.drop([file]))
        welcome.start()
        #expect(welcome.showingTips)
        #expect(session.zOrderedWindows.first?.imageView.sourceImage === source.defaultImage())
    }

    @Test func changingTheDefaultFromQuickSettingsDiscardsUnconfirmedChoices() throws {
        let welcome = try showFirstLaunch()
        let preview = directory.appendingPathComponent("preview.png")
        try createTestPNGData().write(to: preview)
        #expect(welcome.drop([preview]))
        let file = directory.appendingPathComponent("settings.tiff")
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 40, height: 20)
        try #require(image.tiffRepresentation).write(to: file)
        session.changeDefaultImage(from: file, in: images)
        #expect(!welcome.panel.isVisible)
        #expect(session.firstLaunchController == nil)
        #expect(images.hasCustomDefault)
        #expect(session.zOrderedWindows.first?.imageView.aspectRatio == 2)
        #expect(session.zOrderedWindows.count == 1)
        #expect(session.zOrderedWindows.first?.imageView.sourceImage === images.defaultImage())
    }

    @Test func returnStartsWithTheMascotAndThenDismissesTheTips() async throws {
        let welcome = try showFirstLaunch()
        let panel = welcome.panel
        for step in 0..<2 {
            let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
            ))
            try await host.waitForLayout { panel.performKeyEquivalent(with: event) }
            try await host.waitForLayout { step == 0 ? welcome.showingTips : !panel.isVisible }
        }
        #expect(session.firstLaunchController == nil)
        #expect(session.zOrderedWindows.count == 1)
        #expect(session.zOrderedWindows.first?.imageView.sourceImage === welcome.mascot)
    }
}

private extension OnboardingWindowController {
    func press(_ key: String) throws {
        let current = try #require(contentContainer)
        let buttons = current.subviews.compactMap { $0 as? NSButton }
        let button = try #require(buttons.first { $0.title == L(key) })
        try #require(button.sendAction(button.action, to: button.target))
    }
}
