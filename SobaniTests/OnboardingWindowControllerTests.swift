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

private extension OnboardingWindowController {
    func press(_ key: String) throws {
        let current = try #require(contentContainer)
        let buttons = current.subviews.compactMap { $0 as? NSButton }
        let button = try #require(buttons.first { $0.title == L(key) })
        try #require(button.sendAction(button.action, to: button.target))
    }
}
