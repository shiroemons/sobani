import Cocoa

// MARK: - Hotkey Monitor Types

extension AppDelegate {
    enum KeyboardAction: Sendable, CaseIterable {
        case toggleVisibility
        case toggleScreenVisibility
        case toggleGhostMode
        case toggleScreenGhostMode
        case nextSetPicture
        case pauseSet
        case toggleManagement

        var label: String {
            switch self {
            case .toggleVisibility: return L("management.hotkey_toggle_visibility")
            case .toggleScreenVisibility: return L("management.hotkey_toggle_screen_visibility")
            case .toggleGhostMode: return L("management.hotkey_toggle_ghost")
            case .toggleScreenGhostMode: return L("management.hotkey_toggle_screen_ghost")
            case .toggleManagement: return L("management.hotkey_toggle_management")
            case .nextSetPicture: return "最前面の画像セットを次へ"
            case .pauseSet: return "最前面の画像セットを一時停止・再開"
            }
        }
    }

    struct HotkeyBinding: Sendable, Equatable {
        let action: KeyboardAction
        let keyCode: UInt16
        let modifiers: NSEvent.ModifierFlags
    }

    struct HotkeyConfig: Sendable, Equatable {
        let bindings: [HotkeyBinding]
    }
}

// MARK: - Hotkey Setup

extension AppDelegate {
    func performKeyboardAction(_ action: KeyboardAction) {
        guard NSApp.modalWindow == nil, NSApp.keyWindow?.sheetParent == nil else { return }
        switch action {
        case .toggleVisibility: toggleAllWindowsVisibility()
        case .toggleScreenVisibility: toggleCurrentScreenWindowsVisibility()
        case .toggleGhostMode: toggleAllGhostMode()
        case .toggleScreenGhostMode: toggleCurrentScreenGhostMode()
        case .toggleManagement: showManagementPanel()
        case .nextSetPicture: frontSetWindow?.nextPicture()
        case .pauseSet: frontSetWindow?.toggleSetPause()
        }
    }

    private var frontSetWindow: ImageWindow? {
        zOrderedWindows.first { !$0.isHidden && $0.playback != nil }
    }
}
