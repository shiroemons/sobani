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
    private lazy var session = AppDelegate(loginManager: LaunchAtLoginManager(service: service))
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

    @Test func inputSourceChangeRefreshesLabelsWithoutRegisteringShortcuts() async throws {
        configurePreferences()
        let center = NotificationCenter()
        final class Layout {
            var label = "A"
        }
        let layout = Layout()
        let hotkeys = HotkeyEditor(settings: settings, manager: editor.manager) { _ in layout.label }
        model.setPanelVisible(true)
        let view = SettingsView(viewModel: model, hotkeys: hotkeys, inputSourceNotifications: center)
        let host = ManagementPanelTestHost(view)
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try await host.waitForLayout { hotkeys.display.rows.first?.label == "A" }
        let original = hotkeys.display.rows.map(\.binding)
        layout.label = "Q"
        center.post(name: KeyCodeMapper.inputSourceDidChange, object: nil)
        try await host.waitForLayout { hotkeys.display.rows.first?.label == "Q" }
        #expect(hotkeys.display.matches(original))
        #expect(recorder.ids.isEmpty)
    }

    @Test(arguments: [true, false])
    func changingAppearanceFromSettings(changeLanguage: Bool) async throws {
        let language = LanguageManager(defaults: settings.defaults, updatesSharedBundle: false)
        var appearances: [NSAppearance.Name?] = []
        session.preferences = AppPreferences(languageManager: language) { appearances.append($0?.name) }
        session.hotkeyManager = editor.manager
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(SettingsView(viewModel: model), size: CGSize(width: 640, height: 1000))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        host.panel.displayIfNeeded()
        let switches = host.view.descendants(of: NSSwitch.self).map { $0.convert($0.bounds, to: host.view) }
        try #require(switches.count == 3)
        // Picker が AppKit のポップアップを使わない場合は、不透明度スライダーより下の操作領域を探す。
        let popups = host.view.descendants(of: NSPopUpButton.self)
        let controls: [NSView] = popups.isEmpty ? host.view.descendants(of: NSView.self) : popups
        let slider = try opacitySlider(in: host, below: switches[1])
        let sliderFrame = slider.convert(slider.bounds, to: host.view)
        let pickers = controls.map { $0.convert($0.bounds, to: host.view) }.filter {
            $0.minY > sliderFrame.maxY && $0.maxY < switches[2].minY && $0.midX > host.view.bounds.midX && !$0.isEmpty
        }
        let languagePicker = try #require(pickers.min { $0.midY < $1.midY })
        let themePicker = try #require(pickers.max { $0.midY < $1.midY })
        try #require(languagePicker.maxY < themePicker.minY)
        let picker = changeLanguage ? languagePicker : themePicker
        let menu = try await host.menu(at: CGPoint(x: picker.midX, y: picker.midY))
        let title = changeLanguage ? Language.english.displayName : AppTheme.dark.displayName
        let item = try #require(menu.item(withTitle: title))
        menu.performActionForItem(at: menu.index(of: item))
        try await host.waitForLayout { changeLanguage ? language.currentLanguage == .english : session.preferences.theme == .dark }
        #expect(session.preferences.language == (changeLanguage ? .english : .system))
        #expect(session.preferences.theme == (changeLanguage ? .system : .dark))
        #expect(appearances == (changeLanguage ? [] : [.darkAqua]))
    }

    @Test func toolbarTogglesSidebarWithoutChangingTab() async throws {
        configurePreferences()
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(ManagementPanelView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        try await host.waitForLayout { !host.view.descendants(of: NSSplitView.self).isEmpty }
        let split = try #require(host.view.descendants(of: NSSplitView.self).first)
        let sidebar = try #require(split.arrangedSubviews.first)
        let toolbar = try #require(host.panel.toolbar)
        let controls = toolbar.items.compactMap(\.view)
        let button = try #require(controls.first)
        try await host.waitForLayout {
            button.window === host.panel && !button.bounds.isEmpty && !split.isSubviewCollapsed(sidebar)
        }
        try host.click(button)
        try await host.waitForLayout { split.isSubviewCollapsed(sidebar) }
        try host.click(button)
        try await host.waitForLayout { !split.isSubviewCollapsed(sidebar) }
        #expect(model.activeTab == .images)
    }

    @Test func sidebarOpensLogsAndSettings() async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(ManagementPanelView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let bottom = host.view.isFlipped ? host.view.bounds.height : 0
        let offset: CGFloat = host.view.isFlipped ? -1 : 1
        try host.click(at: CGPoint(x: 50, y: bottom + 60 * offset))
        try await host.waitForLayout { model.selectedTab == .logs }
        try host.click(at: CGPoint(x: 50, y: bottom + 25 * offset))
        try await host.waitForLayout { model.selectedTab == .settings && host.view.descendants(of: NSSwitch.self).count == 3 }
        #expect(recorder.ids.isEmpty)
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
        let toggle = try #require(host.view.descendants(of: NSSwitch.self).last)
        func resetButtons() -> [NSButton] {
            let top = toggle.convert(toggle.bounds, to: host.view).maxY
            return host.view.descendants(of: NSButton.self).filter {
                !$0.bounds.isEmpty && $0.convert($0.bounds, to: host.view).minY > top
            }.sorted { $0.convert($0.bounds, to: host.view).midY < $1.convert($1.bounds, to: host.view).midY }
        }
        try await host.waitForLayout { resetButtons().count == 3 }
        let first = try #require(resetButtons().first)
        first.performClick(nil)
        try await host.waitForLayout { resetButtons().count == 2 }
        #expect(settings.binding(for: .toggleVisibility) == defaults.bindings.first { $0.action == .toggleVisibility })
        #expect(settings.binding(for: .toggleGhostMode).keyCode == 2)
        let resetAll = try #require(resetButtons().last)
        resetAll.performClick(nil)
        try await host.waitForLayout { !editor.display.hasNonDefaults }
        #expect(settings.buildConfig().bindings == defaults.bindings)
        #expect(recorder.ids.count == defaults.bindings.count * 2)
    }

    private func opacitySlider(in host: ManagementPanelTestHost, below snapFrame: CGRect) throws -> NSView {
        try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return !frame.isEmpty && frame.minY > snapFrame.maxY && frame.width > host.view.bounds.width / 3 && frame.width < host.view.bounds.midX
        })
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
        let opened = MockLoginItemService.settingsOpenCount
        try host.click(approval)
        try await host.waitForLayout { MockLoginItemService.settingsOpenCount == opened + 1 }
        #expect(!service.registerCalled && !service.unregisterCalled)
        switches[0].state = .off
        try #require(switches[0].sendAction(switches[0].action, to: switches[0].target))
        try await host.waitForLayout { service.unregisterCalled }
        switches[1].state = .on
        try #require(switches[1].sendAction(switches[1].action, to: switches[1].target))
        try await host.waitForLayout { defaults.bool(forKey: AppConstants.snapEnabledKey) }
        let slider = try opacitySlider(in: host, below: snapFrame)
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
