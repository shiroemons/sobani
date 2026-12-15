import AppKit
import Testing
@testable import Sobani

@Suite @MainActor struct AppDialogTests {
    @Test("メニューから開いた「このアプリについて」に現在のバージョンを表示する")
    func aboutPanelShowsCurrentVersion() throws {
        let delegate = AppDelegate()
        let menu = NSMenu()
        delegate.updateStatusMenu(menu)
        let index = try #require(menu.items.firstIndex { $0.action == #selector(AppDelegate.showAbout) })
        let visible = NSApp.windows.filter(\.isVisible)
        menu.performActionForItem(at: index)
        let panel = try #require(NSApp.windows.first { $0.isVisible && !visible.contains($0) && $0.canBecomeKey })
        defer { panel.orderOut(nil) }
        let labels = try #require(panel.contentView).descendants(of: NSTextField.self)
        #expect(labels.contains { $0.stringValue.contains(AppConstants.appVersion) })
    }

    @Test("確認ダイアログで選択したキャンセルを呼び出し元に返す")
    func cancelConfirmation() throws {
        let alert = AlertFactory.confirmation(messageText: "確認")
        let cancel = try #require(alert.buttons.last)
        let response = try present(window: alert.window) {
            cancel.performClick(nil)
        } using: {
            AlertFactory.present(alert)
        }
        #expect(response == .alertSecondButtonReturn)
    }

    @Test("画像選択をキャンセルするとファイルを返さない")
    func cancelImageSelection() throws {
        let panel = ImageFileDialog.makeOpenPanel()
        let selection = try present(window: panel) {
            panel.cancel(nil)
        } using: {
            ImageFileDialog.selectFile(panel)
        }
        #expect(selection == nil)
    }

    private func present<Result>(
        window: NSWindow, action: @escaping @MainActor () -> Void, using show: () -> Result
    ) throws -> Result {
        try #require(NSApp.modalWindow == nil)
        let deadline = ContinuousClock.now + .seconds(4)
        var acted = false
        let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
            MainActor.assumeIsolated {
                if ContinuousClock.now >= deadline {
                    Issue.record("ダイアログが時間内に閉じなかった")
                    NSApp.abortModal()
                } else if !acted, NSApp.modalWindow === window, window.isVisible {
                    acted = true
                    action()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        let result = show()
        #expect(acted)
        #expect(!window.isVisible)
        return result
    }
}
