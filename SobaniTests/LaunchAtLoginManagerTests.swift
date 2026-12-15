import AppKit
import ServiceManagement
import Testing
@testable import Sobani

/// シングルトンの一貫性、ステータス取得、トグル動作を検証するテスト（SMAppServiceはコード署名環境でのみ完全動作）
@Suite @MainActor struct LaunchAtLoginManagerTests {

    @Test(arguments: [SMAppService.Status.enabled, .notRegistered, .requiresApproval])
    func menuHonorsDisplayedIntentAfterExternalChange(displayed: SMAppService.Status) throws {
        let service = MockLoginItemService(mockStatus: displayed)
        let manager = LaunchAtLoginManager(service: service)
        let delegate = AppDelegate(loginManager: manager)
        let menu = NSMenu()
        delegate.updateSettingsMenu(menu, language: .english)
        let action = #selector(AppDelegate.toggleLaunchAtLogin(_:))
        let item = try #require(menu.items.first { $0.action == action })
        #expect(item.state == displayed.menuState)
        service.mockStatus = displayed.isRegistered ? .notRegistered : .enabled
        try #require(NSApp.sendAction(action, to: item.target, from: item))
        #expect(!service.registerCalled)
        #expect(!service.unregisterCalled)
        #expect(item.state == (displayed.isRegistered ? .off : .on))
    }

    @Test func pendingApprovalOpensSettingsAndCanBeCancelledFromMenu() throws {
        let service = MockLoginItemService(mockStatus: .requiresApproval)
        let opened = MockLoginItemService.settingsOpenCount
        let manager = LaunchAtLoginManager(service: service)
        #expect(manager.applySelection(true) == .requiresApproval)
        #expect(MockLoginItemService.settingsOpenCount == opened + 1)
        let delegate = AppDelegate(loginManager: manager)
        let menu = NSMenu()
        delegate.updateSettingsMenu(menu, language: .english)
        let item = try #require(menu.items.first { $0.action == #selector(AppDelegate.toggleLaunchAtLogin(_:)) })
        #expect(item.state == .mixed)
        delegate.toggleLaunchAtLogin(item)
        #expect(service.unregisterCalled)
        #expect(item.state == .off)
        #expect(MockLoginItemService.settingsOpenCount == opened + 1)
    }

    @Test func failedSelectionKeepsSystemStatusAndReportsError() {
        let service = MockLoginItemService(mockStatus: .notRegistered, shouldThrow: true)
        let manager = LaunchAtLoginManager(service: service)
        var errors = 0
        let result = manager.applySelection(true) { _ in errors += 1 }
        #expect(result == .notRegistered)
        #expect(errors == 1)
    }

    @Test func failedCancellationWhileApprovalIsPendingReopensSettings() {
        let service = MockLoginItemService(mockStatus: .requiresApproval, shouldThrow: true)
        let opened = MockLoginItemService.settingsOpenCount
        let manager = LaunchAtLoginManager(service: service)
        let status = manager.applySelection(false) { _ in Issue.record("承認待ちの状態で警告を表示した") }
        #expect(status == .requiresApproval)
        #expect(MockLoginItemService.settingsOpenCount == opened + 1)
    }

    @Test func pendingApprovalCanBeCancelled() throws {
        let service = MockLoginItemService(mockStatus: .requiresApproval)
        let manager = LaunchAtLoginManager(service: service)
        #expect(manager.isRegistered)
        #expect(service.statusReadCount == 1)
        #expect(!manager.isEnabled)
        try manager.setEnabled(true)
        #expect(!service.registerCalled)
        try manager.setEnabled(false)
        #expect(service.unregisterCalled)
    }

    /// sharedインスタンスが同一オブジェクトであることを検証
    @Test func sharedInstanceIsSingleton() {
        let shared = LaunchAtLoginManager.shared
        #expect(shared === LaunchAtLoginManager.shared)
        #expect(shared !== LaunchAtLoginManager(service: MockLoginItemService(mockStatus: .notRegistered)))
    }

    /// isEnabledがstatusの.enabled判定と一致することを検証
    @Test func isEnabledReflectsStatus() {
        let manager = LaunchAtLoginManager.shared
        #expect(manager.isEnabled == (manager.status == .enabled))
    }

    /// statusが有効なSMAppService.Statusのいずれかであることを検証
    @Test func statusCanBeRead() {
        let status = LaunchAtLoginManager.shared.status
        let validStatuses: [SMAppService.Status] = [
            .enabled, .requiresApproval, .notRegistered, .notFound
        ]
        #expect(validStatuses.contains(status))
    }

    /// 登録サービスのエラーがsetEnabled()で伝播されることを検証
    @Test func setEnabledPropagatesRegistrationError() {
        let mock = MockLoginItemService(mockStatus: .notRegistered, shouldThrow: true)
        let manager = LaunchAtLoginManager(service: mock)
        #expect(throws: (any Error).self) { try manager.setEnabled(true) }
    }

    /// DI用の新しいインスタンスが作成できることを検証
    @Test func canCreateNewInstance() {
        let instance = LaunchAtLoginManager(service: SMAppService.mainApp)
        #expect(instance !== LaunchAtLoginManager.shared)
    }

    // MARK: - DI Tests

    /// モックサービスでisEnabledがtrueを返すことを検証
    @Test func diMockServiceEnabled() {
        let mock = MockLoginItemService(mockStatus: .enabled)
        let manager = LaunchAtLoginManager(service: mock)
        #expect(manager.isEnabled)
        #expect(manager.status == .enabled)
    }

    /// モックサービスでisEnabledがfalseを返すことを検証
    @Test func diMockServiceNotRegistered() {
        let mock = MockLoginItemService(mockStatus: .notRegistered)
        let manager = LaunchAtLoginManager(service: mock)
        #expect(!manager.isEnabled)
        #expect(manager.status == .notRegistered)
    }

    /// setEnabled(true)が未登録時にregisterを呼ぶことを検証
    @Test func setEnabledTrueCallsRegister() throws {
        let mock = MockLoginItemService(mockStatus: .notRegistered)
        let manager = LaunchAtLoginManager(service: mock)
        try manager.setEnabled(true)
        #expect(mock.registerCalled)
        #expect(!mock.unregisterCalled)
    }

    /// すでに望む状態ならsetEnabledは何も呼ばないことを検証（反転操作による誤動作の防止）
    @Test(arguments: [(SMAppService.Status.enabled, true), (SMAppService.Status.notRegistered, false)])
    func setEnabledIsNoOpWhenAlreadyInState(status: SMAppService.Status, enabled: Bool) throws {
        let mock = MockLoginItemService(mockStatus: status)
        let manager = LaunchAtLoginManager(service: mock)
        try manager.setEnabled(enabled)
        #expect(!mock.registerCalled)
        #expect(!mock.unregisterCalled)
    }

    /// setEnabled(false)が有効時にunregisterを呼ぶことを検証
    @Test func setEnabledFalseCallsUnregister() throws {
        let mock = MockLoginItemService(mockStatus: .enabled)
        let manager = LaunchAtLoginManager(service: mock)
        try manager.setEnabled(false)
        #expect(mock.unregisterCalled)
        #expect(!mock.registerCalled)
    }

}

/// テスト用のモックログインアイテムサービス
@MainActor final class MockLoginItemService: LoginItemService {
    private(set) static var settingsOpenCount = 0

    static func openSystemSettingsLoginItems() {
        settingsOpenCount += 1
    }

    var mockStatus: SMAppService.Status
    private let shouldThrow: Bool
    var registerCalled = false
    var unregisterCalled = false
    private(set) var statusReadCount = 0

    init(mockStatus: SMAppService.Status, shouldThrow: Bool = false) {
        self.mockStatus = mockStatus
        self.shouldThrow = shouldThrow
    }

    var status: SMAppService.Status {
        statusReadCount += 1
        return mockStatus
    }

    func register() throws {
        if shouldThrow { throw MockError.testError }
        registerCalled = true
        mockStatus = .enabled
    }

    func unregister() throws {
        if shouldThrow { throw MockError.testError }
        unregisterCalled = true
        mockStatus = .notRegistered
    }

    enum MockError: Error {
        case testError
    }
}
