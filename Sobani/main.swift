import Cocoa

// テストホストでは実ユーザーの AppleLanguages を変更しない。
if !AppDelegate.isRunningUnitTests {
    _ = LanguageManager.shared
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
