import AppKit
import Carbon.HIToolbox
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
    private lazy var model = SettingsWindowModel(appDelegate: session)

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
        session.preferences = AppPreferences(languageManager: language)
    }

    private func showSettings() -> ManagementPanelTestHost {
        configurePreferences()
        let view = SettingsView(viewModel: model, hotkeys: editor)
        return ManagementPanelTestHost(view, size: CGSize(width: 640, height: 1000))
    }

    private func toggle(
        _ key: String,
        in host: ManagementPanelTestHost,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> NSSwitch {
        var control: NSSwitch?
        try await host.waitForLayout(sourceLocation: sourceLocation) {
            control = host.view.descendants(of: NSSwitch.self).first { $0.accessibilityIdentifier() == key }
            return control != nil
        }
        return try #require(control, "スイッチが見つかりません \(key)", sourceLocation: sourceLocation)
    }

    @Test func switchesExposeTheirVisibleLabelsToAssistiveTechnology() async throws {
        let host = showSettings()
        defer { host.panel.close() }
        for key in ["management.launch_at_login", "management.snap_enabled", "management.hotkey_enabled"] {
            let control = try await toggle(key, in: host)
            #expect(control.accessibilityLabel() == L(key))
        }
        if #available(macOS 26, *) {
            let control = try await toggle("management.liquid_glass", in: host)
            #expect(control.accessibilityLabel() == L("management.liquid_glass"))
            #expect(control.accessibilityHelp() == L("management.liquid_glass_description"))
        }
    }

    @Test func clickingSwitchLabelChangesTheSameSetting() async throws {
        let host = showSettings()
        defer { host.panel.close() }
        let control = try await toggle("management.snap_enabled", in: host)
        let frame = control.convert(control.bounds, to: host.view)
        try host.click(at: CGPoint(x: 64, y: frame.midY))
        try await host.waitForLayout { control.state == .on && self.session.preferences.isSnapEnabled }
    }

    @Test func inputSourceChangeRefreshesLabelsWithoutRegisteringShortcuts() async throws {
        configurePreferences()
        let center = NotificationCenter()
        final class Layout {
            var label = "A"
        }
        let layout = Layout()
        let hotkeys = HotkeyEditor(settings: settings, manager: editor.manager) { _ in layout.label }
        let view = SettingsView(viewModel: model, hotkeys: hotkeys, inputSourceNotifications: center)
        let host = ManagementPanelTestHost(view)
        defer { host.panel.close() }
        try await host.waitForLayout { hotkeys.display.rows.first?.label == "A" }
        let original = hotkeys.display.rows.map(\.binding)
        layout.label = "Q"
        center.post(name: KeyCodeMapper.inputSourceDidChange, object: nil)
        try await host.waitForLayout { hotkeys.display.rows.first?.label == "Q" }
        #expect(hotkeys.display.matches(original))
        #expect(recorder.ids.isEmpty)
    }

    @Test func changingLanguageFromSettingsPreservesSystemAppearance() async throws {
        let language = LanguageManager(defaults: settings.defaults, updatesSharedBundle: false)
        let initialAppearance = NSApp.appearance
        session.preferences = AppPreferences(languageManager: language)
        session.hotkeyManager = editor.manager
        let host = ManagementPanelTestHost(SettingsView(viewModel: model), size: CGSize(width: 640, height: 1000))
        defer { host.panel.close() }
        host.panel.displayIfNeeded()
        let snap = try await toggle("management.snap_enabled", in: host)
        let next: NSSwitch
        if #available(macOS 26, *) {
            next = try await toggle("management.liquid_glass", in: host)
        } else {
            next = try await toggle("management.hotkey_enabled", in: host)
        }
        let nextFrame = next.convert(next.bounds, to: host.view)
        // Picker が AppKit のポップアップを使わない場合は、不透明度スライダーより下の操作領域を探す。
        let popups = host.view.descendants(of: NSPopUpButton.self)
        let controls: [NSView] = popups.isEmpty ? host.view.descendants(of: NSView.self) : popups
        let slider = try opacitySlider(in: host, below: snap.convert(snap.bounds, to: host.view))
        let sliderFrame = slider.convert(slider.bounds, to: host.view)
        let pickers = controls.map { $0.convert($0.bounds, to: host.view) }.filter {
            $0.minY > sliderFrame.maxY && $0.maxY < nextFrame.minY
                && $0.midX > host.view.bounds.midX && !$0.isEmpty
        }
        let picker = try #require(pickers.min { $0.midY < $1.midY })
        let menu = try await host.menu(at: CGPoint(x: picker.midX, y: picker.midY))
        let item = try #require(menu.item(withTitle: Language.english.displayName))
        menu.performActionForItem(at: menu.index(of: item))
        try await host.waitForLayout { language.currentLanguage == .english }
        #expect(session.preferences.language == .english)
        #expect(NSApp.appearance === initialAppearance)
    }

    @Test func toolbarTogglesSidebarWithoutChangingTab() async throws {
        configurePreferences()
        let model = ManagementPanelViewModel(appDelegate: session)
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
        let button = try #require(toolbar.items.first(where: \.isNavigational)?.view)
        try await host.waitForLayout {
            button.window === host.panel && !button.bounds.isEmpty && !split.isSubviewCollapsed(sidebar)
        }
        try host.click(button)
        try await host.waitForLayout { split.isSubviewCollapsed(sidebar) }
        try host.click(button)
        try await host.waitForLayout { !split.isSubviewCollapsed(sidebar) }
        #expect(model.activeTab == .images)
    }

    @Test func sidebarShowsSettingsInDetailPane() async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        let model = ManagementPanelViewModel(appDelegate: session)
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(ManagementPanelView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let tabs = ManagementPanelViewModel.ManagementTab.allCases
        var sidebar: NSTableView?
        try await host.waitForLayout {
            sidebar = host.view.descendants(of: NSTableView.self).first {
                $0.numberOfRows == tabs.count
            }
            return sidebar != nil
        }
        let list = try #require(sidebar)
        let logs = try #require(tabs.firstIndex(of: .logs))
        // NSTableView は環境によって mouseDown の中で次のイベントを待つため、行選択を直接送る。
        list.selectRowIndexes(IndexSet(integer: logs), byExtendingSelection: false)
        try await host.waitForLayout { model.selectedTab == .logs }
        let settings = try #require(tabs.firstIndex(of: .settings))
        try host.clickRow(settings, in: list)
        try await host.waitForLayout { host.panel.title == L("management.settings") }
        #expect(model.selectedTab == .settings)
        #expect(list.selectedRow == settings)
        let split = try #require(host.view.descendants(of: NSSplitView.self).first)
        let detail = try #require(split.arrangedSubviews.last)
        let snap = try await toggle("management.snap_enabled", in: host)
        #expect(detail.descendants(of: NSSwitch.self).contains(snap))
        #expect(!session.settingsPanel.isVisible)
        snap.state = .on
        try #require(snap.sendAction(snap.action, to: snap.target))
        try await host.waitForLayout { self.session.preferences.isSnapEnabled }
        list.selectRowIndexes(IndexSet(integer: logs), byExtendingSelection: false)
        try await host.waitForLayout { model.selectedTab == .logs && snap.window == nil }
        #expect(recorder.ids.isEmpty)
    }

    @Test func languageChangeUpdatesOnlyThePanelUsingThosePreferences() async throws {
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
        let expectedTitle = panelModel.activeTab.label
        try await ManagementPanelTestHost(panel: panel, view: host.view).waitForLayout { panel.title == expectedTitle }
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
        let host = ManagementPanelTestHost(SettingsView(viewModel: model), size: CGSize(width: 640, height: 1000))
        defer {
            host.panel.close()
            session.hotkeyManager.teardown()
        }
        let toggle = try await toggle("management.hotkey_enabled", in: host)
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
        defer { host.panel.close() }
        let toggle = try await toggle("management.hotkey_enabled", in: host)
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
        defer { host.panel.close() }
        let login = try await toggle("management.launch_at_login", in: host)
        let snap = try await toggle("management.snap_enabled", in: host)
        let loginFrame = login.convert(login.bounds, to: host.view)
        let snapFrame = snap.convert(snap.bounds, to: host.view)
        let approval = try #require(host.view.descendants(of: NSView.self).first {
            let frame = $0.convert($0.bounds, to: host.view)
            return !frame.isEmpty && frame.minY > loginFrame.maxY && frame.maxY < snapFrame.minY && frame.maxX < loginFrame.minX
        })
        let opened = MockLoginItemService.settingsOpenCount
        try host.click(approval)
        try await host.waitForLayout { MockLoginItemService.settingsOpenCount == opened + 1 }
        #expect(!service.registerCalled && !service.unregisterCalled)
        login.state = .off
        try #require(login.sendAction(login.action, to: login.target))
        try await host.waitForLayout { service.unregisterCalled }
        snap.state = .on
        try #require(snap.sendAction(snap.action, to: snap.target))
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

extension SettingsViewTests {
    @Test func imageContextMenuOpensSettingsInTheSameManagementPanel() async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        let window = session.makeImageWindow(
            image: NSImage(size: CGSize(width: 32, height: 32)),
            displayName: "sample.png",
            windowId: 1
        )
        defer { window.dismiss() }
        let menu = try #require(window.imageView.menu)
        window.menuNeedsUpdate(menu)
        let item = try #require(menu.item(withMenuTag: .settingsContext))
        let index = menu.index(of: item)
        let other = try #require(menu.item(withMenuTag: .otherSubmenu))
        let close = try #require(menu.item(withMenuTag: .close))
        #expect(menu.index(of: other) < index && index < menu.index(of: close))
        #expect(menu.item(at: index + 1)?.isSeparatorItem == true)
        #expect(item.title == L("menu.settings"))
        #expect(item.keyEquivalent == "," && item.keyEquivalentModifierMask == .command)
        item.title = "旧言語"
        window.menuNeedsUpdate(menu)
        #expect(item.title == L("menu.settings"))

        menu.performActionForItem(at: index)
        let editor = try #require(NSApp.windows.compactMap {
            $0.contentViewController as? NSHostingController<ManagementPanelView>
        }.first { $0.rootView.viewModel.appDelegate === session })
        let panel = try #require(editor.view.window as? NSPanel)
        defer { panel.performClose(nil) }
        let host = ManagementPanelTestHost(panel: panel, view: editor.view)
        let model = editor.rootView.viewModel
        try await host.waitForLayout { panel.isVisible && model.selectedTab == .settings }
        _ = try await toggle("management.snap_enabled", in: host)
        model.selectedTab = .logs
        try await host.waitForLayout { panel.title == L("management.logs") }
        menu.performActionForItem(at: index)
        try await host.waitForLayout { panel.isVisible && panel.title == L("management.settings") }
        #expect(!session.settingsPanel.isVisible)
    }

    @Test func statusMenuOpensOneSettingsWindowAndFollowsLanguage() async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        let menu = NSMenu()
        session.updateStatusMenu(menu)
        let item = try #require(menu.items.first { $0.action == #selector(AppDelegate.showSettings) })
        #expect(item.keyEquivalent == ",")
        #expect(item.keyEquivalentModifierMask == .command)
        #expect(menu.item(withMenuTag: .settingsSubmenu)?.hasSubmenu == true)
        menu.performActionForItem(at: menu.index(of: item))
        let panel = session.settingsPanel
        defer { panel.close() }
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        try await host.waitForLayout { panel.isVisible && panel.title == L("settings.title") }
        #expect(panel.standardWindowButton(.zoomButton)?.isEnabled != true)
        #expect(panel.standardWindowButton(.miniaturizeButton)?.isEnabled != true)
        panel.title = "変更前"
        let other = LanguageManager(defaults: settings.defaults, updatesSharedBundle: false)
        NotificationCenter.default.post(name: .languageDidChange, object: other)
        #expect(panel.title == "変更前")
        session.preferences.language = .english
        try await host.waitForLayout { panel.title == L("settings.title") }
        panel.setContentSize(NSSize(width: 480, height: 580))
        panel.performClose(nil)
        #expect(!panel.isVisible)
        session.showSettings()
        #expect(panel.isVisible && session.settingsPanel === panel)
        #expect(host.view.bounds.width == 480)
    }

    @Test func commandCommaShowsSettingsInPanelWithHiddenSidebar() async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        let controller = ManagementPanelController(appDelegate: session)
        controller.show()
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        try await host.waitForLayout { !host.view.descendants(of: NSSplitView.self).isEmpty }
        let split = try #require(host.view.descendants(of: NSSplitView.self).first)
        let sidebar = try #require(split.arrangedSubviews.first)
        let button = try #require(panel.toolbar?.items.first(where: \.isNavigational)?.view)
        try host.click(button)
        try await host.waitForLayout { split.isSubviewCollapsed(sidebar) }
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: ",", charactersIgnoringModifiers: ",",
            isARepeat: false, keyCode: UInt16(kVK_ANSI_Comma)
        ))
        try #require(panel.performKeyEquivalent(with: event))
        try await host.waitForLayout { panel.title == L("management.settings") }
        _ = try await toggle("management.launch_at_login", in: host)
        #expect(!session.settingsPanel.isVisible)
        #expect(split.isSubviewCollapsed(sidebar))
    }

    @Test(arguments: [420, 480, 560, 640, 780], [true, false])
    func settingsSwitchesStayAlignedAcrossWidths(width: Int, glass: Bool) async throws {
        configurePreferences()
        settings.defaults.set(glass, forKey: AppConstants.panelGlassEnabledKey)
        session.hotkeyManager = editor.manager
        session.showSettings()
        let panel = session.settingsPanel
        defer { panel.close() }
        panel.setContentSize(NSSize(width: width, height: 740))
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        let login = try await toggle("management.launch_at_login", in: host)
        let hotkeys = try await toggle("management.hotkey_enabled", in: host)
        let top = login.convert(login.bounds, to: host.view)
        let bottom = hotkeys.convert(hotkeys.bounds, to: host.view)
        #expect(host.view.bounds.width == CGFloat(width))
        #expect(host.view.bounds.contains(top) && host.view.bounds.contains(bottom))
        #expect(abs(top.maxX - bottom.maxX) < 1)
        #expect(top.midX > host.view.bounds.midX)
    }

    @Test(arguments: [true, false])
    func compactSettingsScrollBelowTitle(glass: Bool) async throws {
        configurePreferences()
        settings.defaults.set(glass, forKey: AppConstants.panelGlassEnabledKey)
        session.hotkeyManager = editor.manager
        session.showSettings()
        let panel = session.settingsPanel
        defer { panel.close() }
        panel.setContentSize(panel.contentMinSize)
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        try await host.waitForLayout {
            host.view.descendants(of: NSScrollView.self).first?.documentView != nil
        }
        let scroll = try #require(host.view.descendants(of: NSScrollView.self).first)
        let document = try #require(scroll.documentView)
        let end = document.bounds.maxY - scroll.contentSize.height
        try #require(end > 0)
        document.scroll(NSPoint(x: 0, y: end))
        try await host.waitForLayout { scroll.documentVisibleRect.minY > 0 }
        let viewport = scroll.convert(scroll.visibleRect, to: nil)
        #expect(viewport.height > 0)
        #expect(viewport.maxY <= panel.contentLayoutRect.maxY)
        #expect(viewport.minY >= panel.contentLayoutRect.minY)
    }
}

extension SettingsViewTests {
    private var permitsBackdrop: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    private func waitForBackdrop(in panel: NSPanel, active: Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let root = try #require(panel.contentView)
        let host = ManagementPanelTestHost(panel: panel, view: root)
        try await host.waitForLayout(sourceLocation: sourceLocation) {
            root.descendants(of: NSVisualEffectView.self).contains {
                $0.blendingMode == .behindWindow && $0.material == .underWindowBackground
            } == (active && permitsBackdrop)
        }
        let backdrop = try #require(root.subviews.first as? NSHostingView<AuxiliaryPanelBackground>)
        #expect(backdrop.frame == root.bounds, sourceLocation: sourceLocation)
    }

    @Test func settingsSwitchPreservesGuideAndAdjustmentFields() async throws {
        guard #available(macOS 26, *) else { return }
        let host = showSettings()
        defer { host.panel.close() }
        let control = try await toggle("management.liquid_glass", in: host)
        let guide = OnboardingWindowController(onboardingManager: OnboardingManager(defaults: settings.defaults), hotkeySettings: settings)
        guide.show()
        let page = try #require(guide.contentContainer)
        let window = try #require(page.window as? NSPanel)
        defer { window.close() }
        let next = try #require(page.subviews.compactMap { $0 as? NSButton }.first { $0.title == L("onboarding.button.next") })
        let image = NSImage(size: NSSize(width: 180, height: 90))
        let owner = ImageWindow(image: image)
        owner.delegate = session
        defer { owner.dismiss() }
        owner.showAdjustmentPanel()
        let field = try #require(owner.adjustmentPanelController?.wField)
        let adjustment = try #require(field.window as? NSPanel)
        let opacity = owner.imageView.opacityLevel
        field.stringValue = "235"
        for enabled in [true, false, true] {
            control.state = enabled ? .on : .off
            try #require(control.sendAction(control.action, to: control.target))
            try await waitForBackdrop(in: window, active: enabled)
            try await waitForBackdrop(in: adjustment, active: enabled)
            #expect(next.bezelStyle == (enabled && permitsBackdrop ? .glass : .rounded))
            #expect(page.frame.maxY <= window.contentLayoutRect.maxY)
            #expect(owner.adjustmentPanelController?.wField === field)
            #expect(field.stringValue == "235")
            #expect(owner.imageView.opacityLevel == opacity)
        }
        try #require(next.sendAction(next.action, to: next.target))
        #expect(next.superview == nil)
        #expect(page.subviews.compactMap { $0 as? NSButton }.contains { $0.bezelStyle == .glass } == permitsBackdrop)
    }

    @Test func glassChangesPreserveCropAndUndoHistory() async throws {
        guard #available(macOS 26, *) else { return }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 128)
        let owner = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        let crop = CropEditorPanelController(defaults: settings.defaults)
        crop.show(image: image, near: owner)
        defer { crop.close() }
        let panel = try #require(crop.panel)
        let canvas = try #require(crop.canvasView)
        let top = try #require(crop.topBarView)
        let pill = try #require(crop.pillContainers.first)
        let done = try #require(crop.donePillContainer)
        try await waitForBackdrop(in: panel, active: true)
        #expect(top.frame.maxY <= panel.contentLayoutRect.maxY)
        #expect(done.subviews.contains { $0 is NSGlassEffectView } == permitsBackdrop)
        crop.flipTapped()
        let edit = crop.currentCropRect
        #expect(edit != .full)
        for enabled in [false, true] {
            settings.defaults.set(enabled, forKey: AppConstants.panelGlassEnabledKey)
            try await waitForBackdrop(in: panel, active: enabled)
            #expect(pill.subviews.contains { $0 is NSGlassEffectView } == (enabled && permitsBackdrop))
            #expect(!done.subviews.contains { $0 is NSGlassEffectView })
            #expect(top.layer?.backgroundColor?.alpha == (enabled && permitsBackdrop ? 0 : 1))
            #expect(crop.toolbarView?.layer?.backgroundColor == top.layer?.backgroundColor)
            #expect(crop.originalImage === image)
            #expect(crop.canvasView === canvas)
            #expect(crop.currentCropRect == edit)
        }
        crop.undoTapped()
        #expect(crop.currentCropRect == .full)
        #expect(done.subviews.contains { $0 is NSGlassEffectView } == permitsBackdrop)
    }

    @Test func previewKeepsTheSameImageWhenGlassChanges() async throws {
        guard #available(macOS 26, *) else { return }
        let preview = ImagePreviewPanel(defaults: settings.defaults)
        let action = #selector(AppDelegate.addNewWindowFromMenu)
        let item = NSMenuItem(title: "", action: action, keyEquivalent: "")
        preview.showPreviewIfApplicable(for: item, registeredImageActions: [], defaultImageActions: [action])
        defer { preview.hide() }
        let level = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let panel = try #require(NSApp.windows.first { $0.isVisible && $0.level.rawValue == level + 1 && $0.ignoresMouseEvents } as? NSPanel)
        let previewView = try #require(panel.contentView?.subviews.compactMap { $0 as? NSImageView }.first)
        let image = try #require(previewView.image)
        let frame = previewView.frame
        for enabled in [true, false, true] {
            settings.defaults.set(enabled, forKey: AppConstants.panelGlassEnabledKey)
            try await waitForBackdrop(in: panel, active: enabled)
            #expect(previewView.image === image)
            #expect(previewView.frame == frame)
        }
    }

    @Test func cropGlassKeepsButtonsAndRestoresTheOriginalBackground() throws {
        guard #available(macOS 26, *) else { return }
        settings.defaults.set(false, forKey: AppConstants.panelGlassEnabledKey)
        let crop = CropEditorPanelController(defaults: settings.defaults)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 64, height: 128)
        let owner = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        crop.show(image: image, near: owner)
        defer { crop.close() }
        let pill = try #require(crop.pillContainers.first)
        let button = try #require(pill.subviews.compactMap { $0 as? NSButton }.first)
        crop.applyGlass(false)
        let original = try #require(pill.layer?.backgroundColor)
        crop.applyGlass(true)
        crop.applyGlass(true)
        let backgrounds = pill.subviews.compactMap { $0 as? NSGlassEffectView }
        #expect(backgrounds.count == 1)
        #expect(backgrounds.first?.frame == pill.bounds)
        #expect(pill.subviews.last === button)
        crop.applyGlass(false)
        #expect(backgrounds.first?.superview == nil)
        #expect(pill.layer?.backgroundColor == original)
        #expect(button.superview === pill)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func floatingMenuReportsTheRenderedStyleToAppKit(_ scheme: ColorScheme) async throws {
        guard #available(macOS 26, *) else { return }
        var changes: [Bool] = []
        let surface = AuxiliaryPanelSurface(kind: .menu, active: true) { changes.append($0) }
        let host = ManagementPanelTestHost(surface.environment(\.colorScheme, scheme))
        defer { host.panel.close() }
        try await host.waitForLayout { changes == [true] }
    }

    @Test func menuFollowsGlassAndHonorsAccessibilityOverrides() async throws {
        guard #available(macOS 26, *) else { return }
        #expect(!PanelGlass(enabled: true, reduceTransparency: true).showsBackdrop(contrast: .standard))
        #expect(!PanelGlass.active.showsBackdrop(contrast: .increased))
        var active: Bool?
        let view = AuxiliaryPanelBackground(defaults: settings.defaults, kind: .menu) { active = $0 }
        let host = ManagementPanelTestHost(view)
        defer { host.panel.close() }
        try await host.waitForLayout { active == permitsBackdrop }
        settings.defaults.set(false, forKey: AppConstants.panelGlassEnabledKey)
        try await host.waitForLayout { active == false }
        host.panel.appearance = NSAppearance(named: .darkAqua)
        settings.defaults.set(true, forKey: AppConstants.panelGlassEnabledKey)
        try await host.waitForLayout { active == permitsBackdrop }
    }
}

extension SettingsViewTests {
    @Test(arguments: [PanelGlass.active, .off, .suspended])
    func panelBackgroundOnlyBlendsBehindTheWindowWhenEnabled(_ glass: PanelGlass) async throws {
        let host = ManagementPanelTestHost(PanelBackground(glass: glass))
        defer { host.panel.close() }
        let shouldBlend = glass == .active && !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        try await host.waitForLayout {
            let backgrounds = host.view.descendants(of: NSVisualEffectView.self).filter {
                $0.blendingMode == .behindWindow && $0.material == .underWindowBackground
            }
            return backgrounds.count == (shouldBlend ? 1 : 0)
        }
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func panelSupportingTextHasEnoughContrast(_ scheme: ColorScheme) {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        // 標準マテリアルの相対輝度を明色で約 0.70、暗色で約 0.06 と想定する。
        let gray: Float = scheme == .light ? 0.855 : 0.27
        let background = Color.Resolved(red: gray, green: gray, blue: gray).linearRed
        let resolved = PanelPalette.supportingText.resolve(in: environment)
        // 実画面の描画に合わせ、sRGB で背景と合成してから相対輝度を求める。
        let alpha = resolved.opacity
        let text = Color.Resolved(
            red: resolved.red * alpha + gray * (1 - alpha),
            green: resolved.green * alpha + gray * (1 - alpha),
            blue: resolved.blue * alpha + gray * (1 - alpha)
        )
        let foreground = 0.2126 * text.linearRed + 0.7152 * text.linearGreen + 0.0722 * text.linearBlue
        let ratio = (max(foreground, background) + 0.05) / (min(foreground, background) + 0.05)
        #expect(ratio >= 7, "補助テキストのコントラストが不足しています")
    }

    @Test func glassToggleKeepsNativeTitleAndSelectedTab() async throws {
        guard #available(macOS 26, *) else { return }
        configurePreferences()
        session.hotkeyManager = editor.manager
        let controller = ManagementPanelController(appDelegate: session)
        controller.show()
        defer { controller.close() }
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let hosting = try #require(panel.contentViewController as? NSHostingController<ManagementPanelView>)
        let host = ManagementPanelTestHost(panel: panel, view: hosting.view)
        let viewModel = hosting.rootView.viewModel
        viewModel.selectedTab = .layouts
        session.showSettings()
        let window = session.settingsPanel
        defer { window.close() }
        let settingsHost = ManagementPanelTestHost(panel: window, view: try #require(window.contentView))
        let control = try await toggle("management.liquid_glass", in: settingsHost)
        try await host.waitForLayout { panel.title == viewModel.activeTab.label }
        #expect(panel.titleVisibility == .visible)
        control.state = .off
        try #require(control.sendAction(control.action, to: control.target))
        try await host.waitForLayout {
            settings.defaults.object(forKey: AppConstants.panelGlassEnabledKey) as? Bool == false
        }
        #expect(panel.titleVisibility == .visible)
        #expect(panel.title == viewModel.activeTab.label)
        #expect(viewModel.activeTab == .layouts)
        control.state = .on
        try #require(control.sendAction(control.action, to: control.target))
        try await host.waitForLayout { settings.defaults.bool(forKey: AppConstants.panelGlassEnabledKey) }
        #expect(panel.title == viewModel.activeTab.label)
        #expect(panel.titleVisibility == .visible)
        #expect(viewModel.activeTab == .layouts)
        viewModel.selectedTab = .logs
        try await host.waitForLayout { panel.title == viewModel.activeTab.label }
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua])
    func glassSelectionIsSavedPerPanel(_ appearance: NSAppearance.Name) async throws {
        configurePreferences()
        session.hotkeyManager = editor.manager
        session.showSettings()
        let panel = session.settingsPanel
        let host = ManagementPanelTestHost(panel: panel, view: try #require(panel.contentView))
        host.panel.appearance = NSAppearance(named: appearance)
        defer { host.panel.close() }
        let key = "management.liquid_glass"
        guard #available(macOS 26, *) else {
            _ = try await toggle("management.hotkey_enabled", in: host)
            #expect(!host.view.descendants(of: NSSwitch.self).contains { $0.accessibilityIdentifier() == key })
            return
        }
        let defaults = settings.defaults
        let storageKey = AppConstants.panelGlassEnabledKey
        let sharedBefore = UserDefaults.standard.object(forKey: storageKey) as? Bool
        let toggle = try await toggle(key, in: host)
        #expect(toggle.state == .on)
        let initialTitle = panel.title
        toggle.state = .off
        try #require(toggle.sendAction(toggle.action, to: toggle.target))
        try await host.waitForLayout { defaults.object(forKey: storageKey) as? Bool == false }
        #expect(panel.title == initialTitle)
        #expect(panel.isVisible)
        #expect(panel.appearance?.name == appearance)
        let reopened = ManagementPanelTestHost(SettingsView(viewModel: model))
        defer { reopened.panel.close() }
        let restored = try await self.toggle(key, in: reopened)
        #expect(restored.state == .off)
        restored.state = .on
        try #require(restored.sendAction(restored.action, to: restored.target))
        try await host.waitForLayout { toggle.state == .on && defaults.bool(forKey: storageKey) }
        #expect(UserDefaults.standard.object(forKey: storageKey) as? Bool == sharedBefore)
    }

    @Test func reducingTransparencyPausesGlassWithoutChangingSelection() async throws {
        guard #available(macOS 26, *) else {
            #expect(PanelGlass(enabled: true, reduceTransparency: false) == .off)
            return
        }
        configurePreferences()
        let paused = PanelGlass(enabled: true, reduceTransparency: true)
        #expect(paused == .suspended)
        #expect(PanelGlass(enabled: false, reduceTransparency: true) == .off)
        let host = ManagementPanelTestHost(
            SettingsView(viewModel: model).environment(\.panelGlass, paused)
        )
        defer { host.panel.close() }
        let toggle = try await toggle("management.liquid_glass", in: host)
        #expect(toggle.state == .on)
        #expect(toggle.accessibilityHelp() == L("management.liquid_glass_suspended"))
        let resumed = PanelGlass(enabled: toggle.state == .on, reduceTransparency: false)
        #expect(resumed == .active)
    }
}
