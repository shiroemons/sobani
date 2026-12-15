import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - HotkeyInputValidator

/// ホットキー入力の検証（UI から切り離してテストできるようにする）
enum HotkeyInputValidator {
    enum Result: Equatable {
        /// ホットキーとして登録できる組み合わせ（修飾キーは `HotkeySettings.supportedModifiers` に限定済み）
        case accept(keyCode: UInt16, modifiers: NSEvent.ModifierFlags)
        /// 録音を取り消す（Esc）
        case cancel
        /// 登録できない組み合わせ（修飾キーなし・Shift のみなど）。録音を続ける
        case ignore
    }

    static func evaluate(keyCode: UInt16, modifierFlags: NSEvent.ModifierFlags) -> Result {
        if keyCode == UInt16(kVK_Escape) {
            return .cancel
        }
        // キー入力のフラグには Caps Lock・fn・テンキーなども含まれるが、Carbon の登録では落とされるため、
        // それらだけで「修飾キーあり」と判定すると単独キーがシステム全体で奪われてしまう
        // Shift だけでは通常の文字入力（大文字など）を奪ってしまうため、Shift 以外の修飾キーを必須にする
        guard let modifiers = HotkeySettings.normalizedModifiers(modifierFlags) else { return .ignore }
        return .accept(keyCode: keyCode, modifiers: modifiers)
    }

    /// 同じキーと修飾キーの組み合わせが複数の操作に割り当てられているか。
    ///
    /// 修飾キーは `HotkeySettings` から読んだ値（Carbon が扱うものに正規化済み）を渡すこと。
    static func containsDuplicates(_ shortcuts: [AppDelegate.HotkeyBinding]) -> Bool {
        var seen = Set<UInt64>()
        for shortcut in shortcuts {
            let key = UInt64(shortcut.keyCode) << 32 | UInt64(shortcut.modifiers.rawValue)
            if !seen.insert(key).inserted {
                return true
            }
        }
        return false
    }
}

// MARK: - KeyCaptureView

/// キー入力をキャプチャするNSView
final class KeyCaptureView: NSView {
    var onKeyCapture: ((UInt16, NSEvent.ModifierFlags) -> Void)?
    var onCancel: (() -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        if let window {
            center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: window)
        }
        if let newWindow {
            // 録音中にパネルを閉じたり他のウィンドウへ移ったりしたら録音をやめ、ホットキーを登録し直させる
            center.addObserver(
                self, selector: #selector(windowDidResignKey(_:)),
                name: NSWindow.didResignKeyNotification, object: newWindow
            )
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            // SwiftUI の再配置中に一時的にフォーカスが外れても、戻っていれば録音を継続する。
            DispatchQueue.main.async { [weak self] in
                guard let self, window?.firstResponder !== self else { return }
                onCancel?()
            }
        }
        return resigned
    }

    @objc private func windowDidResignKey(_ notification: Notification) {
        onCancel?()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // ⌘ を含む組み合わせはメニューなどに先に取られるため、録音中はここで受け取る
        guard window?.firstResponder === self else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        switch HotkeyInputValidator.evaluate(keyCode: event.keyCode, modifierFlags: event.modifierFlags) {
        case .accept(let keyCode, let modifiers):
            onKeyCapture?(keyCode, modifiers)
        case .cancel:
            onCancel?()
        case .ignore:
            break
        }
    }
}

// MARK: - HotkeyRecorderRepresentable

/// SwiftUIからキーキャプチャViewを使うためのブリッジ
struct HotkeyRecorderRepresentable: NSViewRepresentable {
    let onCapture: (UInt16, NSEvent.ModifierFlags) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> KeyCaptureView {
        KeyCaptureView()
    }

    func updateNSView(_ nsView: KeyCaptureView, context: Context) {
        nsView.onKeyCapture = onCapture
        nsView.onCancel = onCancel
        guard nsView.window?.firstResponder !== nsView else { return }
        nsView.window?.makeFirstResponder(nsView)
    }
}

// MARK: - HotkeyRecorderButton

/// ホットキーレコーディングボタン
/// 通常時はショートカット表示、クリックで録音モードに切り替え
struct HotkeyRecorderButton: View {
    let editor: HotkeyEditor
    let action: AppDelegate.KeyboardAction
    let shortcutLabel: String

    var body: some View {
        ZStack {
            if editor.recordingAction == action {
                HStack {
                    Text(L("management.hotkey_press_key"))
                        .foregroundStyle(.secondary)
                    HotkeyRecorderRepresentable(
                        onCapture: { editor.capture($0, modifiers: $1, for: action) },
                        onCancel: { editor.cancelRecording(action) }
                    )
                    // 不可視だがファーストレスポンダーとして機能
                    .frame(width: 0, height: 0)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.accentColor, lineWidth: 2)
                )
            } else {
                Button {
                    editor.beginRecording(action)
                } label: {
                    Text(shortcutLabel)
                        .font(.system(.body, design: .monospaced))
                        .frame(minWidth: 60)
                }
                .accessibilityLabel(action.label)
                .accessibilityValue(shortcutLabel)
            }
        }
        .frame(height: 24)
        .onDisappear { editor.cancelRecording(action) }
    }
}
