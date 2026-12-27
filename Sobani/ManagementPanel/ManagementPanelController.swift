import AppKit
import SwiftUI
import os.log

@MainActor
final class ManagementPanelController: NSObject, NSWindowDelegate {
    private let logger = Logger(category: "ManagementPanelController")
    private var panel: NSPanel?
    private let viewModel: ManagementPanelViewModel

    init(appDelegate: AppDelegate) {
        self.viewModel = ManagementPanelViewModel(appDelegate: appDelegate)
        super.init()
    }

    func show() {
        if let panel {
            viewModel.setPanelVisible(true)
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        setupPanel()
    }

    func close() {
        panel?.orderOut(nil)
        viewModel.setPanelVisible(false)
    }

    func showSettings() {
        viewModel.selectedTab = .settings
        show()
    }

    func showSet(_ id: UUID, picture: UUID?, settingsFor windowID: Int? = nil) {
        if !viewModel.setSearch.isEmpty, !viewModel.filteredSets.contains(where: { $0.id == id }) {
            viewModel.setSearch = ""
        }
        viewModel.selectedSetID = id
        viewModel.selectedPictures = Set([picture].compactMap { $0 })
        viewModel.selectedTab = .sets
        viewModel.setSection = 0
        viewModel.setWindowRequest = windowID.map { .init(windowID: $0) }
        show()
    }

    func toggle() {
        if panel?.isVisible == true {
            close()
        } else {
            show()
        }
    }

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    private func setupPanel() {
        // 一覧は表示に切り替わったときに構築されるため、ビューを作る前に済ませる（初回描画を空の一覧にしない）
        viewModel.setPanelVisible(true)
        let contentView = ManagementPanelView(viewModel: viewModel)
        let hosting = NSHostingController(rootView: contentView)

        let panel = NSPanel(
            contentRect: NSRect(
                x: 0, y: 0,
                width: AppConstants.managementPanelWidth,
                height: AppConstants.managementPanelHeight
            ),
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L("management.title")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        viewModel.presentingWindow = panel
        panel.contentViewController = hosting
        panel.delegate = self
        panel.isFloatingPanel = true
        panel.level = SobaniWindowLevel.management
        panel.configureForFloating()
        panel.isMovableByWindowBackground = true
        let size = Self.initialFrameSize(
            available: panel.visibleScreenFrame.size,
            toolbarHeight: panel.frame.height - panel.contentLayoutRect.height
        )
        panel.setFrame(CGRect(origin: panel.frame.origin, size: size), display: false)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.panel = panel
        logger.info("Management panel opened")
    }

    static func initialFrameSize(available: CGSize, toolbarHeight: CGFloat) -> CGSize {
        // 初回は minSize が未確定。幅 1 pt の仮の領域でレイアウトを強制すると、画像一覧の配置が循環する。
        let minimum = AppConstants.managementPanelMinimumContentSize
        let idealHeight = AppConstants.managementPanelHeight + toolbarHeight
        return CGSize(
            width: max(minimum.width, min(AppConstants.managementPanelWidth, available.width - 32)),
            height: max(minimum.height + toolbarHeight, min(idealHeight, available.height - 32))
        )
    }

    // MARK: - NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        // Return false to prevent the panel from being deallocated.
        // Instead, hide it via close() so it can be reused on next show().
        close()
        return false
    }
}

/// 設定のみを開いたときに画像一覧やプレビューの監視を開始しないよう、管理パネルから独立させる。
@MainActor
final class SettingsWindowModel {
    weak var appDelegate: AppDelegate?
    weak var presentingWindow: NSWindow?
    let preferences: AppPreferences
    let loginManager: LaunchAtLoginManager
    let hotkeyManager: CarbonHotkeyManager
    let updater: SparkleManager

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        preferences = appDelegate.preferences
        loginManager = appDelegate.loginManager
        hotkeyManager = appDelegate.hotkeyManager
        updater = appDelegate.updater
    }

    func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        presentingWindow = panel
        panel.title = L("settings.title")
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.titlebarAppearsTransparent = true
        panel.contentViewController = NSHostingController(rootView: SettingsWindowContent(model: self))
        panel.contentMinSize = NSSize(width: 420, height: 360)
        panel.contentMaxSize = NSSize(width: 780, height: 1100)
        // 標準の各項目が収まる高さを上限とし、小さな画面ではフォーム内をスクロールする。
        let available = panel.visibleScreenFrame.insetBy(dx: 16, dy: 16)
        panel.setContentSize(NSSize(
            width: max(panel.contentMinSize.width, min(560, available.width)),
            height: max(panel.contentMinSize.height, min(920, available.height))
        ))
        panel.standardWindowButton(.zoomButton)?.isEnabled = false
        panel.level = SobaniWindowLevel.management
        panel.configureForFloating()
        panel.center()
        return panel
    }
}

private struct SettingsWindowContent: View {
    let model: SettingsWindowModel
    @AppStorage private var glassEnabled: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var language: Language

    init(model: SettingsWindowModel) {
        self.model = model
        _glassEnabled = model.preferences.panelGlassStorage
        _language = State(initialValue: model.preferences.language)
    }

    var body: some View {
        let glass = PanelGlass(enabled: glassEnabled, reduceTransparency: reduceTransparency)
        // 背景だけをタイトルバーまで広げ、スクロール中の行がタイトルに重ならないようにする。
        GeometryReader { geometry in
            SettingsView(viewModel: model)
                .id(language)
                .clipped()
                .padding(.top, geometry.safeAreaInsets.top)
                .ignoresSafeArea(.container, edges: .top)
        }
        .background { PanelBackground(glass: glass) }
        .environment(\.locale, language == .system ? .autoupdatingCurrent : Locale(identifier: language.rawValue))
        .environment(\.panelGlass, glass)
        .onReceive(NotificationCenter.default.publisher(for: .languageDidChange)) { notification in
            if let sender = notification.object as? LanguageManager, sender !== model.preferences.languageManager { return }
            language = model.preferences.language
            model.presentingWindow?.title = L("settings.title")
        }
    }
}
