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
    let statusMenuCleanup = Debouncer(delay: 0, mode: .default)
    private enum QuitRequest { case save, discard }
    private var quitRequest: QuitRequest?
    var presentAlert: AlertFactory.Presenter = AlertFactory.present
    var selectImageFile: ImageFileDialog.Picker = ImageFileDialog.selectFile
    let imageManager: ImageManager
    lazy var preferences = AppPreferences.shared
    lazy var updater = SparkleManager.shared
    lazy var hotkeyManager = CarbonHotkeyManager.shared
    lazy var onboardingManager = OnboardingManager(defaults: preferences.defaults)
    var hotkeySettings: HotkeySettings { HotkeySettings(defaults: preferences.defaults) }
    var terminateApplication: () -> Void = { NSApp.terminate(nil) }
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
    let loginManager: LaunchAtLoginManager
    let presetManager: LayoutPresetManager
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
    var firstLaunchController: FirstLaunchController?
    private(set) var onboardingController: OnboardingWindowController?
    weak var lastHighlightedWindow: ImageWindow?
    private lazy var managementPanelController = ManagementPanelController(appDelegate: self)
    private(set) lazy var settingsPanel = SettingsWindowModel(appDelegate: self).makePanel()

    init(
        stateManager: WindowStateManager = .shared,
        screenRestorationManager: ScreenRestorationManager = ScreenRestorationManager(),
        positionLogger: PositionLogger = .shared,
        loginManager: LaunchAtLoginManager = .shared,
        presetManager: LayoutPresetManager = .shared,
        imageManager: ImageManager = .shared
    ) {
        self.stateManager = stateManager
        self.screenRestorationManager = screenRestorationManager
        self.positionLogger = positionLogger
        self.loginManager = loginManager
        self.presetManager = presetManager
        self.imageManager = imageManager
        super.init()
        imageManager.sets.onUpdate = { [weak self] in self?.refreshImageSets() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupStatusBar()
        updater.startUpdater()
        let settings = hotkeySettings
        if settings.isEnabled {
            hotkeyManager.registerAll(config: settings.buildConfig())
        }
        restoreWindowSession(images: imageManager)
        NSApp.activate()
        if stateManager.isSaveBlocked {
            _ = presentAlert(AlertFactory.make(style: .warning, messageText: L("state.save_blocked")))
        }

        startWindowMonitoring()
    }

    @objc func showOnboarding() {
        if firstLaunchController?.showingTips == true { firstLaunchController?.close() }
        if let onboardingController {
            onboardingController.bringToFront()
            return
        }
        let controller = OnboardingWindowController(
            onboardingManager: onboardingManager, hotkeySettings: hotkeySettings, hotkeyManager: hotkeyManager
        )
        controller.onAddImage = { [weak self] in self?.changeDefaultImageFromMenu() }
        controller.onFinish = { [weak self] in self?.statusItem?.button?.performClick(nil) }
        onboardingController = controller
        controller.show { [weak self] in self?.onboardingController = nil }
    }

    func restoreWindowSession(images: ImageManager, screens: [ScreenInfo] = ScreenInfo.current()) {
        lastPersistedStates = stateManager.loadStates()
        statesAtLaunch = screenRestorationManager.loadPending(matching: lastPersistedStates, screens: screens)
        var states = statesAtLaunch
        windowIDs.restore(&states)
        logStates(event: "states.load", states, screens: screens)
        if onboardingManager.shouldShowOnboarding, !stateManager.isSaveBlocked {
            // 初回はプレビューと実物が重ならないよう、選択が済むまで画像ウィンドウを作らない。
            if onboardingManager.isFirstLaunch, states.isEmpty, !images.hasCustomDefault, images.registeredImageNames().isEmpty {
                let controller = FirstLaunchController(app: self, images: images)
                firstLaunchController = controller
                controller.showPicker()
                return
            }
            onboardingManager.markCompleted()
        }
        if !states.isEmpty {
            restoreWindows(states, screens: screens, images: images)
        } else if let image = images.defaultImage() {
            let window = makeImageWindow(image: image, displayName: AppConstants.defaultImageName, windowId: issueWindowId(), in: images)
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

    func toggleAllWindowsVisibility() {
        toggleWindows(zOrderedWindows)
    }

    @objc func showAllWindows() { setWindowsHidden(false) }
    @objc func hideAllWindows() { setWindowsHidden(true) }

    /// 指定ウィンドウ（省略時は全ウィンドウ）の表示状態をまとめて変更する。
    ///
    /// 個別に最前面へ出すと一瞬重なり順が変わるため、表示は最後の一括整列に任せる。
    func setWindowsHidden(_ hidden: Bool, windows: [ImageWindow]? = nil) {
        for imageWindow in windows ?? zOrderedWindows {
            imageWindow.setHidden(hidden, deferOrdering: true)
        }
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

    func quitIfNoWindows() {
        guard zOrderedWindows.isEmpty else { return }
        terminate(.save)
    }

    @objc func requestQuit() {
        let alert = AlertFactory.confirmation(
            messageText: L("quit.confirm_title"),
            informativeText: L("quit.confirm_message"),
            okTitle: L("quit.button"),
            cancelTitle: L("quit.cancel")
        )
        guard presentAlert(alert) == .alertFirstButtonReturn else { return }
        terminate(.save)
    }

    @objc func requestQuitWithoutSaving() {
        terminate(.discard)
    }

    private func terminate(_ request: QuitRequest) {
        guard quitRequest == nil else { return }
        quitRequest = request
        terminateApplication()
    }

    func defaultImageForNewWindow(in manager: ImageManager) -> NSImage? {
        guard let image = manager.defaultImage() else {
            ImageFileDialog.showLoadFailedAlert(fileNames: [L("image.default")], using: presentAlert)
            return nil
        }
        return image
    }

    /// 登録画像の明示的な選択では、復元時の代替画像で別の窓を作らない。
    @discardableResult
    func createNewWindow(imageName: String? = nil, in manager: ImageManager? = nil) -> Bool {
        let manager = manager ?? imageManager
        let resolved: (image: NSImage, displayName: String)
        if let imageName, imageName != AppConstants.defaultImageName {
            guard let registered = manager.registeredImage(named: imageName) else {
                ImageFileDialog.showLoadFailedAlert(fileNames: [imageName], using: presentAlert)
                return false
            }
            resolved = registered
        } else {
            guard let image = defaultImageForNewWindow(in: manager) else { return false }
            resolved = (image, AppConstants.defaultImageName)
        }
        let imageWindow = makeImageWindow(
            image: resolved.image, displayName: resolved.displayName, windowId: issueWindowId(), in: manager
        )
        addImageWindows([imageWindow])
        return true
    }

    private func createNewWindow(registeringImageAt url: URL, in manager: ImageManager) {
        let failed = registerImages(at: [url], in: manager)
        ImageFileDialog.showLoadFailedAlert(fileNames: failed, using: presentAlert)
    }

    /// 複数ファイルの登録・ウィンドウ追加をそれぞれ一度だけ通知し、失敗した元ファイル名を返す。
    func registerImages(
        at urls: [URL], createWindows: Bool = true, in imageManager: ImageManager
    ) -> [String] {
        var windows: [ImageWindow] = []
        var failedNames: [String] = []
        imageManager.batchingChanges {
            for url in urls {
                guard createWindows else {
                    if imageManager.registerImage(from: url) == nil { failedNames.append(url.lastPathComponent) }
                    continue
                }
                guard let loaded = imageManager.registerAndLoadImage(from: url) else {
                    failedNames.append(url.lastPathComponent)
                    continue
                }
                windows.append(makeImageWindow(
                    image: loaded.image, displayName: loaded.displayName, windowId: issueWindowId(), in: imageManager
                ))
            }
        }
        addImageWindows(windows)
        return failedNames
    }

    @objc func addNewWindowWithNewImageFromMenu() {
        let panel = ImageFileDialog.makeOpenPanel(message: L("file.select_new_image_message"))
        if let url = selectImageFile(panel) { createNewWindow(registeringImageAt: url, in: imageManager) }
    }
}

// MARK: - Termination

extension AppDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let quitReason = NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue
        let reply = Self.terminateReply(
            shouldTerminate: quitRequest != nil,
            isInstallingUpdate: updater.isInstallingUpdate,
            quitReason: quitReason,
            powerOffRequestedAt: powerOffRequestedAt
        )
        if reply == .terminateNow, quitRequest == nil {
            logger.notice("Terminating for system quit (reason=\(quitReason ?? 0, privacy: .public))")
        }
        return reply
    }

    func applicationWillTerminate(_ notification: Notification) {
        finishWindowSession()
        hotkeyManager.teardown()
        statusMenuCleanup.cancel()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    func finishWindowSession() {
        teardownScreenRestorationObservers()
        teardownStatePersistenceObservers()
        if quitRequest == .discard {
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
        createNewWindow(imageName: imageName, in: sender.imageManager)
    }

    func imageWindowRequestedNewWindowWithFileURL(_ sender: ImageWindow, fileURL: URL) {
        createNewWindow(registeringImageAt: fileURL, in: sender.imageManager)
    }

    func imageWindowDidClose(_ sender: ImageWindow) {
        closeImageWindows { $0 === sender }
    }

    func imageWindowDidBecomeActive(_ sender: ImageWindow) {
        moveWindowToFront(sender)
    }

    func imageWindowDidDeleteImage(named name: String, in manager: ImageManager) {
        applyDefaultImage(toWindowsDisplaying: name, in: manager)
    }

    func applyDefaultImage(toWindowsDisplaying name: String, in manager: ImageManager) {
        lazy var image = manager.defaultImage()
        for imageWindow in zOrderedWindows where imageWindow.displayName == name && imageWindow.playback == nil {
            guard let image else { return }
            imageWindow.applyDefaultImage(image)
        }
    }
}

// MARK: - Settings Actions

extension AppDelegate {
    @objc func toggleLaunchAtLogin(_ sender: NSMenuItem) {
        // メニュー表示中にシステム側で登録状態が変わっても、表示していた状態を基準にする。
        sender.state = loginManager.applySelection(sender.state == .off).menuState
    }

    @objc func toggleWindowSnap(_ sender: NSMenuItem) {
        let enabled = sender.state == .off
        preferences.isSnapEnabled = enabled
        sender.state = enabled ? .on : .off
    }

    @objc func showSettings() {
        settingsPanel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    @objc func showManagementPanel() {
        managementPanelController.toggle()
    }

    func showSettingsTab() {
        managementPanelController.showSettings()
    }

    func showSetEditor(_ id: UUID, picture: UUID?, settingsFor windowID: Int? = nil) {
        managementPanelController.showSet(id, picture: picture, settingsFor: windowID)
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

    func applyGlobalGhostAlpha(_ alpha: CGFloat) {
        guard let saved = GhostModeSettings.saveAlpha(alpha, to: preferences.defaults) else { return }
        for imageWindow in zOrderedWindows where imageWindow.isGhostMode && imageWindow.customGhostAlpha == nil {
            imageWindow.refreshImageAlpha(globalGhostAlpha: saved)
        }
        NotificationCenter.default.post(
            name: AppConstants.imageWindowStateDidChange,
            object: nil,
            userInfo: [AppConstants.notificationTriggerKey: AppConstants.SnapshotTrigger.ghostAlpha.rawValue]
        )
    }
}
