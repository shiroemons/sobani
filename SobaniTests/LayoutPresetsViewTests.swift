import AppKit
import Foundation
import SwiftUI
import Testing
@testable import Sobani

extension WindowSessionTests {
    @Test func missingDefaultImageDoesNotReplaceAnExistingLayoutOrCreateABlankWindow() throws {
        let unavailable = ImageManager(baseDirectory: directory) { nil }
        session.restoreWindowSession(images: unavailable)
        #expect(session.zOrderedWindows.isEmpty)
        let restored = AppDelegate.resolvedImage(named: "missing.png", in: unavailable)
        #expect(restored.displayName == AppConstants.defaultImageName)
        #expect(restored.image.size == .zero)
        let manager = session.presetManager
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        try #require(manager.savePreset(name: "Work", states: [state(id: 2)]))
        let previous = try #require(manager.loadPreset(named: "Work"))
        var alerts = 0
        session.presentAlert = { alert in
            #expect(alert.messageText == L("image.error.load_failed"))
            #expect(alert.informativeText.contains(L("image.default")))
            alerts += 1
            return .alertFirstButtonReturn
        }
        #expect(!session.createNewWindow(in: unavailable))
        session.createNewLayout(name: "Work", overwriteConfirmed: true, in: manager, images: unavailable)
        #expect(alerts == 2)
        #expect(manager.loadPresets() == [previous])
        #expect(session.zOrderedWindows.count == 1 && session.zOrderedWindows.first === window)
    }

    @Test func creatingALayoutLoadsTheDefaultOnceAndReusesItsDimensions() throws {
        var loads = 0
        let manager = ImageManager(baseDirectory: directory) {
            loads += 1
            return NSImage(size: CGSize(width: 120, height: 80))
        }
        session.createNewLayout(name: "Work", in: session.presetManager, images: manager)
        let window = try #require(session.zOrderedWindows.first)
        #expect(loads == 1)
        #expect(window.imageView.aspectRatio == 1.5)
        let saved = try #require(session.presetManager.loadPreset(named: "Work")?.states.first)
        #expect(saved.width == saved.height * 1.5)
    }

    @Test func confirmingOverwriteSavesTheCurrentArrangementWithoutReplacingWindows() throws {
        let manager = session.presetManager
        try #require(manager.savePreset(name: "Work", states: [state(id: 2)]))
        session.restoreWindows([state(id: 3), state(id: 4)], images: images)
        let original = session.zOrderedWindows
        var titles: [String] = []
        session.presentAlert = { alert in
            titles.append(alert.messageText)
            (alert.accessoryView as? NSTextField)?.stringValue = "Work"
            return .alertFirstButtonReturn
        }
        session.saveLayoutFromMenu()
        #expect(titles == [L("layout.save_title"), L("layout.overwrite_title")])
        #expect(manager.loadPreset(named: "Work")?.states.map(\.windowId) == [3, 4])
        #expect(session.zOrderedWindows.elementsEqual(original, by: { $0 === $1 }))
    }

    @Test("レイアウト一覧の保存と新規作成は確定後にだけ配置を変更する", arguments: [true, false])
    func saveOrCreateLayoutFromToolbar(create: Bool) async throws {
        session.restoreWindows([state(id: 10), state(id: 11)], images: images)
        let model = ManagementPanelViewModel(appDelegate: session)
        model.selectedTab = .layouts
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(LayoutPresetsView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let initial = session.zOrderedWindows
        let button = CGPoint(x: create ? 74 : 30, y: host.view.isFlipped ? 20 : host.view.bounds.height - 20)
        try host.click(at: button)
        try await host.enterPresetName("Home", initial: "", cancel: true)
        #expect(model.presetBrowser.presets.isEmpty)
        #expect(session.zOrderedWindows.elementsEqual(initial, by: { $0 === $1 }))
        try host.click(at: button)
        try await host.enterPresetName("  Home  ", initial: "")
        try await host.waitForLayout { model.presetBrowser.presets.count == 1 }
        let result = try #require(session.presetManager.loadPreset(named: "Home"))
        #expect(result.states.count == (create ? 1 : 2))
        #expect(session.zOrderedWindows.count == result.states.count)
        #expect(session.zOrderedWindows.elementsEqual(initial, by: { $0 === $1 }) == !create)
    }

    @Test("管理パネルで登録した画像はレイアウトメニューからも復元でき、空の配置では消えない")
    func panelAndPresetMenuUseTheSameImageLibrary() throws {
        let model = ManagementPanelViewModel(appDelegate: session)
        let name = try #require(model.imageManager.registerPNGData(createTestPNGData(), name: "sample"))
        #expect(images.registeredImageNames() == [name])
        var saved = state()
        saved.imageName = name
        try #require(session.presetManager.savePreset(name: "Photo", states: [saved]))
        let menu = NSMenu()
        session.updateLayoutMenu(menu, presets: session.presetManager.loadPresets())
        let item = try #require(menu.item(withTitle: "Photo"))
        menu.performActionForItem(at: menu.index(of: item))
        let window = try #require(session.zOrderedWindows.first)
        #expect(window.imageManager === images)
        #expect(window.displayName == name)
        session.applyLayout(LayoutPreset(name: "Empty", createdAt: Date(), states: []))
        #expect(session.zOrderedWindows.first === window)
    }

    @Test func presetActionsRejectNameConflictsAndReplacedRows() throws {
        typealias Sheet = LayoutPresetsView.NameSheet
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        let manager = model.presetManager
        let view = LayoutPresetsView(viewModel: model)
        var errors = 0
        session.presentAlert = { alert in
            #expect(alert.messageText == L("layout.operation_failed"))
            errors += 1
            return .alertFirstButtonReturn
        }
        try #require(manager.savePreset(name: "Empty", states: []))
        let empty = try #require(manager.loadPreset(named: "Empty"))
        let disabled = view.makePresetActionButtons(for: empty)
        #expect(!disabled.canApply)
        #expect(!disabled.canUpdate)
        disabled.onApply()
        #expect(errors == 0)

        Sheet.create.apply(name: "Work", to: model)
        model.setPanelVisible(true)
        defer { model.setPanelVisible(false) }
        let work = try #require(manager.loadPreset(named: "Work"))
        let actions = view.makePresetActionButtons(for: work)
        #expect(actions.canApply)
        #expect(actions.canUpdate)
        Sheet.save.apply(name: "Work", to: model)
        Sheet.rename(work).apply(name: "Empty", to: model)
        #expect(errors == 2)
        #expect(manager.loadPreset(named: "Empty") == empty)
        #expect(manager.loadPreset(named: "Work") == work)

        let window = try #require(session.zOrderedWindows.first)
        try #require(manager.savePreset(name: "Work", states: [state(id: 30)]))
        let replacement = try #require(manager.loadPreset(named: "Work"))
        actions.onApply()
        #expect(errors == 3)
        #expect(session.zOrderedWindows.first === window)
        #expect(manager.loadPreset(named: "Work") == replacement)
        #expect(model.presetBrowser.toast == nil)
    }

    @Test func sheetActionsUseTheMenuStoreAndCaptureOnlyConfirmedUpdates() throws {
        typealias Sheet = LayoutPresetsView.NameSheet
        let model = ManagementPanelViewModel(appDelegate: session, imageManager: images)
        let manager = session.presetManager
        #expect(model.presetManager === manager)
        let browser = model.presetBrowser
        #expect(Sheet.create.title == L("layout.create_title"))
        Sheet.create.apply(name: "Work", to: model)
        let window = try #require(session.zOrderedWindows.first)
        window.applyOpacity(0.5)
        #expect(Sheet.save.title == L("layout.save_title"))
        Sheet.save.apply(name: "Copy", to: model)
        let saved = try #require(manager.loadPreset(named: "Copy"))
        #expect(saved.states.first?.opacityLevel == 0.5)
        let rename = Sheet.rename(saved)
        #expect(rename.excludedName == saved.name)
        #expect(rename.title == L("layout.rename_title"))
        #expect(Set([Sheet.save.id, Sheet.create.id, rename.id]).count == 3)
        rename.apply(name: "Home", to: model)
        let home = try #require(manager.loadPreset(named: "Home"))
        #expect(home.id == saved.id)
        session.presentAlert = { _ in .alertSecondButtonReturn }
        let actions = LayoutPresetsView(viewModel: model).makePresetActionButtons(for: home)
        actions.onUpdate()
        #expect(browser.toast == nil)
        session.presentAlert = { _ in
            window.applyOpacity(0.7)
            return .alertFirstButtonReturn
        }
        actions.onUpdate()
        #expect(manager.loadPreset(named: "Home")?.states.first?.opacityLevel == 0.7)
        #expect(browser.toast == .success(String(format: L("layout.updated_message"), "Home")))
        actions.onApply()
        #expect(session.zOrderedWindows.first?.imageView.opacityLevel == 0.7)
        #expect(browser.toast == .success(String(format: L("layout.applied_message"), "Home")))
    }

    @Test func layoutMenuSavesRenamesUpdatesAppliesAndDeletes() throws {
        let manager = session.presetManager
        let menu = NSMenu()
        var input = "  Work  "
        var messages: [String] = []
        session.presentAlert = { alert in
            messages.append(alert.messageText)
            if let field = alert.accessoryView as? NSTextField {
                if alert.messageText == L("layout.rename_title") { #expect(field.stringValue == "Work") }
                field.stringValue = input
            }
            return .alertFirstButtonReturn
        }
        func perform(_ tag: MenuItemTag) throws {
            session.updateLayoutMenu(menu, presets: manager.loadPresets())
            let item = try #require(menu.item(withMenuTag: tag))
            try #require(item.isEnabled)
            if let submenu = item.submenu {
                session.updateStatusSubmenu(submenu)
                try #require(submenu.numberOfItems == 1)
                submenu.performActionForItem(at: 0)
            } else {
                menu.performActionForItem(at: menu.index(of: item))
            }
        }
        try perform(.createLayout)
        let window = try #require(session.zOrderedWindows.first)
        #expect(window.imageManager === images)
        let original = try #require(manager.loadPreset(named: "Work"))
        window.applyOpacity(0.4)
        try perform(.updateLayout)
        #expect(manager.loadPreset(named: "Work")?.states.first?.opacityLevel == 0.4)
        input = " Home "
        try perform(.renameLayout)
        #expect(manager.loadPreset(named: "Home")?.id == original.id)
        window.applyOpacity(1)
        session.updateLayoutMenu(menu, presets: manager.loadPresets())
        let saved = try #require(menu.item(withTitle: "Home"))
        menu.performActionForItem(at: menu.index(of: saved))
        #expect(session.zOrderedWindows.first?.imageView.opacityLevel == 0.4)
        try perform(.deleteLayout)
        #expect(manager.loadPresets().isEmpty)
        try perform(.saveLayout)
        #expect(manager.loadPreset(named: "Home")?.states.first?.opacityLevel == 0.4)
        #expect(messages == [
            L("layout.create_title"), L("layout.overwrite_title"), L("layout.rename_title"),
            L("layout.delete_confirm_title"), L("layout.save_title")
        ])
    }

    @Test func staleMenuCommandsCannotReplaceWindowsOrModifyANewPresetWithTheSameName() throws {
        let manager = session.presetManager
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        try #require(manager.savePreset(name: "Work", states: [state(id: 2)]))
        let selection = try #require(manager.loadPreset(named: "Work"))
        let item = NSMenuItem()
        item.representedObject = selection
        try #require(manager.savePreset(name: "Work", states: [state(id: 3)]))
        let replacement = try #require(manager.loadPreset(named: "Work"))
        var errors = 0
        session.presentAlert = { alert in
            if alert.messageText == L("layout.operation_failed") { errors += 1 }
            (alert.accessoryView as? NSTextField)?.stringValue = "New"
            return .alertFirstButtonReturn
        }
        session.applyLayoutFromMenu(item)
        #expect(session.zOrderedWindows.first === window)
        session.updateLayoutFromMenu(item)
        session.renameLayoutFromMenu(item)
        session.deleteLayoutFromMenu(item)
        #expect(errors == 4)
        #expect(manager.loadPresets() == [replacement])
    }

    @Test func saveAndCreatePreserveAnExistingPresetWhenNamesResolveToTheSameFile() throws {
        let manager = session.presetManager
        session.restoreWindows([state()], images: images)
        let window = try #require(session.zOrderedWindows.first)
        try #require(manager.savePreset(name: "Work/Home", states: [state(id: 2)]))
        let original = try #require(manager.loadPreset(named: "Work/Home"))
        var errors = 0
        session.presentAlert = { alert in
            if let field = alert.accessoryView as? NSTextField {
                field.stringValue = "Work:Home"
            } else {
                #expect(alert.messageText == L("layout.operation_failed"))
                errors += 1
            }
            return .alertFirstButtonReturn
        }
        session.saveLayoutFromMenu()
        session.createNewLayoutFromMenu()
        session.createNewLayout(name: original.name, in: manager, images: images)
        #expect(errors == 3)
        #expect(manager.loadPresets() == [original])
        #expect(session.zOrderedWindows.first === window)
    }

    @Test func closingLastWindowDuringSaveDoesNotWriteAnEmptyLayout() {
        session.restoreWindows([state()], images: images)
        var errors = 0
        session.presentAlert = { [weak session] alert in
            if let field = alert.accessoryView as? NSTextField {
                field.stringValue = "Work"
                session?.closeImageWindows { _ in true }
            } else {
                #expect(alert.messageText == L("layout.operation_failed"))
                errors += 1
            }
            return .alertFirstButtonReturn
        }
        session.saveLayoutFromMenu()
        #expect(errors == 1)
        #expect(session.zOrderedWindows.isEmpty)
        #expect(session.presetManager.loadPresets().isEmpty)
    }

    @Test func overwriteRejectsChangedContentsAndHonorsCancellation() throws {
        let manager = session.presetManager
        session.restoreWindows([state()], images: images)
        try #require(manager.savePreset(name: "Work", states: [state(id: 2)]))
        let original = try #require(manager.loadPreset(named: "Work"))
        let latest = [state(id: 3)]
        var errors = 0
        var cancel = true
        session.presentAlert = { alert in
            if let field = alert.accessoryView as? NSTextField {
                field.stringValue = "Work"
            } else if alert.messageText == L("layout.overwrite_title") {
                if cancel { return .alertSecondButtonReturn }
                #expect(manager.updatePreset(original, states: latest))
            } else {
                #expect(alert.messageText == L("layout.operation_failed"))
                errors += 1
            }
            return .alertFirstButtonReturn
        }
        session.saveLayoutFromMenu()
        #expect(manager.loadPresets() == [original])
        #expect(errors == 0)
        cancel = false
        session.saveLayoutFromMenu()
        #expect(manager.loadPresets().first?.states == latest)
        #expect(errors == 1)
        #expect(!manager.updatePreset(original, states: [state(id: 4)]))
        #expect(manager.loadPresets().first?.states == latest)
    }
}

private extension ManagementPanelTestHost {
    func enterPresetName(_ name: String, initial: String, cancel: Bool = false) async throws {
        try await waitForLayout { panel.attachedSheet != nil }
        let window = try #require(panel.attachedSheet)
        let sheet = try #require(window.contentView)
        sheet.layoutSubtreeIfNeeded()
        let field = try #require(sheet.descendants(of: NSTextField.self).first { $0.isEditable })
        #expect(field.stringValue == initial)
        try await waitForLayout { field.currentEditor() != nil }
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(name, replacementRange: editor.selectedRange())
        try await waitForLayout { field.stringValue == name }
        let key = cancel ? "\u{1b}" : "\r"
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: cancel ? AppConstants.escKeyCode : 36
        ))
        // 新規入力では空欄から有効な名前に変わり、確定ボタンの有効化は次の描画になる。
        try await waitForLayout { window.performKeyEquivalent(with: event) }
        try await waitForLayout { panel.attachedSheet == nil }
    }
}

extension LayoutPresetManagerTests {
    private func withPresetList(
        _ check: (ManagementPanelTestHost, LayoutPresetBrowser, NSTableView, [NSButton]) async throws -> Void
    ) async throws {
        let delegate = AppDelegate(presetManager: presetManager)
        let model = ManagementPanelViewModel(appDelegate: delegate, imageManager: ImageManager(baseDirectory: tempDirectory))
        try #require(presetManager.savePreset(name: "Work", states: [makeState()]))
        model.selectedTab = .layouts
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(LayoutPresetsView(viewModel: model).transaction { $0.disablesAnimations = true })
        defer {
            withExtendedLifetime(delegate) {
                model.setPanelVisible(false)
                host.panel.close()
            }
        }
        let table = try #require(host.view.descendants(of: NSTableView.self).first)
        let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
        host.view.layoutSubtreeIfNeeded()
        let buttons = row.descendants(of: NSButton.self)
        try #require(buttons.count == 4)
        try await check(host, model.presetBrowser, table, buttons)
    }

    @Test(arguments: [true, false])
    func presetListRenamesTheDisplayedRowOnlyAfterConfirmation(cancel: Bool) async throws {
        try await withPresetList { host, browser, _, buttons in
            let initial = try #require(browser.presets.first)
            buttons[2].performClick(nil)
            try await host.enterPresetName("  Home  ", initial: "Work", cancel: cancel)
            let result = try #require(browser.presets.first)
            #expect(result.name == (cancel ? "Work" : "Home"))
            #expect(result.id == initial.id)
            #expect(presetManager.loadPresets() == [result])
        }
    }

    @Test func openUpdatedPresetAndReturnToList() async throws {
        try await withPresetList { host, browser, table, _ in
            let initial = try #require(browser.presets.first)
            let screen = try #require(NSScreen.main).frame
            let state = makeState(originX: screen.minX, originY: screen.minY, width: screen.width, height: screen.height)
            try #require(presetManager.updatePreset(initial, states: [state]))
            try await host.waitForLayout { browser.presets.first?.states == [state] }
            let row = try #require(table.rowView(atRow: 0, makeIfNecessary: true))
            try host.click(at: row.convert(CGPoint(x: 30, y: row.bounds.midY), to: host.view))
            try await host.waitForLayout { browser.selected?.states == [state] }
            try await host.waitForLayout { table.window == nil }
            let map = try #require(host.view.descendants(of: DragBlockingView.self).first)
            #expect(map.mouseDownCanMoveWindow)
            let layout = MinimapLayout.calculate(
                in: map.bounds.size, states: browser.states, screenFrames: NSScreen.screens.map(\.frame)
            )
            let marker = layout.windowRect(for: try #require(browser.states.first))
            let point = CGPoint(x: marker.midX, y: map.isFlipped ? marker.midY : map.bounds.height - marker.midY)
            try host.click(at: map.convert(point, to: host.view))
            try await host.waitForLayout { browser.selectedIndex == 0 }
            try host.click(at: CGPoint(x: 40, y: host.view.isFlipped ? 20 : host.view.bounds.height - 20))
            try await host.waitForLayout { browser.selected == nil }
            #expect(browser.previews.isEmpty)
            #expect(browser.presets.first?.states == [state])
        }
    }

    @Test func deletingFromTheListCanBeCancelledAndUndone() async throws {
        try await withPresetList { host, browser, table, buttons in
            let original = try #require(browser.presets.first)
            let delete = buttons[3]
            delete.performClick(nil)
            try await host.pressConfirmationButton(L("management.cancel"))
            #expect(presetManager.loadPresets() == [original])
            delete.performClick(nil)
            try await host.pressConfirmationButton(L("layout.delete_button"))
            #expect(presetManager.loadPresets().isEmpty)
            #expect(browser.toast == .deleted(original))
            @MainActor func undoButton() -> NSView? {
                host.view.descendants(of: NSView.self).first {
                    let frame = $0.convert($0.bounds, to: host.view)
                    return frame.minY > host.view.bounds.midY && frame.maxY <= host.view.bounds.maxY
                        && !frame.isEmpty && frame.width < host.view.bounds.midX && frame.minX > host.view.bounds.midX
                }
            }
            try await host.waitForLayout { table.window == nil && undoButton() != nil }
            try host.click(#require(undoButton()))
            try await host.waitForLayout { browser.toast == nil }
            #expect(presetManager.loadPresets() == [original])
            #expect(browser.presets == [original])
        }
    }

    @Test func layoutDetailFollowsPresetAndImageNotificationsWhileVisible() async throws {
        let images = ImageManager(baseDirectory: tempDirectory)
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presetManager, imageManager: images)
        let data = try createTestPNGData()
        let name = try #require(images.registerPNGData(data, name: "test.png"))
        let front = makeState(imageName: name, rotationAngle: 90)
        try #require(presetManager.savePreset(name: "Work", states: [makeState(), front]))
        model.selectedTab = .layouts
        model.setPanelVisible(true)
        let host = ManagementPanelTestHost(LayoutPresetsView(viewModel: model))
        defer {
            model.setPanelVisible(false)
            host.panel.close()
        }
        let browser = model.presetBrowser
        let preset = try #require(browser.presets.first)
        try #require(images.removeRegisteredImage(named: name))
        host.view.layoutSubtreeIfNeeded()
        #expect(browser.selected == nil)
        browser.openPreset(preset)
        browser.selectWindow(0)
        host.view.layoutSubtreeIfNeeded()
        #expect(browser.states.first?.imageName == AppConstants.defaultImageName)
        let back = try #require(browser.previews.last?.image)
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        #expect(browser.selectedIndex == 0)
        #expect(browser.previews.last?.image === back)
        try #require(images.registerPNGData(data, name: name) == name)
        #expect(browser.previews.map(\.displayName) == [name, AppConstants.defaultImageName])
        #expect(browser.states.first?.rotationAngle == 90)
        #expect(browser.previews.last?.image === back)

        try #require(presetManager.renamePreset(preset, to: "Office"))
        let renamed = try #require(browser.selected)
        #expect(renamed.name == "Office")
        #expect(browser.selectedIndex == 0)
        try #require(images.removeRegisteredImage(named: name))
        #expect(browser.states.first?.imageName == AppConstants.defaultImageName)

        browser.showToast(.success(renamed.name))
        host.view.layoutSubtreeIfNeeded()
        model.setPanelVisible(false)
        try await host.waitForLayout { browser.toast == nil }
        try #require(presetManager.deletePreset(renamed) != nil)
        #expect(browser.selected == renamed)
        #expect(browser.previews.isEmpty)
        model.setPanelVisible(true)
        #expect(browser.presets.isEmpty)
        #expect(browser.selected == nil)
    }

    @Test func openingAnOldRowUsesUpdatedContentsAndIgnoresAReplacement() {
        let browser = LayoutPresetBrowser(images: ImageManager(baseDirectory: tempDirectory))
        let row = LayoutPreset(name: "Work", createdAt: Date(), states: [makeState()])
        let updated = LayoutPreset(id: row.id, name: row.name, createdAt: row.createdAt, states: [])
        browser.reload([updated])
        browser.openPreset(row)
        #expect(browser.selected == updated)
        let replacement = LayoutPreset(name: row.name, createdAt: row.createdAt, states: [])
        browser.reload([replacement])
        browser.openPreset(row)
        #expect(browser.selected == nil)
    }

    @Test func undoExpiresEvenWhenPreviewsHaveBeenReleased() {
        let expiry = Debouncer(delay: AppConstants.layoutUndoTimeoutSeconds)
        let browser = LayoutPresetBrowser(images: ImageManager(baseDirectory: tempDirectory), toastDebouncer: expiry)
        let deleted = LayoutPreset(name: "Work", createdAt: Date(), states: [makeState()])
        browser.showToast(.success("更新"))
        browser.showToast(.deleted(deleted))
        browser.releasePreviews()
        #expect(browser.toast == .deleted(deleted))
        expiry.flush()
        #expect(browser.toast == nil)
        browser.showToast(.success("保存"))
        browser.dismissToast()
        #expect(!expiry.isPending)
        #expect(browser.toast == nil)
    }

    @Test func deletionRemainsUndoableWhenPanelReopensWithoutKeepingPreviews() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presetManager)
        model.selectedTab = .layouts
        try #require(model.savePreset(name: "Work", states: [makeState()]))
        model.setPanelVisible(true)
        let browser = model.presetBrowser
        let preset = try #require(browser.presets.first)
        browser.select(preset)
        try #require(model.deletePreset(preset))
        #expect(!model.deletePreset(preset))
        model.setPanelVisible(false)
        #expect(browser.previews.isEmpty)
        model.setPanelVisible(true)
        #expect(browser.toast == .deleted(preset))
        #expect(browser.presets.isEmpty)
        #expect(model.restoreDeletedPreset(preset))
        #expect(browser.toast == nil)
        #expect(presetManager.loadPresets() == [preset])
        #expect(!model.restoreDeletedPreset(preset))
    }

    @Test func undoCannotReplaceAnotherPresetOrUseAnOldNotification() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presetManager)
        try #require(model.savePreset(name: "Work", states: [makeState()]))
        let preset = try #require(presetManager.loadPresets().first)
        try #require(model.deletePreset(preset))
        try #require(model.savePreset(name: "Work", states: [makeState(originX: 300)]))
        #expect(!model.restoreDeletedPreset(preset))
        #expect(presetManager.loadPresets().first?.states.first?.originX == 300)
        try #require(presetManager.deletePreset(named: "Work"))
        model.presetBrowser.showToast(.success("更新"))
        #expect(!model.restoreDeletedPreset(preset))
        #expect(presetManager.loadPresets().isEmpty)
    }

    @Test func layoutSelectionFollowsRenameAndReleasesPreviewsWhenHidden() throws {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(appDelegate: delegate, presetManager: presetManager)
        let browser = model.presetBrowser
        model.selectedTab = .layouts
        let windows = [makeState(originX: 10), makeState(originX: 40)]
        try #require(presetManager.savePreset(name: "Work", states: windows))
        model.setPanelVisible(true)
        let preset = try #require(browser.presets.first)
        browser.select(preset)
        browser.selectWindow(1)
        browser.selectWindow(-1)
        #expect(browser.selectedIndex == 1)
        let preview = try #require(browser.previews.first?.image)
        try #require(presetManager.renamePreset(preset, to: "Office"))
        browser.reload(presetManager.loadPresets())
        #expect(browser.selected?.name == "Office")
        #expect(browser.selectedIndex == 1)
        #expect(browser.previews.first?.image === preview)
        model.setPanelVisible(false)
        #expect(browser.previews.isEmpty)
        #expect(browser.states.isEmpty)
        model.setPanelVisible(true)
        #expect(browser.selectedIndex == 1)
        #expect(browser.previews.count == 2)
        let renamed = try #require(browser.selected)
        try #require(presetManager.updatePreset(renamed, states: [makeState()]))
        browser.reload(presetManager.loadPresets())
        #expect(browser.selectedIndex == nil)
        #expect(browser.states.count == 1)
        try #require(presetManager.deletePreset(renamed) != nil)
        browser.reload(presetManager.loadPresets())
        #expect(browser.selected == nil)
        #expect(browser.previews.isEmpty)
    }

    @Test func layoutResolvesScreenAndImageChangesFromSavedPositions() throws {
        let manager = ImageManager(baseDirectory: tempDirectory)
        let browser = LayoutPresetBrowser(images: manager)
        let data = try createTestPNGData()
        let name = try #require(manager.registerPNGData(data, name: "front.png"))
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 900)
        var front = makeState(imageName: name, originX: 100, rotationAngle: 90)
        front.displayAnchor = DisplayAnchor(displayUUID: "external", screenFrame: frame)
        browser.select(LayoutPreset(name: "Work", createdAt: Date(), states: [makeState(), front]))
        browser.selectWindow(0)
        let shifted = ScreenInfo(frame: frame.offsetBy(dx: 1200, dy: 0), displayID: 2, isMain: true, displayUUID: "external")
        browser.updateScreens([shifted])
        #expect(browser.states.first?.originX == 1300)
        #expect(browser.states.first?.rotationAngle == 90)
        let back = try #require(browser.previews.last?.image)
        try #require(manager.removeRegisteredImage(named: name))
        browser.refresh(.images([name]))
        #expect(browser.states.first?.imageName == AppConstants.defaultImageName)
        #expect(browser.states.first?.rotationAngle == 0)
        #expect(browser.previews.last?.image === back)
        try #require(manager.registerPNGData(data, name: name) == name)
        browser.refresh(.images([name]))
        #expect(browser.states.first?.rotationAngle == 90)
        #expect(browser.states.first?.originX == 1300)
        browser.updateScreens([ScreenInfo(frame: frame, displayID: 2, isMain: true, displayUUID: "external")])
        #expect(browser.states.first == front)
        #expect(browser.selectedIndex == 0)
    }

    @Test func missingImageReappearsWithDifferentCaseOnlyWhenTheVolumeResolvesIt() throws {
        let manager = ImageManager(baseDirectory: tempDirectory)
        let browser = LayoutPresetBrowser(images: manager)
        let data = try createTestPNGData()
        let saved = try #require(manager.registerPNGData(data, name: "Photo.png"))
        let original = makeState(imageName: saved, rotationAngle: 90)
        browser.select(LayoutPreset(name: "Work", createdAt: Date(), states: [original, original, makeState()]))
        browser.selectWindow(1)
        let unrelated = try #require(browser.previews.first?.image)
        try #require(manager.removeRegisteredImage(named: saved))
        browser.refresh(.images([saved]))
        try #require(browser.states.count == 3)
        #expect(browser.states[1].rotationAngle == 0)

        let replacement = try #require(manager.registerPNGData(data, name: "photo.png"))
        let resolves = manager.registeredFile(named: saved) != nil
        browser.refresh(.images([replacement]))
        for state in browser.states.dropFirst() {
            #expect(state.imageName == (resolves ? replacement : AppConstants.defaultImageName))
            #expect(state.rotationAngle == (resolves ? 90 : 0))
        }
        #expect(browser.selectedIndex == 1)
        #expect(browser.previews.first?.image === unrelated)
    }

    @Test func selectedWindowFollowsPresetReorderingOnlyWhileIdentifiable() {
        let delegate = AppDelegate()
        let model = ManagementPanelViewModel(
            appDelegate: delegate, presetManager: presetManager, imageManager: ImageManager(baseDirectory: tempDirectory)
        )
        let browser = model.presetBrowser
        let front = makeState(windowId: 8)
        let back = makeState(windowId: 3)
        let preset = LayoutPreset(name: "Work", createdAt: Date(), states: [back, front])
        func reload(_ windows: [WindowState]) {
            browser.reload([LayoutPreset(id: preset.id, name: preset.name, createdAt: preset.createdAt, states: windows)])
        }
        browser.reload([preset])
        browser.select(preset)
        let selection = LayoutPresetsView(viewModel: model).windowSelection(in: preset)
        selection.wrappedValue = 0
        #expect(selection.wrappedValue == 0)
        reload([front, back])
        selection.wrappedValue = 0
        #expect(browser.selectedIndex == 1)
        reload([front, back, front])
        #expect(browser.selectedIndex == nil)
        browser.selectWindow(0)
        reload([back, front])
        #expect(browser.selectedIndex == nil)
        browser.selectWindow(0)
        reload([back])
        #expect(browser.selectedIndex == nil)
    }
}

/// 管理パネルのプリセット名入力の検証を検証するテスト
@Suite struct PresetNameValidationTests {

    /// 空・空白のみの名前は空として扱われ、重複判定は行われないことを検証
    @Test(arguments: ["", "   ", "\n\t"])
    func blankNameIsEmpty(input: String) throws {
        var checkedNames: [String] = []
        let result = PresetNameValidation.validate(input) { name in
            checkedNames.append(name)
            return false
        }
        #expect(result == .empty)
        #expect(result.validName == nil)
        #expect(checkedNames.isEmpty)
    }

    /// 前後の空白を除いた名前で重複判定され、そのまま確定に使われることを検証
    @Test func nameIsTrimmedBeforeCheck() throws {
        var checkedNames: [String] = []
        let result = PresetNameValidation.validate("  Work  ") { name in
            checkedNames.append(name)
            return false
        }
        #expect(result == .valid("Work"))
        #expect(result.validName == "Work")
        #expect(checkedNames == ["Work"])
    }

    /// 既存の名前と重複する場合は確定できないことを検証
    @Test func duplicateNameIsRejected() throws {
        let result = PresetNameValidation.validate("Home") { $0 == "Home" }
        #expect(result == .duplicate)
        #expect(result.validName == nil)
    }
}

/// レイアウトプリセット一覧の件数表示の書式を検証するテスト
@Suite struct LayoutPresetItemsCountTests {
    @Test func missingBundleStillShowsTheItemCount() {
        #expect(LayoutPresetText.itemsCount(42, bundle: nil).contains("42"))
    }

    private func languageBundle(_ language: String) throws -> Bundle {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }

    /// 英語では単数・複数で語形が変わることを検証（システムの言語に関係なく "1 items" にならない）
    @Test func englishUsesPluralForms() throws {
        let bundle = try languageBundle("en")
        #expect(LayoutPresetText.itemsCount(1, bundle: bundle) == "1 item")
        #expect(LayoutPresetText.itemsCount(3, bundle: bundle) == "3 items")
    }

    /// 日本語では件数に「件」が付くことを検証
    @Test func japaneseUsesCounter() throws {
        let bundle = try languageBundle("ja")
        #expect(LayoutPresetText.itemsCount(1, bundle: bundle) == "1件")
        #expect(LayoutPresetText.itemsCount(2, bundle: bundle) == "2件")
    }
}
