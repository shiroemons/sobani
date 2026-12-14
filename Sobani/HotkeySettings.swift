import Cocoa

struct HotkeySettings {
    @MainActor static let shared = Self(defaults: .standard)

    let defaults: UserDefaults

    // MARK: - Table-driven Config

    private struct ActionConfig {
        let keyCodeKey: String
        let modifiersKey: String
        let defaultKeyCode: UInt16
        let defaultModifiers: NSEvent.ModifierFlags
    }

    private static func actionConfig(for action: AppDelegate.KeyboardAction) -> ActionConfig {
        switch action {
        case .toggleVisibility:
            return ActionConfig(
                keyCodeKey: AppConstants.hotkeyToggleVisibilityKeyCodeKey,
                modifiersKey: AppConstants.hotkeyToggleVisibilityModifiersKey,
                defaultKeyCode: AppConstants.optionHKeyCode,
                defaultModifiers: .option
            )
        case .toggleGhostMode:
            return ActionConfig(
                keyCodeKey: AppConstants.hotkeyToggleGhostModeKeyCodeKey,
                modifiersKey: AppConstants.hotkeyToggleGhostModeModifiersKey,
                defaultKeyCode: AppConstants.optionGKeyCode,
                defaultModifiers: .option
            )
        case .toggleManagement:
            return ActionConfig(
                keyCodeKey: AppConstants.hotkeyToggleManagementKeyCodeKey,
                modifiersKey: AppConstants.hotkeyToggleManagementModifiersKey,
                defaultKeyCode: AppConstants.optionMKeyCode,
                defaultModifiers: .option
            )
        case .toggleScreenVisibility:
            return ActionConfig(
                keyCodeKey: AppConstants.hotkeyToggleScreenVisKeyCodeKey,
                modifiersKey: AppConstants.hotkeyToggleScreenVisModifiersKey,
                defaultKeyCode: AppConstants.optionHKeyCode,
                defaultModifiers: [.option, .shift]
            )
        case .toggleScreenGhostMode:
            return ActionConfig(
                keyCodeKey: AppConstants.hotkeyToggleScreenGhostKeyCodeKey,
                modifiersKey: AppConstants.hotkeyToggleScreenGhostModifiersKey,
                defaultKeyCode: AppConstants.optionGKeyCode,
                defaultModifiers: [.option, .shift]
            )
        }
    }

    // MARK: - Low-level Storage Helpers

    /// ホットキーとして扱う修飾キー。Carbon の `RegisterEventHotKey` が扱えるのはこの 4 つだけで、
    /// CapsLock・fn・テンキー等のビットが混ざると重複判定や `isDefault` が狂う。
    static let supportedModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    /// 保存値をキーコードとして解釈する。範囲外・負数（手動編集や破損した設定）は `fallback`。
    static func keyCode(fromStored stored: Any?, default fallback: UInt16) -> UInt16 {
        guard let raw = stored as? Int, let keyCode = UInt16(exactly: raw) else {
            return fallback
        }
        return keyCode
    }

    /// 保存値を修飾キーとして解釈する。負数・未対応ビットのみ・修飾キーなし・Shift 単独は `fallback`。
    static func modifiers(
        fromStored stored: Any?,
        default fallback: NSEvent.ModifierFlags
    ) -> NSEvent.ModifierFlags {
        guard let raw = stored as? Int, let rawValue = UInt(exactly: raw) else {
            return fallback
        }
        return normalizedModifiers(NSEvent.ModifierFlags(rawValue: rawValue)) ?? fallback
    }

    static func normalizedModifiers(_ modifiers: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags? {
        let filtered = modifiers.intersection(supportedModifiers)
        return filtered.subtracting(.shift).isEmpty ? nil : filtered
    }

    private func storedKeyCode(forKey key: String, default fallback: UInt16) -> UInt16 {
        Self.keyCode(fromStored: defaults.object(forKey: key), default: fallback)
    }

    private func saveKeyCode(_ value: UInt16, forKey key: String) {
        defaults.set(Int(value), forKey: key)
    }

    private func storedModifiers(
        forKey key: String,
        default fallback: NSEvent.ModifierFlags
    ) -> NSEvent.ModifierFlags {
        Self.modifiers(fromStored: defaults.object(forKey: key), default: fallback)
    }

    private func saveModifiers(_ value: NSEvent.ModifierFlags, forKey key: String) {
        defaults.set(Int(value.intersection(Self.supportedModifiers).rawValue), forKey: key)
    }

    // MARK: - Global Enable/Disable

    var isEnabled: Bool {
        get {
            defaults.object(forKey: AppConstants.hotkeyEnabledKey) as? Bool ?? true
        }
        nonmutating set {
            defaults.set(newValue, forKey: AppConstants.hotkeyEnabledKey)
        }
    }

    // MARK: - Action-based Accessors

    func keyCode(for action: AppDelegate.KeyboardAction) -> UInt16 {
        let cfg = Self.actionConfig(for: action)
        return storedKeyCode(forKey: cfg.keyCodeKey, default: cfg.defaultKeyCode)
    }

    func modifiers(for action: AppDelegate.KeyboardAction) -> NSEvent.ModifierFlags {
        let cfg = Self.actionConfig(for: action)
        return storedModifiers(forKey: cfg.modifiersKey, default: cfg.defaultModifiers)
    }

    func setKeyCode(_ keyCode: UInt16, for action: AppDelegate.KeyboardAction) {
        saveKeyCode(keyCode, forKey: Self.actionConfig(for: action).keyCodeKey)
    }

    func setModifiers(
        _ modifiers: NSEvent.ModifierFlags,
        for action: AppDelegate.KeyboardAction
    ) {
        saveModifiers(modifiers, forKey: Self.actionConfig(for: action).modifiersKey)
    }

    func buildConfig() -> AppDelegate.HotkeyConfig {
        AppDelegate.HotkeyConfig(
            bindings: AppDelegate.KeyboardAction.allCases.map { action in
                AppDelegate.HotkeyBinding(
                    action: action,
                    keyCode: keyCode(for: action),
                    modifiers: modifiers(for: action)
                )
            }
        )
    }

    // MARK: - Defaults

    /// 指定アクションのデフォルトキーコードを返す
    static func defaultKeyCode(for action: AppDelegate.KeyboardAction) -> UInt16 {
        actionConfig(for: action).defaultKeyCode
    }

    /// 指定アクションのデフォルト修飾キーを返す
    static func defaultModifiers(for action: AppDelegate.KeyboardAction) -> NSEvent.ModifierFlags {
        actionConfig(for: action).defaultModifiers
    }

    /// 指定アクションのホットキーがデフォルト値かどうかを返す
    static func isDefault(_ binding: AppDelegate.HotkeyBinding) -> Bool {
        binding.keyCode == defaultKeyCode(for: binding.action)
            && binding.modifiers == defaultModifiers(for: binding.action)
    }

    // MARK: - Reset

    /// 指定アクションのホットキーをデフォルトに戻す
    func resetToDefault(for action: AppDelegate.KeyboardAction) {
        let cfg = Self.actionConfig(for: action)
        saveKeyCode(cfg.defaultKeyCode, forKey: cfg.keyCodeKey)
        saveModifiers(cfg.defaultModifiers, forKey: cfg.modifiersKey)
    }

    /// すべてのホットキーをデフォルトに戻す
    func resetAllToDefaults() {
        for action in AppDelegate.KeyboardAction.allCases {
            resetToDefault(for: action)
        }
    }
}
