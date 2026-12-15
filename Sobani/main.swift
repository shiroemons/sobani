import Cocoa

@MainActor
struct AppLaunch {
    let application: NSApplication
    let delegate: AppDelegate?

    init(environment: [String: String], defaults: UserDefaults) {
        let hostKeys = ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"]
        // テストホストでは実ユーザーの設定やウィンドウを復元せず、サービスやホットキーも登録しない。
        if hostKeys.contains(where: { environment[$0] != nil }) {
            application = .shared
            delegate = nil
            return
        }

        // AppKit が最初の UI を作る前に言語を確定する。
        LanguageManager.restoreLanguageAtLaunch(in: defaults)
        _ = LanguageManager.shared
        application = .shared
        delegate = AppDelegate()
    }
}

let launch = AppLaunch(environment: ProcessInfo.processInfo.environment, defaults: .standard)
launch.application.delegate = launch.delegate
launch.application.run()
