import Carbon
import Testing
@testable import Sobani

@Suite struct CarbonHotkeyManagerTests {
    @Test @MainActor func registrationAfterTeardownUsesFreshEventIDs() {
        let manager = CarbonHotkeyManager()
        let binding = AppDelegate.HotkeyBinding(
            action: .toggleVisibility, keyCode: UInt16(kVK_F20), modifiers: [.command, .control, .option, .shift]
        )
        let config = AppDelegate.HotkeyConfig(bindings: [binding])
        let firstID = manager.nextID
        manager.registerAll(config: config) { _, _ in (noErr, {}) }
        #expect(manager.registeredBinding(for: binding.action) == binding)
        #expect(manager.registeredAction(forEventID: firstID, isEnabled: true) == .toggleVisibility)
        #expect(manager.registeredAction(forEventID: firstID, isEnabled: false) == nil)
        manager.teardown()
        let secondID = manager.nextID
        manager.registerAll(config: config) { _, _ in (noErr, {}) }
        #expect(secondID != firstID)
        #expect(manager.registeredAction(forEventID: firstID, isEnabled: true) == nil)
        #expect(manager.registeredAction(forEventID: secondID, isEnabled: true) == .toggleVisibility)
        manager.unregisterAll()
        #expect(manager.registeredAction(forEventID: secondID, isEnabled: true) == nil)
    }

    @Test @MainActor func registrationFailureReportsOnlyUnavailableBindings() {
        let manager = CarbonHotkeyManager()
        let first = AppDelegate.HotkeyBinding(action: .toggleVisibility, keyCode: 4, modifiers: .option)
        let second = AppDelegate.HotkeyBinding(action: .toggleGhostMode, keyCode: 4, modifiers: .option)
        var unregisterCount = 0
        manager.registerAll(config: AppDelegate.HotkeyConfig(bindings: [first, second])) { binding, _ in
            guard binding == first else { return (OSStatus(eventHotKeyExistsErr), nil) }
            return (noErr, { unregisterCount += 1 })
        }
        #expect(manager.failedActions == [.toggleGhostMode])
        #expect(manager.registeredBinding(for: .toggleVisibility) == first)
        #expect(manager.registeredBinding(for: .toggleGhostMode) == nil)
        manager.unregisterAll()
        #expect(unregisterCount == 1)
    }

    // MARK: - 単一修飾キーテスト

    @Test func testCarbonModifiersCommand() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: .command)
        #expect(result == UInt32(cmdKey))
    }

    @Test func testCarbonModifiersOption() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: .option)
        #expect(result == UInt32(optionKey))
    }

    @Test func testCarbonModifiersControl() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: .control)
        #expect(result == UInt32(controlKey))
    }

    @Test func testCarbonModifiersShift() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: .shift)
        #expect(result == UInt32(shiftKey))
    }

    // MARK: - 組み合わせ修飾キーテスト

    @Test func testCarbonModifiersCombined() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: [.option, .shift])
        #expect(result == UInt32(optionKey) | UInt32(shiftKey))
    }

    @Test func testCarbonModifiersAllCombined() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: [.command, .option, .control, .shift])
        let expected = UInt32(cmdKey) | UInt32(optionKey) | UInt32(controlKey) | UInt32(shiftKey)
        #expect(result == expected)
    }

    // MARK: - 空フラグテスト

    @Test func testCarbonModifiersEmpty() throws {
        let result = CarbonHotkeyManager.carbonModifiers(from: [])
        #expect(result == 0)
    }
}
