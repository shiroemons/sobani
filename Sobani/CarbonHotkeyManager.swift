import Carbon
import Cocoa
import Observation
import os.log

// MARK: - CarbonHotkeyManager

@MainActor @Observable
final class CarbonHotkeyManager {
    typealias Registration = (status: OSStatus, unregister: (@MainActor () -> Void)?)

    static let shared = CarbonHotkeyManager()
    static let registrationDidChange = Notification.Name("\(AppConstants.loggerSubsystem).hotkeyRegistrationDidChange")
    private let logger = Logger(category: "CarbonHotkeyManager")

    private var registeredHotkeys: [UInt32: (binding: AppDelegate.HotkeyBinding, unregister: @MainActor () -> Void)] = [:]
    private var eventHandlerRef: EventHandlerRef?
    @ObservationIgnored private(set) var nextID: UInt32 = 0
    private(set) var failedActions: [AppDelegate.KeyboardAction] = []

    isolated deinit {
        teardown()
    }

    // MARK: - Setup

    private func installCarbonEventHandler() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            carbonHotkeyCallback,
            1,
            &eventType,
            selfPtr,
            &eventHandlerRef
        )

        if status != noErr {
            logger.error("Failed to install Carbon event handler: \(status)")
        }
    }

    // MARK: - Registration

    func registerAll(
        config: AppDelegate.HotkeyConfig,
        register: (@MainActor (AppDelegate.HotkeyBinding, EventHotKeyID) -> Registration)? = nil
    ) {
        removeRegistrations()
        defer { NotificationCenter.default.post(name: Self.registrationDidChange, object: self) }
        if register == nil {
            if eventHandlerRef == nil { installCarbonEventHandler() }
            guard eventHandlerRef != nil else {
                failedActions = config.bindings.map(\.action)
                return
            }
        }

        let registerHotkey = register ?? Self.registerCarbonHotkey
        for binding in config.bindings {
            // 再登録前にキューへ入ったイベントが新しいキー設定を発火させないようにする。
            let hotkeyID = EventHotKeyID(
                signature: AppConstants.hotkeySignature,
                id: nextID
            )
            nextID &+= 1
            let (status, unregister) = registerHotkey(binding, hotkeyID)

            if status == noErr, let unregister {
                registeredHotkeys[hotkeyID.id] = (binding: binding, unregister: unregister)
                logger.debug("Registered hotkey: \(String(describing: binding.action)) (keyCode: \(binding.keyCode))")
            } else {
                failedActions.append(binding.action)
                logger.error("Failed to register hotkey \(String(describing: binding.action)): \(status)")
            }
        }
    }

    private static func registerCarbonHotkey(
        _ binding: AppDelegate.HotkeyBinding, id: EventHotKeyID
    ) -> Registration {
        var hotkeyRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            UInt32(binding.keyCode), carbonModifiers(from: binding.modifiers), id,
            GetApplicationEventTarget(), 0, &hotkeyRef
        )
        guard status == noErr, let hotkeyRef else { return (status, nil) }
        return (status, { _ = UnregisterEventHotKey(hotkeyRef) })
    }

    func unregisterAll() {
        removeRegistrations()
        NotificationCenter.default.post(name: Self.registrationDidChange, object: self)
    }

    private func removeRegistrations() {
        failedActions.removeAll()
        for entry in registeredHotkeys.values {
            entry.unregister()
        }
        registeredHotkeys.removeAll()
    }

    /// アプリ終了時にメインスレッドで安全にイベントハンドラも解放する
    func teardown() {
        removeRegistrations()
        if let handlerRef = eventHandlerRef {
            RemoveEventHandler(handlerRef)
            eventHandlerRef = nil
        }
    }

    // MARK: - Event Handling

    func registeredBinding(for action: AppDelegate.KeyboardAction) -> AppDelegate.HotkeyBinding? {
        registeredHotkeys.values.first { $0.binding.action == action }?.binding
    }

    func registeredAction(forEventID id: UInt32, isEnabled: Bool) -> AppDelegate.KeyboardAction? {
        guard isEnabled else { return nil }
        return registeredHotkeys[id]?.binding.action
    }

    func handleHotkeyEvent(id: UInt32) {
        guard let action = registeredAction(forEventID: id, isEnabled: HotkeySettings.shared.isEnabled) else { return }
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        appDelegate.performKeyboardAction(action)
    }

    // MARK: - Modifier Conversion

    nonisolated static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbonMods: UInt32 = 0
        if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
        if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
        if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
        if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
        return carbonMods
    }
}

// MARK: - Carbon Event Callback

private func carbonHotkeyCallback(
    nextHandler: EventHandlerCallRef?,
    event: EventRef?,
    userData: UnsafeMutableRawPointer?
) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }

    var hotkeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotkeyID
    )
    guard status == noErr else { return status }
    guard hotkeyID.signature == AppConstants.hotkeySignature else { return OSStatus(eventNotHandledErr) }

    guard let userData else { return OSStatus(eventNotHandledErr) }
    let manager = Unmanaged<CarbonHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
    let capturedID = hotkeyID.id

    DispatchQueue.main.async {
        manager.handleHotkeyEvent(id: capturedID)
    }

    return noErr
}
