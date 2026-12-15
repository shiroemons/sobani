import AppKit
import ServiceManagement
import SwiftUI
import Testing
@testable import Sobani

@Suite @MainActor final class SettingsViewTests {
    private let suite: String
    private let service = MockLoginItemService(mockStatus: .notRegistered)
    private let recorder = CarbonHotkeyManagerTests.Recorder()
    private let settings: HotkeySettings
    private let editor: HotkeyEditor
    private var opens = 0
    private lazy var session = AppDelegate(loginManager: LaunchAtLoginManager(service: service) { [weak self] in
        self?.opens += 1
    })
    private lazy var model = ManagementPanelViewModel(appDelegate: session)

    init() throws {
        let suite = UUID().uuidString
        self.suite = suite
        settings = HotkeySettings(defaults: try #require(UserDefaults(suiteName: suite)))
        editor = HotkeyEditor(settings: settings, manager: CarbonHotkeyManager(backend: recorder.backend))
    }

    isolated deinit {
        settings.defaults.removePersistentDomain(forName: suite)
    }

    private func configurePreferences() {
        let language = LanguageManager(defaults: settings.defaults, updatesSharedBundle: false)
        session.preferences = AppPreferences(languageManager: language) { _ in Issue.record("外観が変更された") }
    }

    private func showSettings() -> ManagementPanelTestHost {
        configurePreferences()
        model.setPanelVisible(true)
        let view = SettingsView(viewModel: model, hotkeys: editor)
        return ManagementPanelTestHost(view, size: CGSize(width: 640, height: 1000))
    }

    @Test func languageChangeUpdatesOnlyThePanelUsingThosePreferences() throws {
        configurePreferences()
        let controller = ManagementPanelController(appDelegate: session)
        controller.show()
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let host = try #require(panel.contentViewController as? NSHostingController<ManagementPanelView>)
        let panelModel = host.rootView.viewModel
        panel.title = "変更前"
        let initial = panelModel.languageRefreshId
        let other = LanguageManager(defaults: settings.defaults, updatesSharedBundle: false)
        NotificationCenter.default.post(name: .languageDidChange, object: other)
        #expect(panelModel.languageRefreshId == initial)
        #expect(panel.title == "変更前")
        panelModel.selectedTab = .registeredImages
        session.preferences.language = .english
        host.view.layoutSubtreeIfNeeded()
        #expect(panelModel.languageRefreshId != initial)
        #expect(panel.title == L("management.title"))
        #expect(panelModel.currentLocale == Locale(identifier: "en"))
        #expect(panelModel.selectedTab == .registeredImages)
        controller.close()
        session.preferences.language = .japanese
        #expect(panelModel.currentLocale == Locale(identifier: "ja"))
        #expect(!panel.isVisible)
        controller.show()
        #expect(panelModel.selectedTab == .registeredImages)
        session.preferences.language = .system
        #expect(panelModel.currentLocale == .autoupdatingCurrent)
    }

    @Test("設定画面でのホットキー切り替えは現在のセッションだけに反映する")
    func toggleUsesSessionHotkeys() async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        settings.isEnabled = false
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(SettingsView(viewModel: model), size: CGSize(width: 640, height: 1000))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
            session.hotkeyManager.teardown()
        }
        let toggle = try #require(host.view.descendants(of: NSSwitch.self).last)
        try #require(toggle.state == .off)
        toggle.state = .on
        try #require(toggle.sendAction(toggle.action, to: toggle.target))
        try await host.waitForLayout { self.settings.isEnabled }
        #expect(recorder.ids.count == settings.buildConfig().bindings.count)
    }

    @Test func resetButtonsRestoreOneShortcutOrAllShortcuts() async throws {
        let defaults = settings.buildConfig()
        settings.setKeyCode(1, for: .toggleVisibility)
        settings.setKeyCode(2, for: .toggleGhostMode)
        let host = showSettings()
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try await host.waitForLayout { host.view.descendants(of: NSButton.self).count == 3 }
        let first = try #require(host.view.descendants(of: NSButton.self).first)
        first.performClick(nil)
        try await host.waitForLayout { host.view.descendants(of: NSButton.self).count == 2 }
        #expect(settings.binding(for: .toggleVisibility) == defaults.bindings.first { $0.action == .toggleVisibility })
        #expect(settings.binding(for: .toggleGhostMode).keyCode == 2)
        let resetAll = try #require(host.view.descendants(of: NSButton.self).last)
        resetAll.performClick(nil)
        try await host.waitForLayout { !editor.display.hasNonDefaults }
        #expect(settings.buildConfig().bindings == defaults.bindings)
        #expect(recorder.ids.count == defaults.bindings.count * 2)
    }

    @Test func settingsPanelUpdatesLoginSnapAndOpacityIndependently() async throws {
        service.mockStatus = .requiresApproval
        let defaults = settings.defaults
        defaults.set(0.25, forKey: AppConstants.ghostModeAlphaKey)
        let host = showSettings()
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let switches = host.view.descendants(of: NSSwitch.self)
        try #require(switches.count == 3)
        let loginFrame = switches[0].convert(switches[0].bounds, to: host.view)
        let snapFrame = switches[1].convert(switches[1].bounds, to: host.view)
        let approval = try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return !frame.isEmpty && frame.minY > loginFrame.maxY && frame.maxY < snapFrame.minY && frame.maxX < loginFrame.minX
        })
        try host.click(approval)
        try await host.waitForLayout { opens == 1 }
        #expect(!service.registerCalled && !service.unregisterCalled)
        switches[0].state = .off
        try #require(switches[0].sendAction(switches[0].action, to: switches[0].target))
        try await host.waitForLayout { service.unregisterCalled }
        switches[1].state = .on
        try #require(switches[1].sendAction(switches[1].action, to: switches[1].target))
        try await host.waitForLayout { defaults.bool(forKey: AppConstants.snapEnabledKey) }
        let slider = try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return !frame.isEmpty && frame.minY > snapFrame.maxY && frame.width > host.view.bounds.width / 3 && frame.width < host.view.bounds.midX
        })
        try host.click(slider)
        try await host.waitForLayout { GhostModeSettings.loadAlpha(from: defaults) != 0.25 }
        let reads = service.statusReadCount
        settings.isEnabled = false
        defaults.set(0.75, forKey: AppConstants.ghostModeAlphaKey)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
        try await host.waitForLayout { !editor.isEnabled }
        #expect(service.statusReadCount == reads)
        #expect(GhostModeSettings.loadAlpha(from: defaults) == 0.75)
        #expect(!service.registerCalled)
    }
}
