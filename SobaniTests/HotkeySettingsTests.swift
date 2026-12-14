import AppKit
import Foundation
import Testing
@testable import Sobani

@Suite @MainActor final class HotkeySettingsTests {
    private let suiteName: String
    private let settings: HotkeySettings

    init() throws {
        let suiteName = "HotkeySettingsTests-\(UUID().uuidString)"
        self.suiteName = suiteName
        settings = HotkeySettings(defaults: try #require(UserDefaults(suiteName: suiteName)))
    }

    isolated deinit {
        settings.defaults.removePersistentDomain(forName: suiteName)
    }

    @Test func enablingAndDisablingRoundTrips() {
        #expect(settings.isEnabled)
        settings.isEnabled = false
        #expect(!settings.isEnabled)
        settings.isEnabled = true
        #expect(settings.isEnabled)
    }

    @Test func defaultConfigContainsAllActionsInOrder() {
        let bindings = settings.buildConfig().bindings
        #expect(bindings.map(\.action) == AppDelegate.KeyboardAction.allCases)
        #expect(bindings.map(\.keyCode) == [
            AppConstants.optionHKeyCode, AppConstants.optionHKeyCode,
            AppConstants.optionGKeyCode, AppConstants.optionGKeyCode, AppConstants.optionMKeyCode
        ])
        #expect(bindings.map(\.modifiers) == [.option, [.option, .shift], .option, [.option, .shift], .option])
        #expect(bindings.allSatisfy { HotkeySettings.isDefault($0) })
    }

    @Test(arguments: AppDelegate.KeyboardAction.allCases)
    func actionAccessorsAndConfigRoundTrip(action: AppDelegate.KeyboardAction) throws {
        settings.setKeyCode(10, for: action)
        settings.setModifiers([.command, .shift], for: action)
        let binding = try #require(settings.buildConfig().bindings.first { $0.action == action })
        #expect(settings.keyCode(for: action) == 10)
        #expect(settings.modifiers(for: action) == [.command, .shift])
        #expect(binding.keyCode == 10)
        #expect(binding.modifiers == [.command, .shift])
        #expect(!HotkeySettings.isDefault(binding))
    }

    @Test func resetOneAndResetAll() {
        let defaults = settings.buildConfig().bindings
        for binding in defaults {
            settings.setKeyCode(10, for: binding.action)
            settings.setModifiers([.command, .option], for: binding.action)
        }
        let custom = settings.buildConfig().bindings

        settings.resetToDefault(for: .toggleVisibility)
        let reset = settings.buildConfig().bindings
        #expect(reset.first == defaults.first)
        #expect(reset.dropFirst().elementsEqual(custom.dropFirst()))

        settings.resetAllToDefaults()
        #expect(settings.buildConfig().bindings == defaults)
    }

    @Test(arguments: [-1, 70_000, Int.max])
    func keyCodeFromOutOfRangeStoredValueFallsBack(stored: Int) {
        #expect(HotkeySettings.keyCode(fromStored: stored, default: 4) == 4)
    }

    @Test func keyCodeFromStoredValue() {
        #expect(HotkeySettings.keyCode(fromStored: 53, default: 4) == 53)
        #expect(HotkeySettings.keyCode(fromStored: nil, default: 4) == 4)
        #expect(HotkeySettings.keyCode(fromStored: "53", default: 4) == 4)
    }

    @Test func modifiersFromStoredValueAreSanitized() {
        let invalid: [Int] = [-1, 0, Int(NSEvent.ModifierFlags.shift.rawValue), Int(NSEvent.ModifierFlags.capsLock.rawValue)]
        for value in invalid {
            #expect(HotkeySettings.modifiers(fromStored: value, default: .option) == .option)
        }
        let polluted: NSEvent.ModifierFlags = [.option, .shift, .capsLock, .function, .numericPad]
        #expect(HotkeySettings.modifiers(fromStored: Int(polluted.rawValue), default: .command) == [.option, .shift])
    }

    @Test func accessorsToleratePollutedDefaults() {
        settings.defaults.set(-5, forKey: AppConstants.hotkeyToggleVisibilityKeyCodeKey)
        let polluted: NSEvent.ModifierFlags = [.option, .capsLock]
        settings.defaults.set(Int(polluted.rawValue), forKey: AppConstants.hotkeyToggleVisibilityModifiersKey)
        #expect(settings.keyCode(for: .toggleVisibility) == AppConstants.optionHKeyCode)
        #expect(settings.modifiers(for: .toggleVisibility) == .option)
    }

    @Test func setModifiersDropsUnsupportedFlags() {
        settings.setModifiers([.control, .numericPad, .function], for: .toggleGhostMode)
        let stored = settings.defaults.integer(forKey: AppConstants.hotkeyToggleGhostModeModifiersKey)
        #expect(stored == Int(NSEvent.ModifierFlags.control.rawValue))
    }
}
