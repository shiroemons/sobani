import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import Sobani

/// 管理パネルのホットキー録音で受け付けるキー入力を検証する。
@Suite struct HotkeyInputValidatorTests {
    private let keyH = UInt16(kVK_ANSI_H)
    private let leftArrow = UInt16(kVK_LeftArrow)

    @MainActor
    @Test func recordingSurvivesImmediateRefocusAndEndsOnFocusLoss() async throws {
        let suite = "HotkeyInput-\(UUID().uuidString)"
        let settings = HotkeySettings(defaults: try #require(UserDefaults(suiteName: suite)))
        defer { settings.defaults.removePersistentDomain(forName: suite) }
        let registrations = CarbonHotkeyManagerTests.Recorder()
        let manager = CarbonHotkeyManager(backend: registrations.backend)
        let editor = HotkeyEditor(settings: settings, manager: manager)
        editor.sync()
        let button = HotkeyRecorderButton(editor: editor, action: .toggleVisibility, shortcutLabel: "⌥H")
        let host = ManagementPanelTestHost(button, size: CGSize(width: 240, height: 60))
        defer { host.panel.close() }
        try host.click(host.view)
        try await host.waitForLayout { host.panel.firstResponder is KeyCaptureView }
        let capture = try #require(host.panel.firstResponder as? KeyCaptureView)
        try #require(host.panel.makeFirstResponder(nil))
        try #require(host.panel.makeFirstResponder(capture))
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(editor.recordingAction == .toggleVisibility)
        #expect(registrations.ids.isEmpty)
        try #require(host.panel.makeFirstResponder(nil))
        try await host.waitForLayout { editor.recordingAction == nil }
        #expect(registrations.ids.count == AppDelegate.KeyboardAction.allCases.count)
        try host.click(host.view)
        try await host.waitForLayout { host.panel.firstResponder is KeyCaptureView }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: host.panel)
        #expect(editor.recordingAction == nil)
        #expect(manager.registeredBinding(for: .toggleVisibility) == settings.binding(for: .toggleVisibility))
    }

    @MainActor
    @Test("キーの確定・キャンセル後に届いた入力で設定を上書きしない", arguments: [true, false])
    func recordingEndsOnce(cancel: Bool) throws {
        let suite = "HotkeyInput-\(UUID().uuidString)"
        let settings = HotkeySettings(defaults: try #require(UserDefaults(suiteName: suite)))
        defer { settings.defaults.removePersistentDomain(forName: suite) }
        let registrations = CarbonHotkeyManagerTests.Recorder()
        let manager = CarbonHotkeyManager(backend: registrations.backend)
        let editor = HotkeyEditor(settings: settings, manager: manager)
        editor.sync()
        editor.beginRecording(.toggleVisibility)
        let button = HotkeyRecorderButton(editor: editor, action: .toggleVisibility, shortcutLabel: "")
        let host = NSHostingController(rootView: button)
        let window = NSWindow(contentViewController: host)
        defer { window.contentViewController = nil }
        host.view.layoutSubtreeIfNeeded()
        let recorder = try #require(window.firstResponder as? KeyCaptureView)
        func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code
            ))
        }
        recorder.keyDown(with: try key(keyH, .shift))
        #expect(editor.recordingAction == .toggleVisibility)
        #expect(registrations.ids.isEmpty)
        let event = try key(cancel ? UInt16(kVK_Escape) : keyH, [.command, .capsLock])
        #expect(recorder.performKeyEquivalent(with: event))
        #expect(editor.recordingAction == nil)
        recorder.keyDown(with: try key(leftArrow, .option))
        recorder.cancelOperation(nil)
        let binding = settings.binding(for: .toggleVisibility)
        #expect(binding.keyCode == keyH)
        #expect(binding.modifiers == (cancel ? .option : .command))
        #expect(manager.registeredBinding(for: .toggleVisibility) == binding)
        #expect(registrations.ids.count == AppDelegate.KeyboardAction.allCases.count)
    }

    /// Caps Lock・fn・テンキーなど Carbon が扱わない修飾キーだけでは受け付けないことを検証
    @Test(arguments: [
        NSEvent.ModifierFlags(),
        .capsLock,
        .function,
        .numericPad,
        .help,
        [.capsLock, .function, .numericPad],
    ])
    func unsupportedModifiersOnlyAreIgnored(flags: NSEvent.ModifierFlags) {
        #expect(HotkeyInputValidator.evaluate(keyCode: UInt16(kVK_ANSI_H), modifierFlags: flags) == .ignore)
    }

    /// Shift だけでは受け付けないことを検証（矢印キーには fn・テンキーのフラグが付く）
    @Test func shiftOnlyIsIgnored() {
        #expect(HotkeyInputValidator.evaluate(keyCode: keyH, modifierFlags: .shift) == .ignore)
        let arrowFlags: NSEvent.ModifierFlags = [.shift, .function, .numericPad]
        #expect(HotkeyInputValidator.evaluate(keyCode: leftArrow, modifierFlags: arrowFlags) == .ignore)
    }

    /// 対応する修飾キーを含む場合は、余分なフラグを除いた修飾キーで受け付けることを検証
    @Test func supportedModifiersAreAcceptedAndNormalized() {
        let result = HotkeyInputValidator.evaluate(
            keyCode: keyH, modifierFlags: [.option, .shift, .capsLock, .function]
        )
        #expect(result == .accept(keyCode: keyH, modifiers: [.option, .shift]))
        let arrowResult = HotkeyInputValidator.evaluate(
            keyCode: leftArrow, modifierFlags: [.control, .function, .numericPad]
        )
        #expect(arrowResult == .accept(keyCode: leftArrow, modifiers: .control))
    }

    /// Esc は修飾キーの有無にかかわらず録音の取り消しになることを検証
    @Test func escapeCancels() {
        let escape = UInt16(kVK_Escape)
        #expect(HotkeyInputValidator.evaluate(keyCode: escape, modifierFlags: []) == .cancel)
        #expect(HotkeyInputValidator.evaluate(keyCode: escape, modifierFlags: .option) == .cancel)
    }

    /// 受け付けた修飾キーは HotkeySettings が扱う修飾キーと一致することを検証（判定と保存で同じ集合を使う）
    @Test func acceptedModifiersAreWithinHotkeySettingsSupportedModifiers() {
        let allFlags = NSEvent.ModifierFlags.deviceIndependentFlagsMask
        let result = HotkeyInputValidator.evaluate(keyCode: keyH, modifierFlags: allFlags)
        #expect(result == .accept(keyCode: keyH, modifiers: HotkeySettings.supportedModifiers))
    }

    /// HotkeySettings から読んだ修飾キーで重複を判定することを検証
    /// （保存値に Carbon が扱わない修飾キーが混ざっていても読み出し時に除かれ、同じホットキーとして扱われる）
    @Test func duplicatesCompareModifiersReadFromSettings() {
        let pollutedOption = NSEvent.ModifierFlags([.option, .capsLock]).rawValue
        let normalized = HotkeySettings.modifiers(fromStored: Int(pollutedOption), default: [])
        let visibility = AppDelegate.HotkeyBinding(action: .toggleVisibility, keyCode: keyH, modifiers: .option)
        let duplicated = [
            visibility,
            AppDelegate.HotkeyBinding(action: .toggleGhostMode, keyCode: keyH, modifiers: normalized),
        ]
        let distinct = [
            visibility,
            AppDelegate.HotkeyBinding(action: .toggleScreenVisibility, keyCode: keyH, modifiers: [.option, .shift]),
            AppDelegate.HotkeyBinding(action: .toggleGhostMode, keyCode: UInt16(kVK_ANSI_G), modifiers: .option),
        ]
        #expect(HotkeyInputValidator.containsDuplicates(duplicated))
        #expect(!HotkeyInputValidator.containsDuplicates(distinct))
    }
}
