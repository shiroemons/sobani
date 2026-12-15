import AppKit
import Combine
import Foundation
import ServiceManagement
import SwiftUI
import Testing
@testable import Sobani

@Suite @MainActor struct RegisteredImagePreviewTests {
    @Test func previewReloadsOnlyForNewSelectionOrChangedImage() {
        var hover = RegisteredImagePreviewState()
        var requests: [String] = []
        func load(_ name: String) -> NSImage? {
            requests.append(name)
            return NSImage(size: CGSize(width: 1, height: 1))
        }
        hover.update("A", isVisible: true, load: load)
        hover.update("B", isVisible: true, load: load)
        hover.update("A", isVisible: false, load: load)
        hover.update("B", isVisible: true, load: load)
        hover.refresh(changedNames: ["A"], load: load)
        #expect(hover.name == "B")
        #expect(requests == ["A", "B"])
        let previous = hover.preview
        hover.refresh(changedNames: ["B"], load: load)
        #expect(requests == ["A", "B", "B"])
        #expect(hover.preview !== previous)
        hover.clear()
        #expect(hover.name == nil)
        #expect(hover.preview == nil)
        hover.update("A", isVisible: true, load: load)
        hover.update("A", isVisible: false, load: load)
        #expect(hover.name == nil)
        #expect(hover.preview == nil)
        hover.refresh(changedNames: ["A"], load: load)
        #expect(requests == ["A", "B", "B", "A"])
    }
}

@Suite @MainActor struct ManagementPanelControllerTests {
    @Test func menuAndShortcutToggleTheSamePanel() throws {
        let delegate = AppDelegate()
        let menu = NSMenu()
        delegate.updateStatusMenu(menu)
        let item = try #require(menu.item(withMenuTag: .managementPanel))
        menu.performActionForItem(at: menu.index(of: item))
        let panel = try #require(NSApp.windows.first { window in
            let host = window.contentViewController as? NSHostingController<ManagementPanelView>
            return host?.rootView.viewModel.appDelegate === delegate
        })
        defer { panel.performClose(nil) }
        #expect(panel.isVisible)
        delegate.performKeyboardAction(.toggleManagement)
        #expect(!panel.isVisible)
        menu.performActionForItem(at: menu.index(of: item))
        #expect(panel.isVisible)
    }

    @Test func closingAndReopeningReusesPanelAndSelectedTab() throws {
        let delegate = AppDelegate()
        let controller = ManagementPanelController(appDelegate: delegate)
        defer { controller.close() }
        #expect(!controller.isVisible)
        controller.toggle()
        let panel = try #require(NSApp.windows.first { $0.delegate === controller } as? NSPanel)
        let host = try #require(panel.contentViewController as? NSHostingController<ManagementPanelView>)
        let model = host.rootView.viewModel
        #expect(controller.isVisible)
        #expect(model.isPanelVisible)
        #expect(model.presentingWindow === panel)
        #expect(model.selectedTab == .images)

        model.selectedTab = .settings
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.performClose(nil)
        #expect(!controller.isVisible)
        #expect(!model.isPanelVisible)
        controller.show()
        #expect(panel.isVisible)
        #expect(model.isPanelVisible)
        #expect(model.selectedTab == .settings)
        controller.toggle()
        #expect(!panel.isVisible)
    }
}

@Suite @MainActor struct WindowMinimapTests {
    @Test func minimapReusesEachWindowsRenderedImageAcrossReordering() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        let original = try DraggableImageViewImageReplacementTests.makeImage(width: 120, height: 80)
        let replacement = try DraggableImageViewImageReplacementTests.makeImage(width: 80, height: 120)
        let first = delegate.makeImageWindow(image: original, displayName: "same.png", windowId: 1)
        let second = delegate.makeImageWindow(image: replacement, displayName: "same.png", windowId: 2)
        defer {
            model.setPanelVisible(false)
            first.dismiss()
            second.dismiss()
        }
        try #require(first.imageView.applyCrop(CropRect(x: 0, y: 0, width: 0.5, height: 1)))
        delegate.zOrderedWindows = [first, second]
        model.setPanelVisible(true)
        let view = WindowManagementView(viewModel: model)
        let before = view.minimap
        #expect(before.imageAt(0) === first.imageView.image)
        #expect(before.imageAt(1) === replacement)
        before.onWindowTapped?(1)
        #expect(model.selectedWindowIds == [2])
        delegate.zOrderedWindows = [second, first]
        model.triggerRefresh()
        let after = view.minimap
        #expect(after.selectedIndices == [0])
        #expect(after.imageAt(0) === replacement)
        #expect(after.imageAt(1) === first.imageView.image)
        #expect(before.imageAt(0) === first.imageView.image)
        delegate.zOrderedWindows = [second]
        model.triggerRefresh()
        before.onWindowTapped?(0)
        #expect(model.selectedWindowIds == [2])
    }

}

@Suite @MainActor struct WindowDetailTests {
    @Test func opacitySliderOnlyChangesTheSelectionShownWhenEditingStarted() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 30, height: 30)
        let windows = (1...3).map { delegate.makeImageWindow(image: image, displayName: "a.png", windowId: $0) }
        delegate.zOrderedWindows = windows
        model.setPanelVisible(true)
        defer {
            model.setPanelVisible(false)
            windows.forEach { $0.dismiss() }
        }
        let detail = WindowDetailView(viewModel: model)
        #expect(detail.selectedWindows.first == nil)
        model.selectedWindowIds = [2]
        let single = detail.opacityBinding(detail.selectedWindows.opacity)
        single.wrappedValue = 0.5
        model.selectedWindowIds = [1, 2]
        let selection = detail.selectedWindows
        #expect(selection.count == 2)
        let bulk = detail.opacityBinding(selection.opacity)
        #expect(bulk.wrappedValue == 0.75)
        bulk.wrappedValue = 0.6
        single.wrappedValue = 0.8
        model.selectedWindowIds = [2, 3]
        bulk.wrappedValue = 0.2
        model.selectedWindowIds = []
        bulk.wrappedValue = 0.9
        model.selectedWindowIds = [1, 2]
        model.setPanelVisible(false)
        bulk.wrappedValue = 0.4
        #expect(windows.map { $0.imageView.opacityLevel } == [0.6, 0.6, 1])
    }
}

@Suite @MainActor struct ManagementPanelHostingTests {
    private func checkLayout<Content: View>(_ content: Content) {
        let host = NSHostingController(rootView: content)
        let size = CGSize(width: AppConstants.managementPanelWidth, height: AppConstants.managementPanelHeight)
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.layoutSubtreeIfNeeded()
        let measured = host.sizeThatFits(in: size)
        #expect(measured.width.isFinite && measured.width > 0)
        #expect(measured.height.isFinite && measured.height > 0)
        #expect(host.view.window == nil)
    }

    @Test(arguments: [0, 1])
    func croppedDetailPreservesRenderedImageAndSelection(quarterTurns: Int) throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 120, height: 80)
        let window = delegate.makeImageWindow(image: image, displayName: "crop.png", windowId: 1)
        defer {
            model.setPanelVisible(false)
            window.dismiss()
        }
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1, quarterTurns: quarterTurns)
        try #require(window.imageView.applyCrop(crop))
        let rendered = try #require(window.imageView.image)
        delegate.zOrderedWindows = [window]
        model.setPanelVisible(true)
        model.selectedWindowIds = [window.windowId]
        checkLayout(WindowDetailView(viewModel: model))
        #expect(model.windows.first?.thumbnail === rendered)
        #expect(model.windows.first?.originalImage === image)
        #expect(model.selectedWindowIds == [window.windowId])
    }

    @Test func windowManagementReflectsSelectionAndHiddenWindowOrder() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        checkLayout(WindowManagementView(viewModel: model))
        #expect(model.windows.isEmpty)

        // 非表示のまま並べ替え、再表示時に順序と選択が保たれることを確かめる。
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 20, height: 20)
        let windows = [1, 2, 3].map { id in
            delegate.makeImageWindow(image: image, displayName: "test-\(id).png", windowId: id)
        }
        defer { windows.forEach { $0.dismiss() } }
        delegate.zOrderedWindows = windows
        model.triggerRefresh()
        model.selectedWindowIds = [2]
        model.flipWindow(windowId: 2)
        model.changeOpacity(windowId: 2, opacity: 0.5)
        checkLayout(WindowManagementView(viewModel: model))
        #expect(model.selectedWindowIds == [2])
        #expect(model.windows.map(\.isFlippedHorizontally) == [false, true, false])
        #expect(windows[1].imageView.isFlippedHorizontally)
        #expect(model.windowStates.map(\.opacityLevel) == [1, 0.5, 1])

        let detail = WindowDetailView(viewModel: model)
        model.toggleGhostMode(windowId: 2)
        checkLayout(detail)
        let toggle = detail.customGhostEnabled(id: 2, enabled: false)
        #expect(!toggle.wrappedValue)
        toggle.wrappedValue = true
        checkLayout(detail)
        let slider = detail.customGhostAlpha(id: 2, alpha: windows[1].effectiveGhostAlpha)
        #expect(slider.wrappedValue == GhostModeSettings.globalAlpha)
        slider.wrappedValue = 0.3
        #expect(model.windows[1].customGhostAlpha == 0.3)
        toggle.wrappedValue = false
        slider.wrappedValue = 0.8
        #expect(windows[1].customGhostAlpha == nil)
        model.toggleGhostMode(windowId: 2)
        toggle.wrappedValue = true
        #expect(windows[1].customGhostAlpha == nil)

        model.selectedWindowIds = [1, 3]
        model.changeBulkOpacity(opacity: 0.7)
        checkLayout(WindowManagementView(viewModel: model))
        #expect(windows.map { $0.imageView.opacityLevel } == [0.7, 0.5, 0.7])
        #expect(model.windowStates.map(\.opacityLevel) == windows.map { $0.imageView.opacityLevel })
        let row = WindowListRow(windowInfo: model.windows[1], viewModel: model) {
            Issue.record("行の状態切り替えで削除が要求された")
        }
        row.toggleGhostMode()
        row.toggleVisibility()
        #expect(model.windows.map(\.isGhostMode) == [false, true, false])
        #expect(model.windows.map(\.isHidden) == [false, true, false])
        #expect(model.selectedWindowIds == [1, 3])
        model.hideAllWindows()
        try #require(windows.allSatisfy { $0.isHidden })
        model.moveWindows(from: IndexSet(integer: 0), to: 3, in: model.windows)
        checkLayout(WindowManagementView(viewModel: model))
        #expect(model.selectedWindowIds == [1, 3])
        #expect(model.visibleWindowCount == 0)
        #expect(model.windowStates.allSatisfy { $0.isHidden })
        #expect(model.windowStates.map(\.windowId) == [2, 3, 1])
        #expect(model.windows.map(\.windowId) == delegate.zOrderedWindows.map(\.windowId))
        #expect(windows.allSatisfy { !$0.window.isVisible })
        model.showAllWindows()
        #expect(model.visibleWindowCount == windows.count)
        #expect(model.selectedWindowIds == [1, 3])
        #expect(model.windowStates.map(\.windowId) == [2, 3, 1])
        #expect(windows.allSatisfy { $0.window.isVisible && !$0.isHidden })
    }

    @Test(arguments: [SMAppService.Status.notRegistered, .enabled, .requiresApproval])
    func displayingSettingsDoesNotChangeLoginOrLanguage(status: SMAppService.Status) throws {
        let suite = "settings-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(Language.english.rawValue, forKey: AppConstants.appLanguageKey)
        let language = LanguageManager(defaults: defaults, updatesSharedBundle: false)
        let service = MockLoginItemService(mockStatus: status)
        let delegate = AppDelegate(loginManager: LaunchAtLoginManager(service: service))
        delegate.preferences = AppPreferences(languageManager: language) { _ in Issue.record("外観が変更された") }
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        let settings = HotkeySettings(defaults: defaults)
        let recorder = CarbonHotkeyManagerTests.Recorder()
        var backend = recorder.backend
        let register = backend.register
        backend.register = { key, modifiers, id, output in
            let result = register(key, modifiers, id, &output)
            return recorder.ids.count == 1 ? -1 : result
        }
        let manager = CarbonHotkeyManager(backend: backend)
        let editor = HotkeyEditor(settings: settings, manager: manager)
        let view = SettingsView(viewModel: model, hotkeys: editor)
        #expect(service.statusReadCount == 0)
        let host = NSHostingController(rootView: view)
        let panel = NSPanel(contentViewController: host)
        model.presentingWindow = panel
        defer { panel.orderOut(nil) }
        panel.orderFront(nil)
        host.view.layoutSubtreeIfNeeded()
        let reads = service.statusReadCount
        #expect(reads > 0)
        #expect(language.currentLanguage == .english)
        #expect(recorder.ids.isEmpty)
        let duplicate = settings.binding(for: .toggleGhostMode)
        settings.setKeyCode(duplicate.keyCode, for: .toggleVisibility)
        defaults.set(Language.japanese.rawValue, forKey: AppConstants.appLanguageKey)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: NSPanel())
        #expect(service.statusReadCount == reads)
        #expect(!editor.display.hasDuplicates)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: panel)
        host.view.layoutSubtreeIfNeeded()
        #expect(service.statusReadCount > reads)
        #expect(editor.display.hasDuplicates && editor.display.hasNonDefaults)
        #expect(manager.failedActions == [.toggleVisibility])
        #expect(recorder.ids.count == settings.buildConfig().bindings.count)
        model.setPanelVisible(false)
        let hiddenReads = service.statusReadCount
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(service.statusReadCount == hiddenReads)
        #expect(!service.registerCalled)
        #expect(!service.unregisterCalled)
        #expect(language.currentLanguage == .japanese)
    }

    @Test func readOnlyTabContentCanBeLaidOutWithoutOpeningPanel() {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        for tab in [ManagementPanelViewModel.ManagementTab.registeredImages, .layouts, .logs] {
            model.selectedTab = tab
            checkLayout(ManagementPanelView(viewModel: model))
            #expect(model.activeTab == tab)
        }
        #expect(model.selectedRegisteredImageName == nil)
        #expect(model.selectedWindowIds.isEmpty)
        #expect(delegate.zOrderedWindows.isEmpty)
    }

    @Test func registeredImagesFollowSelectionUsageAndDeletion() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let images = ImageManager(baseDirectory: directory)
        let presets = LayoutPresetManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presets, imageManager: images)
        model.setPanelVisible(true)
        defer {
            model.setPanelVisible(false)
            delegate.teardownStatePersistenceObservers()
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        let picker = RegisteredImagePicker(viewModel: model, isPresented: Binding(get: { true }, set: { _ in
            Issue.record("表示だけで画像選択の表示状態が変更された")
        }))
        checkLayout(picker)
        checkLayout(RegisteredImagesView(viewModel: model))
        let data = try createTestPNGData()
        let name = try #require(images.registerPNGData(data, name: "test.png"))
        #expect(model.registeredImageNames == [name])
        checkLayout(picker)
        checkLayout(RegisteredImagesView(viewModel: model))

        model.selectedRegisteredImageName = name
        checkLayout(RegisteredImagesView(viewModel: model))
        #expect(model.windowCountUsingImage(named: name) == 0)
        model.addFromRegisteredImage(name: name)
        let window = try #require(model.windows.first)
        #expect(window.imageName == name)
        #expect(model.windowCountUsingImage(named: name) == 1)
        checkLayout(RegisteredImagesView(viewModel: model))
        checkLayout(WindowListRow(windowInfo: window, viewModel: model, onRequestDelete: {
            Issue.record("表示だけで削除処理が呼ばれた")
        }))
        let url = try #require(images.registeredImageURL(named: name))
        try #require(images.setCustomDefault(from: url))
        let fallback = try #require(images.defaultImage())
        try #require(presets.savePreset(name: "Work", states: model.windowStates))
        let confirmed = try #require(model.imageDeletion(named: name))
        #expect(confirmed.message == String(format: L("registered_images.delete_usage"), name, 1, 1))
        confirmed.perform(notifying: delegate)
        #expect(model.imageDeletion(named: name) == nil)
        #expect(model.registeredImageNames.isEmpty)
        #expect(model.selectedRegisteredImageName == nil)
        #expect(delegate.zOrderedWindows.first?.displayName == AppConstants.defaultImageName)
        #expect(delegate.zOrderedWindows.first?.imageView.image === fallback)
        #expect(model.registeredImagePreview(name: name) == nil)
    }

    @Test func savedLayoutListDetailAndNameSheetSupportLegacyWindows() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = LayoutPresetManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: manager)
        let states = [0.5, 1.0].map {
            WindowState(imageName: AppConstants.defaultImageName, originX: 20, originY: 20,
                        width: 100, height: 100, isFlippedHorizontally: false, opacityLevel: $0)
        }
        try #require(model.savePreset(name: "Work", states: states))
        model.selectedTab = .layouts
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        checkLayout(LayoutPresetsView(viewModel: model))
        let saved = try #require(model.presetBrowser.presets.first)
        model.presetBrowser.select(saved)
        model.presetBrowser.selectWindow(1)
        checkLayout(LayoutPresetsView(viewModel: model))
        #expect(model.presetBrowser.states.map(\.opacityLevel) == [1, 0.5])
        #expect(model.presetBrowser.selectedIndex == 1)
        model.presetBrowser.showToast(.success("保存"))
        checkLayout(LayoutPresetsView(viewModel: model))
        model.presetBrowser.showToast(.deleted(saved))
        checkLayout(LayoutPresetsView(viewModel: model))
        model.presetBrowser.dismissToast()
        for name in ["", "Work", "New"] {
            checkLayout(PresetNameSheetView(
                title: L("layout.save_title"), initialName: name, isNameTaken: { manager.presetExists(named: $0) },
                onApply: { _ in Issue.record("表示だけで保存処理が呼ばれた") }
            ))
        }
        #expect(manager.loadPresets() == [saved])
    }

    @Test func logDetailsIncludeWindowsOutsideTheScreenAndAllowLegacyIds() {
        let screen = PositionLogger.ScreenSnapshot(displayID: 1, originX: -800, originY: 0, width: 800, height: 600, isMain: true)
        let windows = [-500, 100].map { x in
            PositionLogger.WindowSnapshot(
                windowId: 0, originX: CGFloat(x), originY: 20, width: 100, height: 50,
                imageWidth: 50, imageHeight: 100, displayID: x < 0 ? 1 : nil
            )
        }
        let entry = PositionLogger.LogEntry(
            id: UUID(), timestamp: Date(), event: "restore", screens: [screen], windows: windows, context: ["source": "wake"]
        )
        checkLayout(PositionLogDetailView(entry: entry))
        #expect(entry.summary == "source=wake screens=1")
        let bounds = MinimapLayout.totalBounds(
            screenFrames: [CGRect(x: -800, y: 0, width: 800, height: 600)],
            windowFrames: windows.lazy.map(\.frame)
        )
        #expect(bounds == CGRect(x: -800, y: 0, width: 1000, height: 600))
    }

    @Test func layoutDetailsUseMatchingCropForEachLegacyWindow() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try DraggableImageViewImageReplacementTests.makeImage(width: 200, height: 100)
        let name = try #require(manager.registerImage(source, name: UUID().uuidString))
        defer { CroppedImageHelper.invalidateCache(forImageNamed: name) }
        let states = [0.5, 1.0].map { width in
            WindowState(
                imageName: name, originX: 0, originY: 0, width: 200 * width, height: 100,
                isFlippedHorizontally: false, cropRect: CropRect(x: 0, y: 0, width: width, height: 1),
                isGhostMode: true, customGhostAlpha: width == 1 ? nil : 0.4, isHidden: width == 1
            )
        }
        #expect(SFSymbolUtils.icon(AppConstants.ghostModeSymbol) != nil)
        #expect(SFSymbolUtils.icon(AppConstants.hiddenWindowSymbol) != nil)
        let previews = CroppedImageHelper.previews(for: states, maxPixelSize: 80, in: manager)
        #expect(previews.map(\.displayName) == [name, name])
        #expect(previews.map { $0.image?.size } == [CGSize(width: 80, height: 80), CGSize(width: 80, height: 40)])
        for index in states.indices {
            checkLayout(PresetDetailView(previews: previews, states: states, selectedIndex: index))
        }
        checkLayout(PresetDetailView(previews: previews, states: states, selectedIndex: nil))
    }
}

@Suite @MainActor struct ManagementPanelWindowOrderTests {
    @MainActor private final class Notifications {
        var registeredImageCounts: [Int] = []
        var windowCounts: [Int] = []
    }

    @Test func batchOperationsNotifyOnceAndKeepSuccessfulFilesInOrder() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = ImageManager(baseDirectory: directory)
        let first = directory.appendingPathComponent("a.png")
        let last = directory.appendingPathComponent("b.png")
        let missing = directory.appendingPathComponent("missing.png")
        let data = try createTestPNGData()
        try data.write(to: first)
        try data.write(to: last)
        let delegate = AppDelegate()
        delegate.createNewWindow()
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }

        let notifications = Notifications()
        let center = NotificationCenter.default
        var batches: [Set<String>] = []
        let images = manager.changedImageNames.sink { names in
            batches.append(names)
            notifications.registeredImageCounts.append(manager.registeredImageNames().count)
        }
        let windows = center.addObserver(
            forName: AppConstants.imageWindowListDidChange, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                notifications.windowCounts.append(delegate.zOrderedWindows.count)
            }
        }
        defer {
            images.cancel()
            center.removeObserver(windows)
        }

        let failures = delegate.registerImages(at: [first, missing, last], in: manager)
        #expect(failures == ["missing.png"])
        #expect(notifications.registeredImageCounts == [2])
        #expect(batches == [["a.png", "b.png"]])
        #expect(notifications.windowCounts == [3])
        try #require(model.windows.count == 3)
        #expect(model.windows.prefix(2).map(\.imageName) == ["b.png", "a.png"])
        let selected = Set(model.windows.prefix(2).map(\.windowId))
        model.selectedWindowIds = selected
        model.moveWindows(from: IndexSet(integer: 0), to: 0, in: model.windows)
        model.deleteWindows(windowIds: selected)
        #expect(model.selectedWindowIds.isEmpty)
        #expect(model.windows.count == 1)
        model.deleteWindows(windowIds: selected)
        #expect(delegate.registerImages(at: [missing], in: manager) == ["missing.png"])
        #expect(delegate.registerImages(at: [first, missing, last], createWindows: false, in: manager) == ["missing.png"])
        #expect(notifications.registeredImageCounts == [2, 4])
        #expect(batches.count == 2)
        #expect(batches.last == Set(manager.registeredImageNames()).subtracting(["a.png", "b.png"]))
        #expect(notifications.windowCounts == [3, 1])
    }

    @Test func listingWindowsDefersTransparencyChecksUntilDetailsNeedThem() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        var draws = 0
        let source = NSImage(size: CGSize(width: 80, height: 80), flipped: false) { _ in
            MainActor.assumeIsolated { draws += 1 }
            return true
        }
        let window = delegate.makeImageWindow(image: source, displayName: "empty.png", windowId: 1)
        delegate.zOrderedWindows = [window]
        defer {
            model.setPanelVisible(false)
            window.dismiss()
        }
        let before = draws
        model.setPanelVisible(true)
        model.changeOpacity(windowId: 1, opacity: 0.5)
        #expect(draws == before)
        #expect(!model.canRemoveBackground(windowId: 99))
        #expect(!model.canRemoveBackground(windowId: 1))
        #expect(draws > before)
        window.applyImage(try DraggableImageViewImageReplacementTests.makeImage(width: 80, height: 80))
        #expect(model.canRemoveBackground(windowId: 1))
        let transparent = try DraggableImageViewImageReplacementTests.makeImage(
            width: 80, height: 80, transparentRight: true
        )
        window.applyImage(transparent)
        #expect(!model.canRemoveBackground(windowId: 1))
        model.removeBackground(windowId: 1)
        #expect(!window.isRemovingBackground)
    }

    @Test func individualAndBulkEditsKeepPanelAndSavedStateInSync() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 50)
        let first = delegate.makeImageWindow(image: image, displayName: "a.png", windowId: 1)
        let second = delegate.makeImageWindow(image: image, displayName: "b.png", windowId: 2)
        delegate.zOrderedWindows = [first, second]
        defer {
            model.setPanelVisible(false)
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }
        model.setPanelVisible(true)
        model.changeBulkOpacity(opacity: 0.6)
        #expect(model.windows.map(\.opacityLevel) == [0.6, 0.6])
        model.toggleGhostMode(windowId: 1)
        model.selectedWindowIds = [1]
        model.setCustomGhostAlphaEnabled(windowId: 1, enabled: true)
        model.adjustCustomGhostAlpha(windowId: 1, alpha: 0.3)
        model.selectedWindowIds = [2]
        model.adjustCustomGhostAlpha(windowId: 1, alpha: 0.5)
        model.selectedWindowIds = [1]
        #expect(model.windows.map(\.isGhostMode) == [true, false])
        #expect(model.windows.first?.effectiveGhostAlpha == 0.3)
        let saved = try #require(model.captureCurrentWindowStates())
        #expect(saved.map(\.windowId) == [2, 1])
        #expect(saved.last?.customGhostAlpha == 0.3)
        model.setCustomGhostAlphaEnabled(windowId: 1, enabled: false)
        #expect(model.windows.first?.customGhostAlpha == nil)
        #expect(model.windows.first?.effectiveGhostAlpha == GhostModeSettings.globalAlpha)
        model.ghostAllWindows()
        #expect(model.windows.map(\.isGhostMode) == [true, true])
        model.unghostAllWindows()
        #expect(model.windows.map(\.isGhostMode) == [false, false])
        model.toggleHidden(windowId: 2)
        #expect(model.visibleWindowCount == 1)
        let deletion = try #require(model.requestDeletion(of: [1, 2]))
        #expect(deletion.title == String(format: L("management.delete_confirm_multi"), 2))
        #expect(delegate.zOrderedWindows.count == 2)
    }

    @Test func dragAndCenterKeepImageCoordinatesAndIgnoreClosedWindow() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 100, height: 50)
        let window = delegate.makeImageWindow(image: image, displayName: "a.png", windowId: 1)
        delegate.zOrderedWindows = [window]
        defer {
            model.setPanelVisible(false)
            window.dismiss()
        }
        model.setPanelVisible(true)
        let size = CGSize(width: 240, height: 120)
        window.setPositionAndSize(origin: .zero, size: size)
        let origin = CGPoint(x: 123.5, y: 132.5)
        model.moveWindowDuringDrag(windowId: 1, origin: origin)
        #expect(window.imageFrameInScreen.origin == origin)
        model.finishWindowDrag(windowId: 1, origin: origin)
        #expect(model.windowStates.first?.frame == CGRect(origin: origin, size: size))
        let release = CGPoint(x: 180, y: 190)
        model.finishWindowDrag(windowId: 1, origin: release)
        #expect(window.imageFrameInScreen.origin == release)
        #expect(model.windowStates.first?.frame == CGRect(origin: release, size: size))
        model.centerWindow(windowId: 1)
        #expect(model.windowStates.first?.frame == window.imageFrameInScreen)
        #expect(window.imageFrameInScreen.size == size)
        let state = model.windowStates
        model.resetDisplay(windowId: 99)
        model.openCropEditor(windowId: 99)
        model.openAdjustPanel(windowId: 99)
        model.duplicateWindow(windowId: 99)
        #expect(model.windowStates == state)
        #expect(!window.isEditingCrop)
        #expect(window.adjustmentPanelController == nil)
    }

    @Test func windowInfoUsesToleranceOnlyForDisplay() {
        func info(x: CGFloat) -> ManagementPanelViewModel.WindowInfo {
            ManagementPanelViewModel.WindowInfo(
                windowId: 1, displayName: "A", subtitle: "", isHidden: false, isGhostMode: false,
                opacityLevel: 1, thumbnail: nil, originalImage: nil, cropRect: nil, customGhostAlpha: nil,
                effectiveGhostAlpha: 0.5, isEditingCrop: false, isRemovingBackground: false,
                originX: x, originY: 0, width: 100, height: 100, imageName: "A",
                isFlippedHorizontally: false, rotationAngle: 0
            )
        }
        let start = info(x: 0)
        let middle = info(x: 0.006)
        let end = info(x: 0.012)
        #expect(start == info(x: 0))
        #expect(start != middle)
        #expect(middle != end)
        #expect(start != end)
        #expect(start.matchesForDisplay(middle))
        #expect(middle.matchesForDisplay(end))
        #expect(!start.matchesForDisplay(end))
    }

    @Test func hiddenPanelReleasesImagesAndRebuildsOnReopen() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        delegate.createNewWindow()
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        model.setPanelVisible(true)
        let first = try #require(model.windows.first?.windowId)
        model.selectedWindowIds = [first]
        #expect(model.windows.first?.thumbnail != nil)
        model.changeOpacity(windowId: first, opacity: 0.4)
        #expect(model.windows.first?.opacityLevel == 0.4)
        model.setPanelVisible(false)
        delegate.createNewWindow()
        model.changeOpacity(windowId: first, opacity: 0.8)
        #expect(model.windows.isEmpty)
        #expect(model.windowCountByImageName.isEmpty)
        model.setPanelVisible(true)
        #expect(model.windows.last?.opacityLevel == 0.8)
        #expect(model.selectedWindowIds == [first])
        #expect(model.windowCountUsingImage(named: AppConstants.defaultImageName) == 2)
        let closing = try #require(delegate.imageWindow(forWindowId: first))
        closing.closeThisWindow()
        #expect(!closing.window.isVisible)
        #expect(model.windows.count == 1)
        #expect(model.selectedWindowIds.isEmpty)
    }

    @Test func layoutAndPanelFollowVisibleWindowOrder() async throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.setPanelVisible(true)
        let states = [0.4, 0.6, 0.8].map { opacity in
            WindowState(
                imageName: AppConstants.defaultImageName, originX: 100, originY: 100,
                width: 100, height: 100, isFlippedHorizontally: false,
                opacityLevel: opacity, isHidden: opacity == 0.6
            )
        }
        let layout = LayoutPreset(name: "Test", createdAt: Date(), states: states)
        delegate.applyLayout(layout)
        defer {
            model.setPanelVisible(false)
            delegate.zOrderedWindows.forEach { $0.dismiss() }
        }

        func checkOrder(_ expected: [CGFloat]) throws {
            let windows = delegate.zOrderedWindows
            let numbers = try #require(NSWindow.windowNumbers(options: []))
            let visible = numbers.compactMap { number in
                windows.first { $0.window.windowNumber == number.intValue }?.imageView.opacityLevel
            }
            #expect(visible == expected)
            #expect(model.windowStates.filter { !$0.isHidden }.map(\.opacityLevel) == expected)
            #expect(model.windowStates.map(\.windowId) == delegate.captureCurrentWindowStates().reversed().map(\.windowId))
        }

        try checkOrder([0.8, 0.4])
        #expect(model.windowStates.map(\.opacityLevel) == layout.frontToBackStates.map(\.opacityLevel))
        let back = try #require(delegate.zOrderedWindows.last)
        delegate.moveWindowForward(back)
        try checkOrder([0.4, 0.8])
        // 表示状態の通知だけは間引かれる。パネルを手動更新せず、反映を待ってから実表示と照合する。
        func waitForVisibleCount(_ count: Int) async throws {
            for _ in 0..<100 {
                if model.visibleWindowCount == count { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(model.visibleWindowCount == count)
        }
        delegate.setWindowsHidden(true)
        try await waitForVisibleCount(0)
        try checkOrder([])
        delegate.setWindowsHidden(false)
        try await waitForVisibleCount(3)
        try checkOrder([0.4, 0.6, 0.8])
        model.moveWindows(from: IndexSet(integer: 0), to: 3, in: model.windows)
        try checkOrder([0.6, 0.8, 0.4])
    }
}

extension WindowSessionTests {
    @Test func deletionConfirmsOnlyLiveWindowsAndPreservesLaterAdditions() throws {
        session.restoreWindows([state(id: 1), state(id: 2)], images: images)
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        #expect(model.requestDeletion(of: []) == nil)
        #expect(model.requestDeletion(of: [1]) == nil)
        let remaining = try #require(session.zOrderedWindows.first)
        let deletion = try #require(model.requestDeletion(of: [2, 3]))
        #expect(deletion.windowIds == [2])
        #expect(deletion.title == String(format: L("management.delete_confirm_single"), remaining.localizedDisplayName))
        #expect(session.zOrderedWindows.map(\.windowId) == [2])

        let newWindow = session.makeImageWindow(
            image: try #require(remaining.imageView.sourceImage), displayName: "new", windowId: 3
        )
        newWindow.setHidden(true)
        session.addImageWindows([newWindow])
        model.deleteWindows(windowIds: deletion.windowIds)
        #expect(session.zOrderedWindows.map(\.windowId) == [3])
    }

    @Test func dragIgnoresStaleOrInvalidRows() {
        session.restoreWindows([state(id: 1), state(id: 2), state(id: 3)], images: images)
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        let rows = model.windows
        model.moveWindows(from: IndexSet(integer: 3), to: 0, in: rows)
        model.moveWindows(from: IndexSet(integer: 0), to: 4, in: rows)
        #expect(session.zOrderedWindows.map(\.windowId) == [3, 2, 1])
        model.moveWindows(from: IndexSet([0, 1]), to: 3, in: rows)
        #expect(session.zOrderedWindows.map(\.windowId) == [1, 3, 2])
        model.moveWindows(from: IndexSet(integer: 0), to: 3, in: rows)
        #expect(session.zOrderedWindows.map(\.windowId) == [1, 3, 2])
        model.deleteWindows(windowIds: [2])
        model.moveWindows(from: IndexSet(integer: 2), to: 0, in: rows)
        #expect(session.zOrderedWindows.map(\.windowId) == [1, 3])
    }
}

/// 管理パネルからの削除でアプリが終了するか（確認が必要か）の判定を検証するテスト
@Suite struct ManagementPanelDeletionTests {

    @Test @MainActor func duplicateSharesDisplayedPixelsButCanResetCropIndependently() throws {
        let delegate = AppDelegate()
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 120, height: 80)
        let original = delegate.makeImageWindow(
            image: image, displayName: "\(UUID().uuidString).png", windowId: delegate.issueWindowId()
        )
        delegate.zOrderedWindows = [original]
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        let crop = CropRect(x: 0, y: 0, width: 0.5, height: 1)
        try #require(original.imageView.applyCrop(crop))
        let rendered = try #require(original.imageView.image)
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.duplicateWindow(windowId: original.windowId)
        let copy = try #require(delegate.zOrderedWindows.first)
        try #require(copy !== original)
        #expect(copy.displayName == original.displayName)
        #expect(copy.imageView.originalImage === image)
        #expect(copy.imageView.image === rendered)
        #expect(copy.imageView.cropRect == crop)
        #expect(copy.imageView.aspectRatio == original.imageView.aspectRatio)

        model.resetDisplay(windowId: copy.windowId)
        #expect(copy.imageView.image === image)
        #expect(copy.imageView.savedCrop == nil)
        #expect(original.imageView.image === rendered)
        #expect(original.imageView.savedCrop == crop)
    }

    @Test @MainActor func duplicatePreservesEditsAndOnlyShowsCopy() throws {
        let delegate = AppDelegate()
        let state = WindowState(
            imageName: AppConstants.defaultImageName, originX: 100, originY: 100, width: 120, height: 160,
            isFlippedHorizontally: true, rotationAngle: 45, opacityLevel: 0.5, isHidden: true
        )
        delegate.applyLayout(LayoutPreset(name: "A", createdAt: Date(), states: [state]))
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }
        let original = try #require(delegate.zOrderedWindows.first)
        let model = ManagementPanelViewModel(appDelegate: delegate)
        model.duplicateWindow(windowId: original.windowId)
        let copy = try #require(delegate.zOrderedWindows.first)
        #expect(delegate.zOrderedWindows.count == 2)
        #expect(copy.windowId != original.windowId)
        #expect(original.isHidden && !copy.isHidden)
        #expect(copy.imageView.isFlippedHorizontally)
        #expect(copy.imageView.rotationAngle == 45)
        #expect(copy.imageView.opacityLevel == 0.5)
    }

    /// すべてのウィンドウを削除する場合のみ true になることを検証
    @Test func removesAllWindowsOnlyWhenEveryWindowIsDeleted() throws {
        let existing = [1, 2, 3]
        #expect(ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [1, 2, 3], existingIds: existing))
        #expect(ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [1, 2, 3, 99], existingIds: existing))
        #expect(!ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [1, 3], existingIds: existing))
        #expect(!ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [99], existingIds: existing))
    }

    /// 最後の1つを削除する場合は true、ウィンドウがない場合は false になることを検証
    @Test func lastWindowAndEmptyList() throws {
        #expect(ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [7], existingIds: [7]))
        #expect(!ManagementPanelViewModel.deletionRemovesAllWindows(deleting: [7], existingIds: []))
    }
}
