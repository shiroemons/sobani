import AppKit
import Foundation
import Testing
@testable import Sobani

/// FloatingMenuControllerのテスト可能なロジックを検証するテスト
@Suite(.serialized) @MainActor struct FloatingMenuControllerTests {

    // MARK: - Initial State

    /// 初期状態でisVisibleがfalseであることを検証
    @Test func initialState_isNotVisible() {
        let sut = FloatingMenuController()
        #expect(!sut.isVisible)
    }

    /// 初期状態でdelegateがnilであることを検証
    @Test func initialState_delegateIsNil() {
        let sut = FloatingMenuController()
        #expect(sut.delegate == nil)
    }

    // MARK: - Dismiss

    @Test(arguments: [true, false])
    func escapeDismissesMenuButReachesOtherWindows(targetIsOwner: Bool) throws {
        let sut = FloatingMenuController()
        let owner = NSWindow()
        let target = targetIsOwner ? owner : NSWindow()
        defer { sut.dismiss() }
        sut.show(atScreenPoint: .zero, in: owner)
        func key(_ characters: String, keyCode: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: target.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode
            ))
        }

        let letter = try key("a", keyCode: 0)
        #expect(sut.handleLocalEvent(letter) === letter)
        #expect(sut.isVisible)
        let escape = try key("\u{1B}", keyCode: AppConstants.escKeyCode)
        try #require(escape.window === target)
        let forwarded = sut.handleLocalEvent(escape)
        #expect(!sut.isVisible)
        #expect(forwarded === (targetIsOwner ? nil : escape))

        sut.show(atScreenPoint: .zero, in: owner)
        sut.show(atScreenPoint: .zero, in: target)
        NSApplication.shared.sendEvent(letter)
        #expect(sut.isVisible)
        NSApplication.shared.sendEvent(escape)
        #expect(!sut.isVisible)
    }

    @Test func menuStaysOpenForOwnActivationAndClosesOnDeactivation() {
        let sut = FloatingMenuController()
        let window = NSWindow()
        defer { sut.dismiss() }
        sut.show(atScreenPoint: .zero, in: window)
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: nil,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current]
        )
        #expect(sut.isVisible)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        #expect(!sut.isVisible)
    }

    @Test func menuIgnoresIncompleteActivationAndClosesWhenAnotherAppActivates() throws {
        let otherApp = try #require(NSWorkspace.shared.runningApplications.first {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        })
        let sut = FloatingMenuController()
        let window = NSWindow()
        defer { sut.dismiss() }
        sut.show(atScreenPoint: .zero, in: window)
        try #require(sut.isVisible)

        let center = NSWorkspace.shared.notificationCenter
        let name = NSWorkspace.didActivateApplicationNotification
        center.post(name: name, object: nil)
        #expect(sut.isVisible)
        center.post(name: name, object: nil, userInfo: [NSWorkspace.applicationUserInfoKey: otherApp])
        #expect(!sut.isVisible)
    }

    @Test func clickOutsideAppDismissesOnlyTheMenuThatWasOpenWhenItArrived() async throws {
        var onGlobalEvent: ((NSEvent) -> Void)?
        let sut = FloatingMenuController { mask, handler in
            #expect(mask == [.leftMouseDown, .rightMouseDown, .otherMouseDown])
            onGlobalEvent = handler
            return nil
        }
        let window = NSWindow()
        let click = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        defer { sut.dismiss() }
        sut.show(atScreenPoint: .zero, in: window)
        try #require(sut.isVisible)
        let firstHandler = try #require(onGlobalEvent)
        firstHandler(click)

        sut.show(atScreenPoint: .zero, in: window)
        await waitForQueuedGlobalEvent()
        #expect(sut.isVisible)

        let currentHandler = try #require(onGlobalEvent)
        currentHandler(click)
        await waitForQueuedGlobalEvent()
        #expect(!sut.isVisible)
    }

    private func waitForQueuedGlobalEvent() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @Test func menuOpensBelowClickAtTopOfVisibleScreen() throws {
        let screen = try #require(NSScreen.main)
        let visibleFrame = screen.visibleFrame
        let sut = FloatingMenuController()
        let window = NSWindow()
        defer { sut.dismiss() }
        let clickPoint = NSPoint(x: visibleFrame.midX, y: visibleFrame.maxY - 1)
        sut.show(atScreenPoint: clickPoint, in: window)

        let panel = try #require(controls(for: sut).first?.window)
        #expect(panel.frame.maxY < clickPoint.y)
        #expect(visibleFrame.contains(panel.frame))
    }

    @Test func movingToAnotherSpaceDismissesAnOpenMenu() {
        let sut = FloatingMenuController()
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 100, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        defer { sut.dismiss() }
        sut.show(atScreenPoint: NSPoint(x: 150, y: 150), in: window)
        #expect(sut.isVisible)

        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        #expect(!sut.isVisible)
    }

    @Test func middleClickOutsideDismissesAnOpenMenu() throws {
        let sut = FloatingMenuController()
        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 100, height: 100),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        defer { sut.dismiss() }
        sut.show(atScreenPoint: NSPoint(x: 150, y: 150), in: window)
        try #require(sut.isVisible)

        let event = try #require(NSEvent.mouseEvent(
            with: .otherMouseDown, location: NSPoint(x: 25, y: 25), modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        NSApplication.shared.sendEvent(event)
        #expect(!sut.isVisible)
    }

    @Test func buttonsDismissAndSendOnlyTheirOwnAction() throws {
        let sut = FloatingMenuController()
        let delegate = MockDelegate()
        sut.delegate = delegate
        let window = NSWindow()
        defer { sut.dismiss() }
        let actions = ["crop", "flip", "adjust", "remove_background", "ghost_mode", "reset_display", "hide", "close"]
        for action in actions {
            sut.show(atScreenPoint: .zero, in: window)
            let button = try #require(controls(for: sut).compactMap { $0 as? NSButton }.first {
                $0.accessibilityLabel() == L("floating_menu." + action)
            })
            try #require(button.sendAction(button.action, to: button.target))
            #expect(!sut.isVisible)
        }
        #expect(delegate.actions == actions)
    }

    @Test func sliderChangesOpacityWithoutDismissingAndRefreshesOnReopen() throws {
        let sut = FloatingMenuController()
        let delegate = MockDelegate()
        sut.delegate = delegate
        let window = NSWindow()
        defer { sut.dismiss() }
        sut.show(atScreenPoint: .zero, in: window)
        let slider = try #require(controls(for: sut).compactMap { $0 as? NSSlider }.first)
        slider.doubleValue = 0.4
        try #require(slider.sendAction(slider.action, to: slider.target))
        #expect(delegate.opacities == [0.4])
        #expect(sut.isVisible)
        sut.dismiss()
        sut.currentOpacity = 0.8
        sut.show(atScreenPoint: .zero, in: window)
        let reopened = try #require(controls(for: sut).compactMap { $0 as? NSSlider }.first)
        #expect(reopened.doubleValue == 0.8)
        #expect(delegate.opacities == [0.4])
    }

    private func controls(for menu: FloatingMenuController) -> [NSControl] {
        NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(\.subviews)
            .compactMap { $0 as? NSControl }.filter { $0.target === menu }
    }

    /// 複数回dismissを呼んでもクラッシュしないことを検証
    @Test func dismiss_calledMultipleTimes_doesNotCrash() {
        let sut = FloatingMenuController()
        sut.dismiss()
        sut.dismiss()
        sut.dismiss()
        #expect(!sut.isVisible)
    }

    // MARK: - Delegate

    private final class MockDelegate: FloatingMenuDelegate {
        var actions: [String] = []
        var opacities: [CGFloat] = []
        func floatingMenuDidSelectCrop(_ menu: FloatingMenuController) { actions.append("crop") }
        func floatingMenuDidSelectFlip(_ menu: FloatingMenuController) { actions.append("flip") }
        func floatingMenuDidSelectAdjust(_ menu: FloatingMenuController) { actions.append("adjust") }
        func floatingMenuDidSelectRemoveBackground(_ menu: FloatingMenuController) { actions.append("remove_background") }
        func floatingMenuDidSelectClose(_ menu: FloatingMenuController) { actions.append("close") }
        func floatingMenuDidSelectResetDisplay(_ menu: FloatingMenuController) { actions.append("reset_display") }
        func floatingMenuDidSelectGhostMode(_ menu: FloatingMenuController) { actions.append("ghost_mode") }
        func floatingMenuDidSelectHide(_ menu: FloatingMenuController) { actions.append("hide") }
        func floatingMenu(_ menu: FloatingMenuController, didChangeOpacity opacity: CGFloat) { opacities.append(opacity) }
    }

    /// delegateがweakであることを検証（解放後にnilになる）
    @Test func delegate_isWeak() {
        let sut = FloatingMenuController()

        var delegate: MockDelegate? = MockDelegate()
        sut.delegate = delegate
        #expect(sut.delegate != nil)

        delegate = nil
        #expect(sut.delegate == nil)
    }

    /// delegateを設定・解除できることを検証
    @Test func delegate_canBeSetAndCleared() {
        let sut = FloatingMenuController()

        let delegate = MockDelegate()
        sut.delegate = delegate
        #expect(sut.delegate === delegate)
        sut.delegate = nil
        #expect(sut.delegate !== delegate)
        #expect(sut.delegate == nil)
    }
}
