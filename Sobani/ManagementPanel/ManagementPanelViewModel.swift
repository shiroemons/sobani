import AppKit
import Observation

@MainActor @Observable
final class ManagementPanelViewModel {
    private(set) weak var appDelegate: AppDelegate?
    // ウィンドウの破棄中も、パネルの設定先と通知元は作成時のセッションに固定する。
    let preferences: AppPreferences
    var currentLocale: Locale {
        let language = preferences.language
        return language == .system ? .autoupdatingCurrent : Locale(identifier: language.rawValue)
    }

    let presetManager: LayoutPresetManager
    let positionLogger: PositionLogger
    let imageManager: ImageManager
    @ObservationIgnored lazy var backgroundRemovalManager = BackgroundRemovalManager.shared
    let presetBrowser: LayoutPresetBrowser
    let settingsModel: SettingsWindowModel
    /// 選択・保存ダイアログをシートとして表示する親ウィンドウ（管理パネル）
    @ObservationIgnored weak var presentingWindow: NSWindow? {
        didSet { settingsModel.presentingWindow = presentingWindow }
    }
    @ObservationIgnored var presentFileDialog: @MainActor (NSSavePanel, NSWindow) async -> [URL] = { dialog, window in
        guard await dialog.beginSheetModal(for: window) == .OK else { return [] }
        if let open = dialog as? NSOpenPanel { return open.urls }
        guard let destination = dialog.url else { return [] }
        return [destination]
    }
    @ObservationIgnored private var activeFileDialog: NSSavePanel?
    var selectedTab: ManagementTab? = .images
    var activeTab: ManagementTab { selectedTab ?? .images }
    var selectedWindowIds: Set<Int> = []
    var selectedRegisteredImageName: String?
    var selectedSetID: UUID?
    @Observable final class SetWindowRequest: Identifiable {
        var windowID: Int?

        init(windowID: Int?) { self.windowID = windowID }
        func select(_ id: Int) { windowID = id }
    }
    var setWindowRequest: SetWindowRequest? {
        didSet {
            if setWindowRequest == nil { highlightSetWindow(nil) }
        }
    }
    private(set) weak var highlightedSetWindow: ImageWindow?
    var setSearch = ""
    var filteredSets: [ImageSet] {
        let sets = imageManager.sets.collections
        guard !setSearch.isEmpty else { return sets }
        return sets.filter { $0.name.localizedCaseInsensitiveContains(setSearch) }
    }
    var primaryPicture: UUID?
    var selectedPictures: Set<UUID> = []
    var setSection = 0
    private(set) var windows: [WindowInfo] = []
    private(set) var globalGhostAlpha = AppConstants.ghostModeAlphaDefault
    private(set) var registeredImageNames: [String] = []
    private(set) var windowCountByImageName: [String: Int] = [:]
    var windowStates: [WindowState] { windows.map { $0.toWindowState() } }
    var visibleWindowCount: Int { windows.lazy.filter { !$0.isHidden }.count }
    private(set) var languageRefreshId = UUID()
    @ObservationIgnored private var stateObserver: NSObjectProtocol?
    @ObservationIgnored private var listObserver: NSObjectProtocol?
    @ObservationIgnored private var imageListObserver: NSObjectProtocol?
    @ObservationIgnored private var languageObserver: NSObjectProtocol?
    @ObservationIgnored private var geometryObservers: [NSObjectProtocol] = []
    /// 管理パネルが表示中か。非表示中は通知による再構築を省き、表示時にまとめて反映する。
    private(set) var isPanelVisible = false
    @ObservationIgnored private let refreshDebouncer = Debouncer(delay: 0.1)

    enum ManagementTab: String, CaseIterable, Identifiable {
        case images
        case layouts
        case registeredImages
        case sets
        case logs
        case defaultImage
        case settings

        var id: String { rawValue }

        var label: String {
            switch self {
            case .images: return L("management.images")
            case .layouts: return L("management.layout")
            case .registeredImages: return L("management.registered_images")
            case .sets: return "画像セット"
            case .logs: return L("management.logs")
            case .defaultImage: return L("image.default")
            case .settings: return L("management.settings")
            }
        }

        var iconName: String {
            switch self {
            case .images: return "photo.on.rectangle"
            case .layouts: return "rectangle.3.group"
            case .registeredImages: return "photo.stack"
            case .sets: return "photo.stack.fill"
            case .logs: return "doc.text.magnifyingglass"
            case .defaultImage: return "photo"
            case .settings: return "gearshape"
            }
        }
    }

    /// 一覧は表示に切り替わったとき（`setPanelVisible(true)`）に構築する。
    init(appDelegate: AppDelegate, presetManager: LayoutPresetManager? = nil, imageManager: ImageManager? = nil) {
        self.appDelegate = appDelegate
        self.preferences = appDelegate.preferences
        self.presetManager = presetManager ?? appDelegate.presetManager
        self.positionLogger = appDelegate.positionLogger
        self.imageManager = imageManager ?? appDelegate.imageManager
        self.presetBrowser = LayoutPresetBrowser(images: self.imageManager)
        self.settingsModel = SettingsWindowModel(appDelegate: appDelegate)
        setupNotificationObservers()
    }

    isolated deinit {
        refreshDebouncer.cancel()
        let center = NotificationCenter.default
        let observers = [stateObserver, listObserver, imageListObserver, languageObserver].compactMap { $0 }
        for observer in observers + geometryObservers {
            center.removeObserver(observer)
        }
    }

    // MARK: - Panel Visibility

    /// 管理パネルの表示状態を伝える。表示に切り替わったら、非表示中に省いた更新をまとめて反映する。
    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        if visible {
            refreshRegisteredImageNames()
            if selectedTab == .layouts { presetBrowser.reload(presetManager.loadPresets()) }
        } else {
            setWindowRequest = nil
            activeFileDialog?.cancel(nil)
            activeFileDialog = nil
            presetBrowser.releasePreviews()
        }
        refreshDebouncer.cancel()
        rebuildWindows()
    }

    // MARK: - Window List

    private func rebuildWindows() {
        guard isPanelVisible, let appDelegate else {
            // 非表示の間に閉じた窓や変更前の画像を、パネルが保持し続けないようにする。
            windows = []
            windowCountByImageName = [:]
            return
        }
        let savedAlpha = preferences.ghostAlpha
        if globalGhostAlpha != savedAlpha { globalGhostAlpha = savedAlpha }
        let newWindows = appDelegate.zOrderedWindows.map { imageWindow in
            // 位置・サイズは画像（imageView）基準。WindowState・プリセット・位置エディタと同じ座標系にそろえる
            let imageFrame = imageWindow.imageFrameInScreen
            let dims = FormatUtils.formatDimensions(
                width: imageFrame.width, height: imageFrame.height)
            let subtitle = "\(dims) · \(imageWindow.localizedScreenName)"
            return WindowInfo(
                windowId: imageWindow.windowId,
                displayName: imageWindow.localizedDisplayName,
                subtitle: subtitle,
                isHidden: imageWindow.isHidden,
                isGhostMode: imageWindow.isGhostMode,
                opacityLevel: imageWindow.imageView.opacityLevel,
                thumbnail: imageWindow.imageView.image,
                originalImage: imageWindow.imageView.originalImage,
                cropRect: imageWindow.imageView.cropRect,
                customGhostAlpha: imageWindow.customGhostAlpha,
                effectiveGhostAlpha: imageWindow.customGhostAlpha ?? savedAlpha,
                isEditingCrop: imageWindow.isEditingCrop,
                isRemovingBackground: imageWindow.isRemovingBackground,
                originX: imageFrame.minX,
                originY: imageFrame.minY,
                width: imageFrame.width,
                height: imageFrame.height,
                imageName: imageWindow.displayName,
                isFlippedHorizontally: imageWindow.imageView.isFlippedHorizontally,
                rotationAngle: imageWindow.imageView.rotationAngle,
                playback: imageWindow.playback
            )
        }
        if !newWindows.elementsEqual(windows, by: { $0.matchesForDisplay($1) }) {
            windows = newWindows
            updateImageCounts()
        }
        guard !selectedWindowIds.isEmpty else { return }
        let prunedSelection = selectedWindowIds.intersection(newWindows.lazy.map(\.windowId))
        if prunedSelection != selectedWindowIds {
            selectedWindowIds = prunedSelection
        }
    }

    private func updateImageCounts() {
        var counts: [String: Int] = [:]
        for window in windows {
            counts[window.imageName, default: 0] += 1
        }
        if counts != windowCountByImageName {
            windowCountByImageName = counts
        }
    }

    func refreshRegisteredImageNames() {
        let newNames = imageManager.registeredImageNames()
        if newNames != registeredImageNames {
            registeredImageNames = newNames
        }
        if let selected = selectedRegisteredImageName, !newNames.contains(selected) {
            selectedRegisteredImageName = nil
        }
    }

}

// MARK: - Window Operations

extension ManagementPanelViewModel {
    // パネルからの操作は、状態変更通知の間引きを待たずにすぐ再構築する（triggerRefresh）。
    // 一括操作で届く通知は間引かれるため、ウィンドウごとに再構築されることはない。

    func updateWindow(_ windowId: Int, change: (ImageWindow) -> Void) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        change(imageWindow)
        triggerRefresh()
    }

    func toggleHidden(windowId: Int) {
        // 表示切り替えは AppDelegate に集約する（表示時に Z-order を再適用するため）
        updateWindow(windowId) { appDelegate?.setWindowsHidden(!$0.isHidden, windows: [$0]) }
    }

    func toggleGhostMode(windowId: Int) {
        updateWindow(windowId) { $0.toggleGhostMode() }
    }

    // MARK: - Bulk Operations

    func showAllWindows() {
        appDelegate?.setWindowsHidden(false)
        triggerRefresh()
    }

    func hideAllWindows() {
        appDelegate?.setWindowsHidden(true)
        triggerRefresh()
    }

    func ghostAllWindows() {
        appDelegate?.zOrderedWindows.forEach { $0.setGhostMode(true) }
        triggerRefresh()
    }

    func unghostAllWindows() {
        appDelegate?.zOrderedWindows.forEach { $0.setGhostMode(false) }
        triggerRefresh()
    }

    // MARK: - Detail View Operations

    func changeOpacity(windowId: Int, opacity: CGFloat) {
        updateWindow(windowId) { $0.applyOpacity(opacity) }
    }

    func changeBulkOpacity(opacity: CGFloat) {
        guard let appDelegate else { return }
        let selection = selectedWindowIds
        for window in appDelegate.zOrderedWindows where selection.isEmpty || selection.contains(window.windowId) {
            window.applyOpacity(opacity)
        }
        triggerRefresh()
    }

    /// 位置とサイズを画像（imageView）基準の値で変更する。
    func changePositionAndSize(
        windowId: Int, from original: PositionEditorInput.Fields, to edited: PositionEditorInput.Fields
    ) -> PositionEditorInput.Fields? {
        guard isShowingDetails(for: windowId), original != edited,
              var frame = PositionEditorInput.parseFrame(edited),
              let window = findImageWindow(by: windowId) else { return nil }

        // 未編集の項目は、丸めた表示値や一覧の更新前の座標ではなく、適用時点の実寸を使う。
        let live = window.imageFrameInScreen
        if original.x == edited.x { frame.origin.x = live.origin.x }
        if original.y == edited.y { frame.origin.y = live.origin.y }
        let widthEdited = original.width != edited.width
        let heightEdited = original.height != edited.height
        if !widthEdited, !heightEdited { frame.size = live.size }
        window.setPositionAndSize(origin: frame.origin, size: frame.size, preferWidth: widthEdited && !heightEdited)
        triggerRefresh()
        let result = window.imageFrameInScreen
        return PositionEditorInput.fields(originX: result.minX, originY: result.minY, width: result.width, height: result.height)
    }

    /// ミニマップでのドラッグ中: 画像の原点だけ動かす（ミニマップの座標は windowStates と同じ画像基準）。
    ///
    /// 状態変更の通知はドラッグ完了時に1回だけ送る。ドラッグ中のパネルの再構築は移動通知の間引きに任せる
    /// （ミニマップはドラッグ中のウィンドウを「開始位置 + ドラッグ量」で描くため、再構築されても二重に動かない）。
    func moveWindowDuringDrag(windowId: Int, origin: CGPoint) {
        guard isShowingWindows else { return }
        findImageWindow(by: windowId)?.setImageOrigin(origin)
    }

    /// ミニマップでのドラッグ完了: 最終位置へ動かして `.position` を通知し、パネルの状態を同期する。
    ///
    /// 通知しないと、起動時・スリープ復帰時の画面復元がドラッグ前の位置へ戻してしまう。
    func finishWindowDrag(windowId: Int, origin: CGPoint) {
        updateWindow(windowId) { window in
            // タブ切り替え時は移動済みの位置を確定し、遅れて届く座標では動かさない。
            if isShowingWindows, window.imageFrameInScreen.origin != origin {
                window.setPositionAndSize(origin: origin, size: window.imageView.frame.size)
            } else {
                window.notifyStateDidChange(.position)
            }
        }
    }

    func findImageWindow(by windowId: Int) -> ImageWindow? {
        appDelegate?.imageWindow(forWindowId: windowId)
    }

    func windows(using setID: UUID) -> [WindowInfo] {
        windows.filter { $0.playback?.setID == setID }
    }

    // シートの終了アニメーション中に別の窓を選んでも、青枠を残さない。
    func highlightSetWindow(_ window: ImageWindow?) {
        highlightedSetWindow?.hideHighlightBorder()
        highlightedSetWindow = window
        window?.showHighlightBorder()
    }

    // MARK: - Dialogs

    /// 選択・保存ダイアログを管理パネルの上に表示する。
    ///
    /// 非同期の表示開始までにパネルが閉じたり、別のシートが開いたりした場合は取り消す。
    func runDialog(_ dialog: NSSavePanel) async -> [URL] {
        guard isPanelVisible, activeFileDialog == nil, let window = presentingWindow,
              window.isVisible, window.attachedSheet == nil else { return [] }
        activeFileDialog = dialog
        let urls = await presentFileDialog(dialog, window)
        // 取り消しの完了前にパネルを開き直しても、前回の選択を反映しない。
        guard activeFileDialog === dialog else { return [] }
        activeFileDialog = nil
        return presentingWindow === window ? urls : []
    }

}

// MARK: - Window Synchronization

extension ManagementPanelViewModel {

    private func setupNotificationObservers() {
        let center = NotificationCenter.default
        stateObserver = center.addObserver(
            forName: AppConstants.imageWindowStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        listObserver = center.addObserver(
            forName: AppConstants.imageWindowListDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.triggerRefresh()
            }
        }
        imageListObserver = center.addObserver(
            forName: AppConstants.registeredImagesDidChange,
            object: imageManager,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPanelVisible else { return }
                self.refreshRegisteredImageNames()
            }
        }
        languageObserver = center.addObserver(
            forName: .languageDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let sender = note.object as? LanguageManager
            MainActor.assumeIsolated {
                guard let self else { return }
                if let sender, sender !== self.preferences.languageManager { return }
                self.languageRefreshId = UUID()
                self.triggerRefresh()
            }
        }
        // 画面復元などのプログラムによる移動・リサイズは状態変更通知を伴わないため、NSWindow の通知も監視する
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            let observer = center.addObserver(
                forName: name, object: nil, queue: .main
            ) { @Sendable [weak self] note in
                let window = note.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let window else { return }
                    self?.scheduleGeometryRefresh(for: window)
                }
            }
            geometryObservers.append(observer)
        }
    }

    private func scheduleGeometryRefresh(for window: NSWindow) {
        // 移動・リサイズ通知はすべてのウィンドウから届くため、安価な判定を先に済ませる
        guard isPanelVisible, !refreshDebouncer.isPending,
              appDelegate?.zOrderedWindows.contains(where: { $0.window === window }) == true else { return }
        scheduleRefresh()
    }

    /// 通知を間引いて再構築する。
    ///
    /// 予約中に届いた通知は無視するが、予約した再構築は実行時点の状態を読むため最終状態は必ず反映される。
    private func scheduleRefresh() {
        guard isPanelVisible, !refreshDebouncer.isPending else { return }
        refreshDebouncer.schedule { [weak self] in self?.triggerRefresh() }
    }

    /// 現在の `zOrderedWindows` からウィンドウ一覧を再構築する。
    /// 画像キャッシュは一覧に変化があったときだけ再構築される（`rebuildWindows` 参照）。
    func triggerRefresh() {
        guard isPanelVisible else { return }
        // 今回の再構築前に受け取った通知はすべて反映される。以降の通知は改めて予約できる。
        refreshDebouncer.cancel()
        rebuildWindows()
    }
}
