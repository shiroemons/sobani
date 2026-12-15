import AppKit
import ServiceManagement
import os.log

/// SMAppService の操作を抽象化するプロトコル（テストDI用）
@MainActor protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

/// SMAppService.mainApp のデフォルト実装
extension SMAppService: LoginItemService {}

extension SMAppService.Status {
    /// 承認待ちでも登録は存在するため、スイッチから解除できるようにする。
    var isRegistered: Bool { self == .enabled || self == .requiresApproval }

    var menuState: NSControl.StateValue {
        self == .enabled ? .on : (self == .requiresApproval ? .mixed : .off)
    }
}

@MainActor
final class LaunchAtLoginManager {
    static let shared = LaunchAtLoginManager()
    private let service: LoginItemService
    private let logger = Logger(category: "LaunchAtLoginManager")
    private let openSettings: () -> Void

    /// テストDI用。プロダクションコードでは `shared` を使用すること。
    init(
        service: LoginItemService = SMAppService.mainApp,
        openSettings: @escaping () -> Void = { SMAppService.openSystemSettingsLoginItems() }
    ) {
        self.service = service
        self.openSettings = openSettings
    }

    var isEnabled: Bool {
        service.status == .enabled
    }

    var status: SMAppService.Status {
        service.status
    }

    var isRegistered: Bool { status.isRegistered }

    /// ログイン時起動を指定の状態にする。すでにその状態なら何もしない。
    ///
    /// 現在の状態を反転する操作だと、システム設定側で変更された直後に UI と逆の結果になるため、
    /// 呼び出し側は「望む状態」を渡すこと。
    @discardableResult
    func setEnabled(_ enabled: Bool) throws -> SMAppService.Status {
        let current = status
        guard enabled != current.isRegistered else { return current }
        if enabled {
            try service.register()
        } else {
            try service.unregister()
        }
        return status
    }

    func applySelection(
        _ enabled: Bool,
        showError: (Error) -> Void = { AlertFactory.make(style: .warning, messageText: $0.localizedDescription).runModal() }
    ) -> SMAppService.Status {
        do {
            let result = try setEnabled(enabled)
            if enabled, result == .requiresApproval { openSettings() }
            return result
        } catch {
            logger.error("Failed to toggle launch at login: \(error.localizedDescription, privacy: .public)")
            let result = status
            if result == .requiresApproval {
                openSettings()
            } else {
                showError(error)
            }
            return result
        }
    }

    /// ユーザーの承認待ち（`.requiresApproval`）ならシステム設定のログイン項目を開く。
    /// - Returns: システム設定を開いたかどうか。
    @discardableResult
    func openSystemSettingsIfApprovalRequired() -> Bool {
        guard status == .requiresApproval else { return false }
        openSettings()
        return true
    }
}
