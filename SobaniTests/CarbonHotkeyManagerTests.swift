import Carbon
import Testing
@testable import Sobani

@Suite struct CarbonHotkeyManagerTests {
    @MainActor
    final class Recorder {
        var installs = 0
        var removals = 0
        var ids: [EventHotKeyID] = []
        var registeredModifiers: [UInt32] = []
        var unregistered: [EventHotKeyRef] = []
        var callback: EventHandlerUPP?
        var context: UnsafeMutableRawPointer?
        var enabled = true
        var actions: [AppDelegate.KeyboardAction] = []

        var backend: CarbonHotkeyManager.Backend {
            CarbonHotkeyManager.Backend(
                install: { callback, spec, context, output in
                    self.installs += 1
                    self.callback = callback
                    self.context = context
                    #expect(spec.eventKind == UInt32(kEventHotKeyPressed))
                    output = EventHandlerRef(bitPattern: 1)
                    return noErr
                },
                remove: { _ in
                    self.removals += 1
                    return noErr
                },
                register: { key, modifiers, id, output in
                    self.ids.append(id)
                    self.registeredModifiers.append(modifiers)
                    output = EventHotKeyRef(bitPattern: Int(key))
                    return noErr
                },
                unregister: { ref in
                    self.unregistered.append(ref)
                    return noErr
                },
                isEnabled: { self.enabled },
                perform: { self.actions.append($0) }
            )
        }
    }

    private let first = AppDelegate.HotkeyBinding(
        action: .toggleVisibility, keyCode: 4, modifiers: .option
    )
    private let second = AppDelegate.HotkeyBinding(
        action: .toggleGhostMode, keyCode: 5, modifiers: .option
    )

    @Test @MainActor func reconfigurationInvalidatesQueuedEventsAndReusesHandler() throws {
        let recorder = Recorder()
        let manager = CarbonHotkeyManager(backend: recorder.backend)
        manager.registerAll(config: .init(bindings: [first]))
        let firstID = try #require(recorder.ids.first)
        #expect(firstID.signature == AppConstants.hotkeySignature)
        #expect(manager.registeredBinding(for: first.action) == first)
        manager.registerAll(config: .init(bindings: [second]))
        let secondID = try #require(recorder.ids.last)
        #expect(recorder.registeredModifiers == [UInt32(optionKey), UInt32(optionKey)])
        #expect(recorder.installs == 1)
        let firstRef = try #require(EventHotKeyRef(bitPattern: 4))
        #expect(recorder.unregistered == [firstRef])
        #expect(manager.registeredBinding(for: first.action) == nil)
        manager.handleHotkeyEvent(id: firstID.id)
        recorder.enabled = false
        manager.handleHotkeyEvent(id: secondID.id)
        #expect(recorder.actions.isEmpty)
        recorder.enabled = true
        manager.handleHotkeyEvent(id: secondID.id)
        #expect(recorder.actions == [.toggleGhostMode])
        manager.unregisterAll()
        manager.unregisterAll()
        #expect(recorder.unregistered.count == 2)
        #expect(recorder.removals == 0)
        manager.handleHotkeyEvent(id: secondID.id)
        #expect(recorder.actions == [.toggleGhostMode])
        manager.teardown()
        manager.teardown()
        #expect(recorder.removals == 1)
        manager.registerAll(config: .init(bindings: [first]))
        #expect(recorder.installs == 2)
        #expect(recorder.ids.last?.id != firstID.id)
    }

    @Test @MainActor func registrationFailureReportsOnlyUnavailableBindings() {
        let recorder = Recorder()
        var backend = recorder.backend
        let register = backend.register
        backend.register = { key, flags, id, output in
            guard key == first.keyCode else { return OSStatus(eventHotKeyExistsErr) }
            return register(key, flags, id, &output)
        }
        let manager = CarbonHotkeyManager(backend: backend)
        manager.registerAll(config: .init(bindings: [first, second]))
        #expect(manager.failedActions == [.toggleGhostMode])
        #expect(manager.registeredBinding(for: .toggleVisibility) == first)
        #expect(manager.registeredBinding(for: .toggleGhostMode) == nil)
        manager.registerAll(config: .init(bindings: []))
        #expect(manager.failedActions.isEmpty)
        #expect(recorder.unregistered.count == 1)
    }

    @Test @MainActor func handlerFailurePreventsRegistrationUntilRetry() {
        let recorder = Recorder()
        var backend = recorder.backend
        let install = backend.install
        backend.install = { callback, spec, context, output in
            if recorder.installs == 0 {
                recorder.installs += 1
                return OSStatus(eventNotHandledErr)
            }
            return install(callback, spec, context, &output)
        }
        let manager = CarbonHotkeyManager(backend: backend)
        manager.registerAll(config: .init(bindings: []))
        #expect(recorder.installs == 0)
        manager.registerAll(config: .init(bindings: [first, second]))
        #expect(manager.failedActions == [first.action, second.action])
        #expect(recorder.ids.isEmpty)
        manager.registerAll(config: .init(bindings: [first]))
        #expect(manager.failedActions.isEmpty)
        #expect(manager.registeredBinding(for: first.action) == first)
    }

    @Test @MainActor func failedTeardownCannotDeliverAnOldEventToAReplacementManager() async throws {
        let recorder = Recorder()
        var backend = recorder.backend
        backend.unregister = { ref in
            recorder.unregistered.append(ref)
            return OSStatus(eventNotHandledErr)
        }
        backend.remove = { _ in
            recorder.removals += 1
            return OSStatus(eventNotHandledErr)
        }
        var manager: CarbonHotkeyManager? = CarbonHotkeyManager(backend: backend)
        manager?.registerAll(config: .init(bindings: [first]))
        let callback = try #require(recorder.callback)
        let context = try #require(recorder.context)
        var id = try #require(recorder.ids.first)
        var event: EventRef?
        try #require(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event) == noErr)
        let press = try #require(event)
        defer { ReleaseEvent(press) }
        let result = SetEventParameter(
            press, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            MemoryLayout<EventHotKeyID>.size, &id
        )
        try #require(result == noErr)
        #expect(callback(nil, press, context) == noErr)
        manager = nil
        // 配信待ちのイベントがあっても、所有者を手放した時点で登録解除が始まる。
        try #require(recorder.removals == 1)
        #expect(recorder.unregistered.count == 1)
        let replacement = CarbonHotkeyManager(backend: recorder.backend)
        defer { replacement.teardown() }
        replacement.registerAll(config: .init(bindings: [second]))
        let currentContext = try #require(recorder.context)
        try #require(recorder.ids.last?.id == id.id)
        #expect(callback(nil, press, context) == noErr)
        #expect(callback(nil, press, currentContext) == noErr)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(recorder.actions == [.toggleGhostMode])
    }

    @Test @MainActor func callbackValidatesEventAndDeliversMatchingAction() async throws {
        let recorder = Recorder()
        let manager = CarbonHotkeyManager(backend: recorder.backend)
        defer { manager.teardown() }
        manager.registerAll(config: .init(bindings: [first]))
        let callback = try #require(recorder.callback)
        let context = try #require(recorder.context)
        let unhandled = OSStatus(eventNotHandledErr)
        #expect(callback(nil, nil, context) == unhandled)
        var event: EventRef?
        let status = CreateEvent(
            nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event
        )
        try #require(status == noErr)
        let press = try #require(event)
        defer { ReleaseEvent(press) }
        #expect(callback(nil, press, context) == OSStatus(eventParameterNotFoundErr))
        var hotkey = try #require(recorder.ids.first)
        for signature in [UInt32(0), AppConstants.hotkeySignature] {
            hotkey.signature = signature
            let result = SetEventParameter(
                press, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                MemoryLayout<EventHotKeyID>.size, &hotkey
            )
            try #require(result == noErr)
            #expect(callback(nil, press, nil) == unhandled)
            let expected = signature == 0 ? unhandled : noErr
            #expect(callback(nil, press, context) == expected)
        }
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
        #expect(recorder.actions == [.toggleVisibility])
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
