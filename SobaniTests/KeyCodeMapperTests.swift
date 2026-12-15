import AppKit
import Carbon.HIToolbox
import Testing
@testable import Sobani

/// KeyCodeMapperのキーコード・修飾キー変換ロジックを検証するテスト
@Suite @MainActor struct KeyCodeMapperTests {

    @Test func shortcutUsesMenuKeyForCharactersAndTitleForFunctionKeys() {
        let character = NSMenuItem(title: "画像", action: nil, keyEquivalent: "")
        let binding = AppDelegate.HotkeyBinding(action: .toggleVisibility, keyCode: UInt16(kVK_ANSI_H), modifiers: [.control, .option])
        character.applyShortcut(binding)
        #expect(character.title == "画像")
        #expect(character.keyEquivalent == KeyCodeMapper.label(for: binding.keyCode).menuKeyEquivalent)
        #expect(KeyCodeMapper.displayName(for: binding.keyCode) == KeyCodeMapper.label(for: binding.keyCode).displayName)
        #expect(character.keyEquivalentModifierMask == binding.modifiers)
        let function = NSMenuItem(title: "管理", action: nil, keyEquivalent: "")
        function.applyShortcut(.init(action: .toggleManagement, keyCode: UInt16(kVK_F1), modifiers: .option))
        #expect(function.title == "管理  ⌥F1")
        #expect(function.keyEquivalent.isEmpty)
    }

    // MARK: - displayName テスト

    @Test func multiCharacterLabelUsesOneLayoutLookupAndNoMenuKey() {
        var lookups = 0
        let label = KeyCodeMapper.label(for: UInt16(kVK_ANSI_H)) { _ in
            lookups += 1
            return "th"
        }
        #expect(label.menuKeyEquivalent == nil)
        #expect(label.displayName == "TH")
        #expect(lookups == 1)
    }

    /// アルファベットキーコードが正しい表示名に変換されることを検証
    @Test func displayName_letterKeys() {
        #expect(KeyCodeMapper.displayName(for: 0, layoutCharacter: { _ in nil }) == "A")
        #expect(KeyCodeMapper.displayName(for: 4, layoutCharacter: { _ in nil }) == "H")
        #expect(KeyCodeMapper.displayName(for: 5, layoutCharacter: { _ in nil }) == "G")
        #expect(KeyCodeMapper.displayName(for: 46, layoutCharacter: { _ in nil }) == "M")
    }

    /// 数字キーコードが正しい表示名に変換されることを検証
    @Test func displayName_numberKeys() {
        #expect(KeyCodeMapper.displayName(for: 29, layoutCharacter: { _ in nil }) == "0")
        #expect(KeyCodeMapper.displayName(for: 18, layoutCharacter: { _ in nil }) == "1")
    }

    /// ファンクションキーコードが正しい表示名に変換されることを検証
    @Test func displayName_functionKeys() {
        #expect(KeyCodeMapper.displayName(for: UInt16(kVK_F20)) == "F20")
        #expect(KeyCodeMapper.displayName(for: UInt16(kVK_JIS_Yen), layoutCharacter: { _ in nil }) == "¥")
        #expect(KeyCodeMapper.displayName(for: UInt16(kVK_ANSI_Keypad1)) == "Num 1")
        #expect(KeyCodeMapper.displayName(for: 122) == "F1")   // kVK_F1 = 122
        #expect(KeyCodeMapper.displayName(for: 111) == "F12")  // kVK_F12 = 111
    }

    /// 特殊キーコードが正しい表示名に変換されることを検証
    @Test func displayName_specialKeys() {
        #expect(KeyCodeMapper.displayName(for: 49) == "Space")   // kVK_Space = 49
        #expect(KeyCodeMapper.displayName(for: 53) == "ESC")     // kVK_Escape = 53
        #expect(KeyCodeMapper.displayName(for: 36) == "Return")  // kVK_Return = 36
    }

    /// 未知のキーコードがKey(n)形式で返されることを検証
    @Test func displayName_unknownKey() {
        #expect(KeyCodeMapper.displayName(for: 999, layoutCharacter: { _ in nil }) == "Key(999)")
    }

    @Test func usesCurrentLayoutCharacterForDisplayAndMenu() {
        let physicalKey = UInt16(kVK_ANSI_Q)
        let layout: @MainActor @Sendable (UInt16) -> String? = { $0 == physicalKey ? "a" : nil }
        #expect(KeyCodeMapper.displayName(for: physicalKey, layoutCharacter: layout) == "A")
        #expect(KeyCodeMapper.label(for: physicalKey, layoutCharacter: layout).menuKeyEquivalent == "a")
        #expect(KeyCodeMapper.shortcutDisplayString(keyCode: physicalKey, modifiers: .option, layoutCharacter: layout) == "⌥A")
        #expect(KeyCodeMapper.label(for: UInt16(kVK_ANSI_Keypad1), layoutCharacter: { _ in "1" }).menuKeyEquivalent == nil)
    }

    // MARK: - modifierDisplayName テスト

    /// Optionキーが⌥記号に変換されることを検証
    @Test func modifierDisplayName_option() {
        #expect(KeyCodeMapper.modifierDisplayName(.option) == "⌥")
    }

    /// Commandキーが⌘記号に変換されることを検証
    @Test func modifierDisplayName_command() {
        #expect(KeyCodeMapper.modifierDisplayName(.command) == "⌘")
    }

    /// 複数の修飾キーが全て含まれることを検証
    @Test func modifierDisplayName_multiple() {
        let mods: NSEvent.ModifierFlags = [.command, .shift]
        let result = KeyCodeMapper.modifierDisplayName(mods)
        #expect(result.contains("⇧"))
        #expect(result.contains("⌘"))
    }

    /// 修飾キーの表示順が⌃⌥⇧⌘になることを検証
    @Test func modifierDisplayName_order() {
        let mods: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        #expect(KeyCodeMapper.modifierDisplayName(mods) == "⌃⌥⇧⌘")
    }

    // MARK: - shortcutDisplayString テスト

    /// Option+HキーのショートカットがVK_ANSIに正しく変換されることを検証
    @Test func shortcutDisplayString_optionH() {
        let result = KeyCodeMapper.shortcutDisplayString(keyCode: 4, modifiers: .option, layoutCharacter: { _ in nil })
        #expect(result == "⌥H")
    }

    /// Command+Shift+MキーのショートカットがVK_ANSIに正しく変換されることを検証
    @Test func shortcutDisplayString_commandShiftM() {
        let result = KeyCodeMapper.shortcutDisplayString(keyCode: 46, modifiers: [.command, .shift], layoutCharacter: { _ in nil })
        #expect(result == "⇧⌘M")
    }
}
