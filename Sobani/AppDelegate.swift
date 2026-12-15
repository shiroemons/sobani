import Cocoa
import os.log

// MARK: - App Delegate

/// Sobani アプリケーションのメインデリゲート。
///
/// メニューバー専用アプリ（`LSUIElement`）として動作し、ステータスバーメニュー、
/// ウィンドウのライフサイクル管理、ホットキー監視、画面復元を統括する。
/// ウィンドウの重なり順は `zOrderedWindows` 配列で管理される。
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let logger = Logger(category: "AppDelegate")
    /// Z順（前面→背面）でウィンドウを管理する単一配列。
    var zOrderedWindows: [ImageWindow] = []
    var statusItem: NSStatusItem?
    private var shouldTerminate = false
    private var shouldSkipSave = false
    /// 直近に willPowerOff（ログアウト・再起動・システム終了）を受けた時刻
    var powerOffRequestedAt: Date?
    /// すべてのウィンドウが非表示か。各ウィンドウの `isHidden` から導出する（二重管理による不整合を防ぐ）。
    var areWindowsHidden: Bool {
        !zOrderedWindows.isEmpty && zOrderedWindows.allSatisfy(\.isHidden)
    }
    private var windowIDs = WindowIDAllocator()

    let stateManager: WindowStateManager
    let screenRestorationManager: ScreenRestorationManager
    let positionLogger: PositionLogger
    // ドラッグやメニュー操作の途中では自動再配置しない。
    let screenChangeDebouncer = Debouncer(delay: AppConstants.screenChangeDebounceInterval, mode: .default)
    /// ウィンドウ状態の変更からスナップショットを更新するまでのデバウンス間隔
    private static let snapshotDebounceInterval: TimeInterval = 0.3
    let snapshotDebouncer = Debouncer(delay: AppDelegate.snapshotDebounceInterval)
    var pendingSnapshotTriggers: Set<AppConstants.SnapshotTrigger> = []
    var wakeContext = WakeRestorationContext()
    /// ディスプレイ切断時の復元用スナップショット。安定状態で定期的に更新される。
    var screenSnapshot = WakeRestorationContext()
    /// 起動直後のディスプレイ構成変化に追従するためのアンカー復元状態
    var launchContext = LaunchRestorationContext()
    var launchRestoreTimer: Timer?
    let persistDebouncer = Debouncer(delay: AppConstants.statePersistDebounceInterval)
    /// 最後に書き込んだ状態（変化がなければ書き込みを省く）
    var lastPersistedStates: [WindowState] = []
    /// 起動時に読み込んだ状態（「保存せずに終了」で書き戻す。随時保存で上書き済みのため）
    private var statesAtLaunch: [WindowState] = []
    /// 直近の画面構成変更時刻（直後の保存を見送る判定に使う）
    var lastScreenChangeAt: Date?
    var windowGeometryObservers: [NSObjectProtocol] = []
    var onboardingController: OnboardingWindowController?
    weak var lastHighlightedWindow: ImageWindow?
    private var managementPanelController: ManagementPanelController?
    /// `setWindowsHidden` でまとめて表示状態を変えている間か（Z-order の再適用を最後の 1 回にまとめる）
    private var isBatchingVisibilityChanges = false

    init(
        stateManager: WindowStateManager = .shared,
        screenRestorationManager: ScreenRestorationManager = ScreenRestorationManager(),
        positionLogger: PositionLogger = .shared
    ) {
        self.stateManager = stateManager
        self.screenRestorationManager = screenRestorationManager
        self.positionLogger = positionLogger
        super.init()
    }

    /// ユニットテストのホストとして起動されたか。
    ///
    /// テストはこのアプリをホストに実行されるため、通常起動すると実ユーザーの
    /// `window_states.json` などを読み書きし、ステータスバーやホットキーも登録してしまう。
    nonisolated static var isRunningUnitTests: Bool {
        let environment = ProcessInfo.processInfo.environment
        return ["XCTestConfigurationFilePath", "XCTestBundlePath", "XCTestSessionIdentifier"]
            .contains { environment[$0] != nil }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isRunningUnitTests else {
            logger.notice("Running as unit test host; skipping launch sequence")
            return
        }
        NSApp.appearance = AppThemeSettings.currentTheme.nsAppearance
        setupStatusBar()
        SparkleManager.shared.startUpdater()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(refreshHotkeyMonitors),
            name: AppConstants.hotkeySettingsDidChange,
            object: nil
        )
        if HotkeySettings.shared.isEnabled {
            setupHotkeyMonitors()
        }
        restoreWindowSession()
        NSApp.activate()
        if stateManager.isSaveBlocked {
            AlertFactory.make(style: .warning, messageText: L("state.save_blocked")).runModal()
        }

        if OnboardingManager.shared.shouldShowOnboarding {
            if statesAtLaunch.isEmpty {
                let controller = OnboardingWindowController()
                controller.onAddImage = { [weak self] in
                    self?.changeDefaultImageFromMenu()
                }
                controller.onFinish = { [weak self] in
                    self?.statusItem?.button?.performClick(nil)
                }
                controller.show { [weak self] in
                    self?.onboardingController = nil
                }
                onboardingController = controller
            } else {
                OnboardingManager.shared.markCompleted()
            }
        }

        startWindowMonitoring()
    }

    func restoreWindowSession(images: ImageManager = .shared, screens: [ScreenInfo] = ScreenInfo.current()) {
        lastPersistedStates = stateManager.loadStates()
        statesAtLaunch = screenRestorationManager.loadPending(matching: lastPersistedStates, screens: screens)
        var states = statesAtLaunch
        windowIDs.restore(&states)
        logStates(event: "states.load", states, screens: screens)
        if !states.isEmpty {
            restoreWindows(states, screens: screens, images: images)
        } else if let image = images.defaultImage() {
            let window = makeImageWindow(image: image, displayName: AppConstants.defaultImageName, windowId: issueWindowId())
            window.window.center()
            window.window.orderFront(nil)
            zOrderedWindows.append(window)
        } else {
            logger.error("Failed to load default image")
        }
    }

    func startWindowMonitoring() {
        setupScreenRestorationObservers()
        setupStatePersistenceObservers()
        pendingSnapshotTriggers.insert(.launch)
        updateScreenSnapshot()

        // ペンディングキューが存在する場合、起動直後に画面変化チェックをトリガー
        if screenRestorationManager.hasPending {
            handleScreenChange()
        }
    }
}

// MARK: - Window Management

extension AppDelegate {
    @objc func bringAllToFront() {
        NSApp.activate()
        setWindowsHidden(false)
    }

    @objc func toggleAllWindowsVisibility() {
        toggleWindows(zOrderedWindows)
    }

    /// 指定ウィンドウ（省略時は全ウィンドウ）の表示状態をまとめて変更する。
    ///
    /// 表示に戻したときの Z-order の再適用は `imageWindowDidChangeHidden` が行うが、
    /// ここではウィンドウごとに適用せず最後に 1 回だけ適用する。
    func setWindowsHidden(_ hidden: Bool, windows: [ImageWindow]? = nil) {
        let targets = windows ?? zOrderedWindows
        isBatchingVisibilityChanges = true
        for imageWindow in targets.reversed() where imageWindow.isHidden != hidden {
            imageWindow.setHidden(hidden)
        }
        isBatchingVisibilityChanges = false
        if !hidden {
            applyZOrderToWindows()
        }
    }

    /// すべて非表示なら表示し、1つでも表示中ならすべて非表示にする。
    private func toggleWindows(_ windows: [ImageWindow]) {
        guard !windows.isEmpty else { return }
        setWindowsHidden(!windows.allSatisfy(\.isHidden), windows: windows)
    }

    /// マウスカーソルのあるスクリーンに（最も大きく重なって）表示されているウィンドウ
    private func windowsOnCurrentScreen() -> [ImageWindow] {
        let screenFrames = NSScreen.screens.map(\.frame)
        guard let currentIndex = ScreenRestorationUtils.indexOfScreen(
            containingMouseLocation: NSEvent.mouseLocation, in: screenFrames
        ) else { return [] }

        return zOrderedWindows.filter { imageWindow in
            ScreenRestorationUtils.indexOfLargestOverlap(for: imageWindow.window.frame, in: screenFrames) == currentIndex
        }
    }

    func toggleCurrentScreenWindowsVisibility() {
        toggleWindows(windowsOnCurrentScreen())
    }

    @objc func addNewWindowFromMenu() { createNewWindow() }

    @objc func addNewWindowWithImageFromMenu(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        createNewWindow(imageName: name)
    }

    /// zOrderedWindowsの順序をNSWindowに反映する（最背面から順に重ねる）
    func applyZOrderToWindows() {
        var previousWindow: ImageWindow?
        for imageWindow in zOrderedWindows.reversed() {
            guard !imageWindow.isHidden else { continue }
            if let prev = previousWindow {
                imageWindow.window.order(.above, relativeTo: prev.window.windowNumber)
            } else {
                imageWindow.window.orderFront(nil)
            }
            previousWindow = imageWindow
        }
    }

    func issueWindowId() -> Int {
        windowIDs.issue(reservingOnWrap: Set(zOrderedWindows.lazy.map(\.windowId)))
    }

    func imageWindow(forWindowId id: Int) -> ImageWindow? {
        zOrderedWindows.first { $0.windowId == id }
    }

    func notifyWindowListDidChange(_ trigger: AppConstants.SnapshotTrigger) {
        NotificationCenter.default.post(
            name: AppConstants.imageWindowListDidChange,
            object: nil,
            userInfo: [AppConstants.notificationTriggerKey: trigger.rawValue]
        )
    }

    func moveWindowToFront(_ imageWindow: ImageWindow) {
        // クリックのたびに呼ばれるため、すでに最前面なら並べ替えと通知（保存・スナップショット・パネル再構築）を省く
        if zOrderedWindows.first === imageWindow {
            if !imageWindow.isHidden { imageWindow.window.orderFront(nil) }
            return
        }
        applyWindowOrder(ZOrderUtils.moveToFront(imageWindow, in: zOrderedWindows))
    }

    func moveWindowForward(_ imageWindow: ImageWindow) {
        applyWindowOrder(ZOrderUtils.moveForward(imageWindow, in: zOrderedWindows) { !$0.isHidden })
    }

    func moveWindowBackward(_ imageWindow: ImageWindow) {
        applyWindowOrder(ZOrderUtils.moveBackward(imageWindow, in: zOrderedWindows) { !$0.isHidden })
    }

    func moveWindowToBack(_ imageWindow: ImageWindow) {
        applyWindowOrder(ZOrderUtils.moveToBack(imageWindow, in: zOrderedWindows))
    }

    func applyWindowOrder(_ updated: [ImageWindow], trigger: AppConstants.SnapshotTrigger = .zorder) {
        guard !zOrderedWindows.elementsEqual(updated, by: { $0 === $1 }) else { return }
        zOrderedWindows = updated
        applyZOrderToWindows()
        notifyWindowListDidChange(trigger)
    }

    @objc func closeAllWindows() {
        cancelLaunchRestoration()
        cancelWakeRestoration()
        screenRestorationManager.clearAllPending()
        zOrderedWindows.forEach { $0.dismiss() }
        zOrderedWindows.removeAll()
        notifyWindowListDidChange(.closeAll)
        quitIfNoWindows()
    }

    /// すべてのウィンドウが閉じられた場合にアプリを終了する。
    ///
    /// `applicationShouldTerminate` は常に `.terminateCancel` を返すため、
    /// 終了は `shouldTerminate` フラグを設定してからこのメソッドを呼ぶか、
    /// 明示的な終了アクション経由で行う必要がある。
    func quitIfNoWindows() {
        guard zOrderedWindows.isEmpty else { return }
        shouldTerminate = true
        NSApp.terminate(nil)
    }

    @objc func quitFromMenu() {
        NSApp.activate()
        let alert = AlertFactory.confirmation(
            messageText: L("quit.confirm_title"),
            informativeText: L("quit.confirm_message"),
            okTitle: L("quit.button"),
            cancelTitle: L("quit.cancel")
        )
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        shouldTerminate = true
        NSApp.terminate(nil)
    }

    func requestQuit() { quitFromMenu() }

    @objc func quitWithoutSavingFromMenu() {
        shouldSkipSave = true
        shouldTerminate = true
        NSApp.terminate(nil)
    }

    func requestQuitWithoutSaving() { quitWithoutSavingFromMenu() }

    /// 新しいキャラクターウィンドウを作成して表示する。
    ///
    /// - Parameter imageName: 表示する画像名。`nil` または読み込めない名前の場合はデフォルト画像を使用する。
    func createNewWindow(imageName: String? = nil, in manager: ImageManager = .shared) {
        let resolved = Self.resolvedImage(named: imageName ?? AppConstants.defaultImageName, in: manager)
        let imageWindow = makeImageWindow(
            image: resolved.image, displayName: resolved.displayName, windowId: issueWindowId()
        )
        addImageWindows([imageWindow])
    }

    /// 外部の画像ファイルを登録し、新しいウィンドウで開く。登録に失敗した場合は開かない。
    ///
    /// - Returns: ウィンドウを開けたかどうか。
    @discardableResult
    func createNewWindow(registeringImageAt url: URL) -> Bool {
        registerImages(at: [url]).isEmpty
    }

    /// 複数ファイルの登録・ウィンドウ追加をそれぞれ一度だけ通知し、失敗した元ファイル名を返す。
    func registerImages(
        at urls: [URL], createWindows: Bool = true, in imageManager: ImageManager = .shared
    ) -> [String] {
        var windows: [ImageWindow] = []
        var failedNames: [String] = []
        imageManager.batchingChanges {
            for url in urls {
                guard let savedName = imageManager.registerImage(from: url) else {
                    failedNames.append(url.lastPathComponent)
                    continue
                }
                guard createWindows else { continue }
                // 復元と異なり、指定ファイルを開けなければ代替画像を表示せず失敗として扱う。
                guard let loaded = imageManager.registeredImage(named: savedName) else {
                    logger.error("Failed to load newly registered image")
                    failedNames.append(url.lastPathComponent)
                    continue
                }
                windows.append(makeImageWindow(
                    image: loaded.image, displayName: loaded.displayName, windowId: issueWindowId()
                ))
            }
        }
        addImageWindows(windows)
        return failedNames
    }

    @objc func addNewWindowWithNewImageFromMenu() {
        NSApp.activate()
        let panel = ImageFileDialog.makeOpenPanel(message: L("file.select_new_image_message"))
        if panel.runModal() == .OK, let url = panel.url, !createNewWindow(registeringImageAt: url) {
            ImageFileDialog.showLoadFailedAlert(fileNames: [url.lastPathComponent])
        }
    }
}

// MARK: - Termination

extension AppDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let quitReason = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue
        let reply = Self.terminateReply(
            shouldTerminate: shouldTerminate,
            isInstallingUpdate: SparkleManager.shared.isInstallingUpdate,
            quitReason: quitReason,
            powerOffRequestedAt: powerOffRequestedAt
        )
        if reply == .terminateNow && !shouldTerminate {
            logger.notice("Terminating for system quit (reason=\(quitReason ?? 0, privacy: .public))")
        }
        return reply
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !Self.isRunningUnitTests else { return }
        finishWindowSession(discardChanges: shouldSkipSave)
        CarbonHotkeyManager.shared.teardown()
    }

    func finishWindowSession(discardChanges: Bool) {
        teardownScreenRestorationObservers()
        teardownStatePersistenceObservers()
        if discardChanges {
            // 随時保存でセッション中の変更が書き込まれているため、起動時の状態に戻す
            if stateManager.saveStates(statesAtLaunch),
               !screenRestorationManager.savePending(restoringInitial: true) {
                logger.error("Failed to restore the initial pending window positions")
            }
        } else if let count = persistNow() {
            logger.notice("Saved \(count, privacy: .public) window states on terminate")
        }
    }
}

// MARK: - ImageWindowDelegate

extension AppDelegate: ImageWindowDelegate {
    var allImageWindows: [ImageWindow] { zOrderedWindows }

    func imageWindowRequestedNewWindow(_ sender: ImageWindow, imageName: String?) {
        createNewWindow(imageName: imageName)
    }

    func imageWindowRequestedNewWindowWithFileURL(_ sender: ImageWindow, fileURL: URL) {
        if !createNewWindow(registeringImageAt: fileURL) {
            ImageFileDialog.showLoadFailedAlert(fileNames: [fileURL.lastPathComponent])
        }
    }

    func imageWindowDidClose(_ sender: ImageWindow) {
        closeImageWindows { $0 === sender }
    }

    func imageWindowDidBecomeActive(_ sender: ImageWindow) {
        moveWindowToFront(sender)
    }

    /// 表示に戻したウィンドウを `zOrderedWindows` の重なり順に戻す（`orderFront` だけでは最前面に出てしまう）。
    ///
    /// ステータスメニューは開くたびに作り直すため、メニュー側の更新は不要。
    func imageWindowDidChangeHidden(_ sender: ImageWindow) {
        guard !sender.isHidden, !isBatchingVisibilityChanges else { return }
        applyZOrderToWindows()
    }

    func imageWindowDidDeleteImage(named name: String, in manager: ImageManager) {
        for imageWindow in zOrderedWindows where imageWindow.displayName == name {
            imageWindow.applyDefaultImage(in: manager)
        }
    }
}

// MARK: - Settings Actions

extension AppDelegate {
    @objc func toggleLaunchAtLogin() {
        let manager = LaunchAtLoginManager.shared
        let desired = !manager.isRegistered
        do {
            try manager.setEnabled(desired)
            if desired {
                manager.openSystemSettingsIfApprovalRequired()
            }
        } catch {
            logger.error("Failed to toggle launch at login: \(error.localizedDescription, privacy: .public)")
            manager.openSystemSettingsIfApprovalRequired()
        }
    }

    @objc func toggleWindowSnap(_ sender: NSMenuItem) {
        let current = SnapSettings.isEnabled
        SnapSettings.isEnabled = !current
        sender.state = !current ? .on : .off
    }

    @objc func showManagementPanel() {
        if managementPanelController == nil {
            managementPanelController = ManagementPanelController(appDelegate: self)
        }
        managementPanelController?.toggle()
    }
}

// MARK: - Ghost Mode

extension AppDelegate {
    @objc func toggleAllGhostMode() {
        toggleGhostMode(for: zOrderedWindows)
    }

    func toggleCurrentScreenGhostMode() {
        toggleGhostMode(for: windowsOnCurrentScreen())
    }

    /// 1つでもゴーストモードならすべて解除し、そうでなければすべてゴーストモードにする。
    private func toggleGhostMode(for windows: [ImageWindow]) {
        let anyGhosted = windows.contains(where: \.isGhostMode)
        for imageWindow in windows {
            imageWindow.setGhostMode(!anyGhosted)
        }
    }

    @objc func disableAllGhostMode() {
        for imageWindow in zOrderedWindows {
            imageWindow.setGhostMode(false)
        }
    }

    /// ゴーストモードの共通 alpha を変更し、全ウィンドウの見た目に反映する。
    ///
    /// 個別 alpha を持つウィンドウやゴーストでないウィンドウは `refreshImageAlpha()` の結果が変わらないため、
    /// 絞り込まずに全ウィンドウへ適用してよい。
    func applyGlobalGhostAlpha(_ alpha: CGFloat) {
        GhostModeSettings.globalAlpha = alpha
        for imageWindow in zOrderedWindows {
            imageWindow.refreshImageAlpha()
        }
    }
}
