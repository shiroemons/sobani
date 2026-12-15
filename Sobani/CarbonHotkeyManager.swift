import Carbon
import Cocoa
import Observation
import os.log

// MARK: - CarbonHotkeyManager

@MainActor @Observable
final class CarbonHotkeyManager {
    @MainActor
    struct Backend {
        var install: (EventHandlerUPP, EventTypeSpec, UnsafeMutableRawPointer,
                      inout EventHandlerRef?) -> OSStatus = { callback, spec, context, output in
            var eventType = spec
            return InstallEventHandler(
                GetApplicationEventTarget(), callback, 1, &eventType, context, &output
            )
        }
        var remove: (EventHandlerRef) -> OSStatus = RemoveEventHandler
        var register: (UInt32, UInt32, EventHotKeyID, inout EventHotKeyRef?) -> OSStatus = {
            RegisterEventHotKey($0, $1, $2, GetApplicationEventTarget(), 0, &$3)
        }
        var unregister: (EventHotKeyRef) -> OSStatus = UnregisterEventHotKey
        var isEnabled = { HotkeySettings.shared.isEnabled }
        var perform: (AppDelegate.KeyboardAction) -> Void = { action in
            (NSApp.delegate as? AppDelegate)?.performKeyboardAction(action)
        }
    }

    static let shared = CarbonHotkeyManager()
    static let registrationDidChange = Notification.Name("\(AppConstants.loggerSubsystem).hotkeyRegistrationDidChange")
    private let logger = Logger(category: "CarbonHotkeyManager")

    private let backend: Backend
    private var registeredHotkeys: [UInt32: (binding: AppDelegate.HotkeyBinding, ref: EventHotKeyRef)] = [:]
    private var eventHandlerRef: EventHandlerRef?
    // 解除失敗やキューに残った通知から、解放済みのマネージャーを参照させない。
    private static var lastHandlerID: UInt = 0
    private static var handlers: [UInt: (UInt32) -> Void] = [:]
    @ObservationIgnored private var handlerID: UInt = 0
    @ObservationIgnored private var nextID: UInt32 = 0
    private(set) var failedActions: [AppDelegate.KeyboardAction] = []

    init(backend: Backend = Backend()) {
        self.backend = backend
    }

    isolated deinit {
        teardown()
    }

    // MARK: - Setup

    private func installCarbonEventHandler() {
        let eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        Self.lastHandlerID += 1
        handlerID = Self.lastHandlerID
        guard let context = UnsafeMutableRawPointer(bitPattern: handlerID) else { return }
        let status = backend.install(
            carbonHotkeyCallback, eventType, context, &eventHandlerRef
        )

        if status != noErr || eventHandlerRef == nil {
            eventHandlerRef = nil
            logger.error("Failed to install Carbon event handler: \(status)")
            return
        }
        Self.handlers[handlerID] = { [weak self] id in
            self?.handleHotkeyEvent(id: id)
        }
    }

    // MARK: - Registration

    func registerAll(config: AppDelegate.HotkeyConfig) {
        removeRegistrations()
        defer { NotificationCenter.default.post(name: Self.registrationDidChange, object: self) }
        guard !config.bindings.isEmpty else { return }
        if eventHandlerRef == nil { installCarbonEventHandler() }
        guard eventHandlerRef != nil else {
            failedActions = config.bindings.map(\.action)
            return
        }

        for binding in config.bindings {
            // 再登録前にキューへ入ったイベントが新しいキー設定を発火させないようにする。
            let hotkeyID = EventHotKeyID(
                signature: AppConstants.hotkeySignature,
                id: nextID
            )
            nextID &+= 1
            var hotkeyRef: EventHotKeyRef?
            let status = backend.register(
                UInt32(binding.keyCode), Self.carbonModifiers(from: binding.modifiers), hotkeyID,
                &hotkeyRef
            )

            if status == noErr, let hotkeyRef {
                registeredHotkeys[hotkeyID.id] = (binding: binding, ref: hotkeyRef)
                logger.debug("Registered hotkey: \(String(describing: binding.action)) (keyCode: \(binding.keyCode))")
            } else {
                failedActions.append(binding.action)
                logger.error("Failed to register hotkey \(String(describing: binding.action)): \(status)")
            }
        }
    }

    func unregisterAll() {
        removeRegistrations()
        NotificationCenter.default.post(name: Self.registrationDidChange, object: self)
    }

    private func removeRegistrations() {
        failedActions.removeAll()
        for entry in registeredHotkeys.values {
            let status = backend.unregister(entry.ref)
            if status != noErr { logger.error("Failed to unregister hotkey: \(status)") }
        }
        registeredHotkeys.removeAll()
    }

    /// アプリ終了時にメインスレッドで安全にイベントハンドラも解放する
    func teardown() {
        removeRegistrations()
        if let handlerRef = eventHandlerRef {
            Self.handlers[handlerID] = nil
            let status = backend.remove(handlerRef)
            if status != noErr { logger.error("Failed to remove Carbon event handler: \(status)") }
            eventHandlerRef = nil
        }
    }

    // MARK: - Event Handling

    fileprivate static func deliver(_ hotkeyID: UInt32, to handlerID: UInt) {
        handlers[handlerID]?(hotkeyID)
    }

    func registeredBinding(for action: AppDelegate.KeyboardAction) -> AppDelegate.HotkeyBinding? {
        registeredHotkeys.values.first { $0.binding.action == action }?.binding
    }

    func handleHotkeyEvent(id: UInt32) {
        guard backend.isEnabled(), let action = registeredHotkeys[id]?.binding.action else { return }
        backend.perform(action)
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
    let handlerID = UInt(bitPattern: userData)
    let capturedID = hotkeyID.id

    DispatchQueue.main.async {
        CarbonHotkeyManager.deliver(capturedID, to: handlerID)
    }

    return noErr
}
