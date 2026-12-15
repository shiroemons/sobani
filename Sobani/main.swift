import Cocoa

// テストホストでは実ユーザーの設定やウィンドウを復元せず、サービスやホットキーも登録しない。
let isTestHost = AppDelegate.isRunningUnitTests
if !isTestHost {
    LanguageManager.restoreLanguageAtLaunch()
    _ = LanguageManager.shared
}

let app = NSApplication.shared
let delegate = isTestHost ? nil : AppDelegate()
app.delegate = delegate
app.run()
