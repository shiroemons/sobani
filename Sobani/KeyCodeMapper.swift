import AppKit
import Carbon.HIToolbox

/// キーコードと修飾キーの表示名変換ユーティリティ
@MainActor
enum KeyCodeMapper {
    static let inputSourceDidChange = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)

    // MARK: - Key Display Names

    /// 入力ソースが文字を返さない場合の表示名。
    private static let printableKeyNames: [Int: String] = [
        kVK_ANSI_A: "A", kVK_ANSI_B: "B", kVK_ANSI_C: "C", kVK_ANSI_D: "D",
        kVK_ANSI_E: "E", kVK_ANSI_F: "F", kVK_ANSI_G: "G", kVK_ANSI_H: "H",
        kVK_ANSI_I: "I", kVK_ANSI_J: "J", kVK_ANSI_K: "K", kVK_ANSI_L: "L",
        kVK_ANSI_M: "M", kVK_ANSI_N: "N", kVK_ANSI_O: "O", kVK_ANSI_P: "P",
        kVK_ANSI_Q: "Q", kVK_ANSI_R: "R", kVK_ANSI_S: "S", kVK_ANSI_T: "T",
        kVK_ANSI_U: "U", kVK_ANSI_V: "V", kVK_ANSI_W: "W", kVK_ANSI_X: "X",
        kVK_ANSI_Y: "Y", kVK_ANSI_Z: "Z",
        kVK_ANSI_0: "0", kVK_ANSI_1: "1", kVK_ANSI_2: "2", kVK_ANSI_3: "3",
        kVK_ANSI_4: "4", kVK_ANSI_5: "5", kVK_ANSI_6: "6", kVK_ANSI_7: "7",
        kVK_ANSI_8: "8", kVK_ANSI_9: "9",
        kVK_ANSI_Minus: "-", kVK_ANSI_Equal: "=",
        kVK_ANSI_LeftBracket: "[", kVK_ANSI_RightBracket: "]", kVK_ANSI_Backslash: "\\",
        kVK_ANSI_Semicolon: ";", kVK_ANSI_Quote: "'",
        kVK_ANSI_Comma: ",", kVK_ANSI_Period: ".", kVK_ANSI_Slash: "/", kVK_ANSI_Grave: "`",
        kVK_JIS_Yen: "¥", kVK_JIS_Underscore: "_"
    ]

    private static let specialKeyNames: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4",
        kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16",
        kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        kVK_JIS_KeypadComma: "Num ,",
        kVK_JIS_Eisu: "英数", kVK_JIS_Kana: "かな",
        kVK_ANSI_Keypad0: "Num 0", kVK_ANSI_Keypad1: "Num 1", kVK_ANSI_Keypad2: "Num 2",
        kVK_ANSI_Keypad3: "Num 3", kVK_ANSI_Keypad4: "Num 4", kVK_ANSI_Keypad5: "Num 5",
        kVK_ANSI_Keypad6: "Num 6", kVK_ANSI_Keypad7: "Num 7", kVK_ANSI_Keypad8: "Num 8",
        kVK_ANSI_Keypad9: "Num 9", kVK_ANSI_KeypadDecimal: "Num .", kVK_ANSI_KeypadClear: "Clear",
        kVK_ANSI_KeypadMultiply: "Num ×", kVK_ANSI_KeypadDivide: "Num ÷", kVK_ANSI_KeypadPlus: "Num +",
        kVK_ANSI_KeypadMinus: "Num -", kVK_ANSI_KeypadEquals: "Num =", kVK_ANSI_KeypadEnter: "Num ↩",
        kVK_Space: "Space", kVK_Tab: "Tab", kVK_Return: "Return",
        kVK_Delete: "Delete", kVK_ForwardDelete: "⌦", kVK_Escape: "ESC",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down"
    ]

    enum KeyLabel {
        case printable(String)
        case named(String)

        var displayName: String {
            switch self {
            case .printable(let character): character.uppercased()
            case .named(let name): name
            }
        }

        var menuKeyEquivalent: String? {
            guard case .printable(let character) = self else { return nil }
            let key = character.lowercased()
            return key.count == 1 ? key : nil
        }
    }

    static func label(
        for keyCode: UInt16, layoutCharacter: @MainActor (UInt16) -> String? = currentLayoutCharacter
    ) -> KeyLabel {
        if let name = specialKeyNames[Int(keyCode)] { return .named(name) }
        if let character = layoutCharacter(keyCode), !character.isEmpty,
           character.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            return .printable(character)
        }
        if let fallback = printableKeyNames[Int(keyCode)] { return .printable(fallback) }
        return .named(String(format: "Key(%d)", keyCode))
    }

    static func displayName(
        for keyCode: UInt16, layoutCharacter: @MainActor (UInt16) -> String? = currentLayoutCharacter
    ) -> String {
        label(for: keyCode, layoutCharacter: layoutCharacter).displayName
    }

    private static func currentLayoutCharacter(_ keyCode: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeyState: UInt32 = 0
        var length = 0
        var characters = [UniChar](repeating: 0, count: 8)
        let status = UCKeyTranslate(
            layout, keyCode, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
            UInt32(kUCKeyTranslateNoDeadKeysMask), &deadKeyState,
            characters.count, &length, &characters
        )
        return status == noErr && length > 0 ? String(decoding: characters.prefix(length), as: UTF16.self) : nil
    }

    // MARK: - Modifier Display

    /// 修飾キーのシンボル文字列を返す
    static func modifierDisplayName(_ modifiers: NSEvent.ModifierFlags) -> String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result
    }

    // MARK: - Combined Display

    /// ショートカットの完全な表示文字列を返す（例: "⌥H"）
    static func shortcutDisplayString(
        keyCode: UInt16, modifiers: NSEvent.ModifierFlags,
        layoutCharacter: @MainActor (UInt16) -> String? = currentLayoutCharacter
    ) -> String {
        shortcutDisplayString(keyName: displayName(for: keyCode, layoutCharacter: layoutCharacter), modifiers: modifiers)
    }

    static func shortcutDisplayString(keyName: String, modifiers: NSEvent.ModifierFlags) -> String {
        modifierDisplayName(modifiers) + keyName
    }
}
