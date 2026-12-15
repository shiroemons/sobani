import AppKit
import ServiceManagement
import Testing
@testable import Sobani

@Suite("MenuStateUtils Tests")
struct MenuStateUtilsTests {

    // MARK: - hasRotation Tests

    @Test("hasRotation: 空配列")
    func hasRotationEmpty() {
        #expect(!MenuStateUtils.hasRotation(angles: []))
    }

    @Test("hasRotation: すべてゼロ")
    func hasRotationAllZero() {
        #expect(!MenuStateUtils.hasRotation(angles: [0, 0, 0]))
        #expect(!MenuStateUtils.hasRotation(angles: [359.999, 720, -.infinity, .nan]))
        #expect(!MenuStateUtils.isRotationResetEnabled(angle: -360.001))
    }

    @Test("hasRotation: tolerance以下")
    func hasRotationBelowTolerance() {
        #expect(!MenuStateUtils.hasRotation(angles: [0.005, -0.005]))
    }

    @Test("hasRotation: tolerance超え")
    func hasRotationAboveTolerance() {
        #expect(MenuStateUtils.hasRotation(angles: [0, 45.0, 0]))
    }

    @Test("hasRotation: 負の角度")
    func hasRotationNegative() {
        #expect(MenuStateUtils.hasRotation(angles: [-90.0]))
    }

    @Test("hasRotation: tolerance境界値（ちょうどtolerance）")
    func hasRotationExactTolerance() {
        #expect(!MenuStateUtils.hasRotation(angles: [AppConstants.floatingPointTolerance]))
    }

    @Test("hasRotation: tolerance境界値（わずかに超える）")
    func hasRotationSlightlyAboveTolerance() {
        #expect(MenuStateUtils.hasRotation(angles: [AppConstants.floatingPointTolerance + 0.001]))
    }

    // MARK: - hasNonDefaultOpacity Tests

    @Test("hasNonDefaultOpacity: 空配列")
    func hasNonDefaultOpacityEmpty() {
        #expect(!MenuStateUtils.hasNonDefaultOpacity(opacities: []))
    }

    @Test("hasNonDefaultOpacity: すべてデフォルト")
    func hasNonDefaultOpacityAllDefault() {
        #expect(!MenuStateUtils.hasNonDefaultOpacity(opacities: [1.0, 1.0, 1.0]))
    }

    @Test("hasNonDefaultOpacity: tolerance以下の差")
    func hasNonDefaultOpacityBelowTolerance() {
        #expect(!MenuStateUtils.hasNonDefaultOpacity(opacities: [0.995, 1.005]))
    }

    @Test("hasNonDefaultOpacity: 変更あり")
    func hasNonDefaultOpacityChanged() {
        #expect(MenuStateUtils.hasNonDefaultOpacity(opacities: [1.0, 0.5, 1.0]))
    }

    @Test("hasNonDefaultOpacity: 最小不透明度")
    func hasNonDefaultOpacityMin() {
        #expect(MenuStateUtils.hasNonDefaultOpacity(opacities: [0.1]))
    }

    // MARK: - isRotationResetEnabled Tests

    @Test("isRotationResetEnabled: ゼロ回転")
    func isRotationResetEnabledZero() {
        #expect(!MenuStateUtils.isRotationResetEnabled(angle: 0))
    }

    @Test("isRotationResetEnabled: 回転あり")
    func isRotationResetEnabledWithRotation() {
        #expect(MenuStateUtils.isRotationResetEnabled(angle: 45.0))
    }

    @Test("isRotationResetEnabled: tolerance以下")
    func isRotationResetEnabledBelowTolerance() {
        #expect(!MenuStateUtils.isRotationResetEnabled(angle: 0.005))
    }

    // MARK: - isOpacityResetEnabled Tests

    @Test("isOpacityResetEnabled: デフォルト不透明度")
    func isOpacityResetEnabledDefault() {
        #expect(!MenuStateUtils.isOpacityResetEnabled(opacity: 1.0))
    }

    @Test("isOpacityResetEnabled: 変更あり")
    func isOpacityResetEnabledChanged() {
        #expect(MenuStateUtils.isOpacityResetEnabled(opacity: 0.5))
    }

    @Test("isOpacityResetEnabled: tolerance以下の差")
    func isOpacityResetEnabledBelowTolerance() {
        #expect(!MenuStateUtils.isOpacityResetEnabled(opacity: 0.995))
    }

    // MARK: - isBulkResetEnabled Tests

    @Test("isBulkResetEnabled: 両方false")
    func isBulkResetEnabledBothFalse() {
        #expect(!MenuStateUtils.isBulkResetEnabled(hasRotation: false, hasOpacity: false))
    }

    @Test("isBulkResetEnabled: 回転のみ")
    func isBulkResetEnabledRotationOnly() {
        #expect(MenuStateUtils.isBulkResetEnabled(hasRotation: true, hasOpacity: false))
    }

    @Test("isBulkResetEnabled: 不透明度のみ")
    func isBulkResetEnabledOpacityOnly() {
        #expect(MenuStateUtils.isBulkResetEnabled(hasRotation: false, hasOpacity: true))
    }

    @Test("isBulkResetEnabled: 両方true")
    func isBulkResetEnabledBothTrue() {
        #expect(MenuStateUtils.isBulkResetEnabled(hasRotation: true, hasOpacity: true))
    }

    @Test("isBulkResetEnabled: ゴーストのみ")
    func isBulkResetEnabledGhostOnly() {
        #expect(
            MenuStateUtils.isBulkResetEnabled(hasRotation: false, hasOpacity: false, hasGhost: true)
        )
    }

    // MARK: - canMoveForward Tests

    @Test("canMoveForward: 先頭要素（移動不可）")
    func canMoveForwardAtFront() {
        #expect(!MenuStateUtils.canMoveForward(index: 0, canReorder: true))
    }

    @Test("canMoveForward: 中間要素（移動可）")
    func canMoveForwardMiddle() {
        #expect(MenuStateUtils.canMoveForward(index: 1, canReorder: true))
    }

    @Test("canMoveForward: 末尾要素（移動可）")
    func canMoveForwardAtBack() {
        #expect(MenuStateUtils.canMoveForward(index: 2, canReorder: true))
    }

    @Test("canMoveForward: 並び替え不可")
    func canMoveForwardCannotReorder() {
        #expect(!MenuStateUtils.canMoveForward(index: 1, canReorder: false))
    }

    // MARK: - canMoveBackward Tests

    @Test("canMoveBackward: 末尾要素（移動不可）")
    func canMoveBackwardAtBack() {
        #expect(!MenuStateUtils.canMoveBackward(index: 2, count: 3, canReorder: true))
    }

    @Test("canMoveBackward: 中間要素（移動可）")
    func canMoveBackwardMiddle() {
        #expect(MenuStateUtils.canMoveBackward(index: 1, count: 3, canReorder: true))
    }

    @Test("canMoveBackward: 先頭要素（移動可）")
    func canMoveBackwardAtFront() {
        #expect(MenuStateUtils.canMoveBackward(index: 0, count: 3, canReorder: true))
    }

    @Test("canMoveBackward: 並び替え不可")
    func canMoveBackwardCannotReorder() {
        #expect(!MenuStateUtils.canMoveBackward(index: 0, count: 3, canReorder: false))
    }

    // MARK: - canReorder Tests

    @Test("canReorder: ウィンドウ非表示")
    func canReorderHidden() {
        #expect(!MenuStateUtils.canReorder(areWindowsHidden: true, windowCount: 3))
    }

    @Test("canReorder: 1ウィンドウ")
    func canReorderSingleWindow() {
        #expect(!MenuStateUtils.canReorder(areWindowsHidden: false, windowCount: 1))
    }

    @Test("canReorder: 0ウィンドウ")
    func canReorderNoWindows() {
        #expect(!MenuStateUtils.canReorder(areWindowsHidden: false, windowCount: 0))
    }

    @Test("canReorder: 複数ウィンドウ表示中")
    func canReorderMultipleVisible() {
        #expect(MenuStateUtils.canReorder(areWindowsHidden: false, windowCount: 3))
    }

    @Test("canReorder: 2ウィンドウ（最小並び替え可能数）")
    func canReorderTwoWindows() {
        #expect(MenuStateUtils.canReorder(areWindowsHidden: false, windowCount: 2))
    }

    // MARK: - formatWindowCountText Tests

    @Test("formatWindowCountText: 非表示でない場合、showingFormatを使用")
    func formatWindowCountTextShowing() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 3,
            isHidden: false,
            showingFormat: "表示中: %@体",
            hiddenFormat: "非表示: %@体"
        )
        #expect(result == "表示中: 3体")
    }

    @Test("formatWindowCountText: 非表示の場合、hiddenFormatを使用")
    func formatWindowCountTextHidden() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 3,
            isHidden: true,
            showingFormat: "表示中: %@体",
            hiddenFormat: "非表示: %@体"
        )
        #expect(result == "非表示: 3体")
    }

    @Test("formatWindowCountText: count=0の場合")
    func formatWindowCountTextZero() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 0,
            isHidden: false,
            showingFormat: "表示中: %@体",
            hiddenFormat: "非表示: %@体"
        )
        #expect(result == "表示中: 0体")
    }

    @Test("formatWindowCountText: count=5の場合")
    func formatWindowCountTextFive() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 5,
            isHidden: false,
            showingFormat: "Showing: %@ windows",
            hiddenFormat: "Hidden: %@ windows"
        )
        #expect(result == "Showing: 5 windows")
    }

    @Test("formatWindowCountText: バッジ付き（ゴースト）")
    func formatWindowCountTextWithGhostBadge() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 5,
            isHidden: false,
            showingFormat: "表示中: %@体",
            hiddenFormat: "非表示: %@体",
            badges: [StatusBadge(value: 2, format: "👻%@")]
        )
        #expect(result == "表示中: 5体 👻2")
    }

    @Test("formatWindowCountText: 複数バッジ")
    func formatWindowCountTextWithMultipleBadges() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 5,
            isHidden: false,
            showingFormat: "表示中: %@体",
            hiddenFormat: "非表示: %@体",
            badges: [
                StatusBadge(value: 2, format: "👻%@"),
                StatusBadge(value: 1, format: "🙈%@")
            ]
        )
        #expect(result == "表示中: 5体 👻2 🙈1")
    }

    @Test("formatWindowCountText: バッジvalue=0はスキップ")
    func formatWindowCountTextBadgeZeroSkipped() {
        let result = MenuStateUtils.formatWindowCountText(
            count: 3,
            isHidden: false,
            showingFormat: "表示中: %@体",
            hiddenFormat: "非表示: %@体",
            badges: [StatusBadge(value: 0, format: "👻%@")]
        )
        #expect(result == "表示中: 3体")
    }

    @Test(
        "formatWindowCountText(hiddenFormat:): 非表示なら専用の書式を使い、文言を置換しない",
        arguments: [(false, "Showing: 3 (ghost 1)"), (true, "All hidden (3) (ghost 1)")]
    )
    func formatWindowCountTextWithHiddenFormat(isHidden: Bool, expected: String) {
        let result = MenuStateUtils.formatWindowCountText(
            count: 3,
            isHidden: isHidden,
            showingFormat: "Showing: %@",
            hiddenFormat: "All hidden (%@)",
            badges: [StatusBadge(value: 1, format: "(ghost %@)"), StatusBadge(value: 0, format: "(hidden %@)")]
        )
        #expect(result == expected)
    }

    // MARK: - buildWindowInfoText Tests

    @Test("buildWindowInfoText: 基本的なテキスト生成")
    func buildWindowInfoTextBasic() {
        let info = MenuStateUtils.buildWindowInfoText(
            index: 0,
            displayName: "character",
            windowId: 1,
            imageSize: (1920, 1080),
            screenName: "Built-in Display"
        )
        #expect(info.leftText == "1: character (#1)")
        #expect(info.rightText == "[\(FormatUtils.formatDimensions(width: 1920, height: 1080))] Built-in Display")
    }

    @Test("buildWindowInfoText: 異なるパラメータでの生成")
    func buildWindowInfoTextDifferent() {
        let info = MenuStateUtils.buildWindowInfoText(
            index: 2,
            displayName: "zundamon",
            windowId: 5,
            imageSize: (800, 600),
            screenName: "外部ディスプレイ"
        )
        #expect(info.leftText == "3: zundamon (#5)")
        #expect(info.rightText == "[\(FormatUtils.formatDimensions(width: 800, height: 600))] 外部ディスプレイ")
    }

    @Test("buildWindowInfoText: 特殊文字を含むdisplayName")
    func buildWindowInfoTextSpecialChars() {
        let info = MenuStateUtils.buildWindowInfoText(
            index: 0,
            displayName: "キャラ (2024)",
            windowId: 1,
            imageSize: (500, 500),
            screenName: "画面1"
        )
        #expect(info.leftText == "1: キャラ (2024) (#1)")
        #expect(info.rightText == "[\(FormatUtils.formatDimensions(width: 500, height: 500))] 画面1")
    }

    @Test("buildWindowInfoText: 大きなwindowId")
    func buildWindowInfoTextLargeId() {
        let info = MenuStateUtils.buildWindowInfoText(
            index: 99,
            displayName: "test",
            windowId: 9999,
            imageSize: (3840, 2160),
            screenName: "Monitor"
        )
        #expect(info.leftText == "100: test (#9999)")
        #expect(info.rightText == "[\(FormatUtils.formatDimensions(width: 3840, height: 2160))] Monitor")
    }

}

extension WindowSessionTests {
    @Test func statusMenuRestoresHiddenWindowsAndRejectsAnImageRemovedWhileOpen() throws {
        let menu = try #require(session.buildNewWindowMenuItem().submenu)
        let missing = "\(UUID().uuidString).png"
        session.updateNewWindowMenu(menu, imageNames: { [missing] })
        let add = try #require(menu.items.first { $0.action == #selector(AppDelegate.addNewWindowFromMenu) })
        menu.performActionForItem(at: menu.index(of: add))
        menu.performActionForItem(at: menu.index(of: add))
        let windows = session.zOrderedWindows
        try #require(windows.count == 2)
        #expect(windows.allSatisfy { $0.displayName == AppConstants.defaultImageName })
        #expect(windows[0].windowId != windows[1].windowId)

        var errors = 0
        session.presentAlert = { alert in
            #expect(alert.messageText == L("image.error.load_failed"))
            #expect(alert.informativeText.contains(missing))
            errors += 1
            return .alertFirstButtonReturn
        }
        let removed = try #require(menu.items.first { $0.representedObject as? String == missing })
        menu.performActionForItem(at: menu.index(of: removed))
        #expect(errors == 1)
        session.hideAllWindows()
        #expect(session.areWindowsHidden)
        let controls = NSMenu()
        session.updateStatusMenu(controls)
        let front = try #require(controls.items.first { $0.action == #selector(AppDelegate.bringAllToFront) })
        controls.performActionForItem(at: controls.index(of: front))
        #expect(windows.allSatisfy { !$0.isHidden && $0.window.isVisible })
        #expect(session.zOrderedWindows.map(\.windowId) == windows.map(\.windowId))
    }
}

@Suite @MainActor struct StatusBarMenuTests {
    @Test func unknownSubmenuPreservesExistingItems() {
        let root = NSMenu()
        let parent = root.addItem(withTitle: "extra", action: nil, keyEquivalent: "")
        parent.tag = Int.max
        let menu = NSMenu()
        parent.submenu = menu
        let item = menu.addItem(withTitle: "item", action: nil, keyEquivalent: "")
        AppDelegate().updateStatusSubmenu(menu)
        #expect(menu.items == [item])
    }

    @Test func windowActionsRecheckVisibilityAndPreserveOrderAfterDismissal() throws {
        let delegate = AppDelegate()
        let image = NSImage(size: NSSize(width: 100, height: 100))
        let windows = (1...3).map { delegate.makeImageWindow(image: image, displayName: "test", windowId: $0) }
        delegate.zOrderedWindows = windows
        defer { windows.forEach { $0.dismiss() } }
        let menu = NSMenu()
        let target = windows[1]
        delegate.updateWindowActions(menu, windowID: target.windowId)
        func perform(_ action: Selector) throws {
            let item = try #require(menu.items.first { $0.action == action })
            try #require(item.isEnabled)
            menu.performActionForItem(at: menu.index(of: item))
        }
        try perform(#selector(AppDelegate.moveWindowForwardByWindowId(_:)))
        #expect(delegate.zOrderedWindows.map(\.windowId) == [2, 1, 3])
        try perform(#selector(AppDelegate.moveWindowToBackByWindowId(_:)))
        #expect(delegate.zOrderedWindows.map(\.windowId) == [1, 3, 2])
        try perform(#selector(AppDelegate.moveWindowToFrontByWindowId(_:)))
        try perform(#selector(AppDelegate.moveWindowBackwardByWindowId(_:)))
        #expect(delegate.zOrderedWindows.map(\.windowId) == [1, 2, 3])
        target.setHidden(true)
        try perform(#selector(AppDelegate.moveWindowForwardByWindowId(_:)))
        try perform(#selector(AppDelegate.toggleFlipByWindowId(_:)))
        try perform(#selector(AppDelegate.showAdjustmentPanelByWindowId(_:)))
        #expect(delegate.zOrderedWindows.map(\.windowId) == [1, 2, 3])
        #expect(!target.imageView.isFlippedHorizontally)
        #expect(target.adjustmentPanelController == nil)
        try perform(#selector(AppDelegate.closeWindowByWindowId(_:)))
        try perform(#selector(AppDelegate.moveWindowToBackByWindowId(_:)))
        #expect(delegate.zOrderedWindows.map(\.windowId) == [1, 3])
    }

    @Test func statusMenuDefersSubmenusAndRefreshesWindowList() throws {
        let delegate = AppDelegate()
        delegate.setupStatusBar()
        let item = try #require(delegate.statusItem)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let root = try #require(item.menu)
        #expect(root.delegate === delegate)
        #expect(!root.autoenablesItems)
        root.delegate?.menuNeedsUpdate?(root)
        let empty = try #require(root.item(withMenuTag: .showCount))
        #expect(!empty.isEnabled && !empty.hasSubmenu)
        let image = NSImage(size: NSSize(width: 100, height: 100))
        let first = delegate.makeImageWindow(image: image, displayName: "a", windowId: 1)
        let second = delegate.makeImageWindow(image: image, displayName: "b", windowId: 2)
        defer {
            first.dismiss()
            second.dismiss()
            delegate.teardownStatePersistenceObservers()
        }
        first.setHidden(true)
        second.setGhostMode(true)
        delegate.zOrderedWindows = [first, second]
        root.delegate?.menuNeedsUpdate?(root)
        for tag in [MenuItemTag.showCount, .layoutSubmenu, .settingsSubmenu] {
            let submenu = try #require(root.item(withMenuTag: tag)?.submenu)
            #expect(submenu.delegate === delegate)
            #expect(submenu.items.isEmpty)
        }
        let list = try #require(root.item(withMenuTag: .showCount)?.submenu)
        list.delegate?.menuNeedsUpdate?(list)
        #expect(list.items.compactMap { $0.representedObject as? Int } == [1, 2])
        #expect(list.items.first?.image != nil)
        #expect(list.items.last?.image != nil)
        let actions = try #require(list.items.last?.submenu)
        actions.delegate?.menuNeedsUpdate?(actions)
        let controls = actions.items.compactMap(\.view).flatMap(\.subviews)
        #expect(controls.contains { $0.accessibilityLabel() == L("management.ghost_custom_opacity") })
        second.setGhostMode(false)
        let border = try #require(second.window.contentView?.layer)
        delegate.menu(list, willHighlight: list.items.last)
        #expect(delegate.lastHighlightedWindow === second)
        #expect(border.borderWidth > 0)
        delegate.menu(list, willHighlight: nil)
        #expect(delegate.lastHighlightedWindow === second)
        delegate.menu(list, willHighlight: list.items.first)
        #expect(delegate.lastHighlightedWindow === first)
        #expect(border.borderWidth == 0)
        delegate.zOrderedWindows = [second]
        list.delegate?.menuNeedsUpdate?(list)
        #expect(list.items.compactMap { $0.representedObject as? Int } == [2])
        #expect(root.item(withMenuTag: .settingsSubmenu)?.submenu?.items.isEmpty == true)
        #expect(root.item(withMenuTag: .layoutSubmenu)?.submenu?.items.isEmpty == true)
        delegate.menuDidClose(list)
        #expect(delegate.lastHighlightedWindow == nil)
        #expect(first.window.contentView?.layer?.borderWidth == 0)
        #expect(!delegate.statusMenuCleanup.isPending)
        delegate.menuDidClose(root)
        #expect(!root.items.isEmpty)
        root.delegate?.menuNeedsUpdate?(root)
        delegate.statusMenuCleanup.flush()
        #expect(root.item(withMenuTag: .showCount) != nil)
        delegate.menuDidClose(root)
        delegate.statusMenuCleanup.flush()
        #expect(root.items.isEmpty)
        root.delegate?.menuNeedsUpdate?(root)
        #expect(root.item(withMenuTag: .showCount) != nil)
    }

    @Test func layoutMenuRefreshesTargetsAndEnabledState() throws {
        let delegate = AppDelegate()
        let menu = NSMenu()
        let empty = LayoutPreset(name: "空", createdAt: Date(), states: [])
        let state = WindowState(
            imageName: "a", originX: 0, originY: 0, width: 100, height: 100, isFlippedHorizontally: false
        )
        let saved = LayoutPreset(name: "作業用", createdAt: Date(), states: [state])
        delegate.updateLayoutMenu(menu, presets: [empty, saved])
        menu.update()
        #expect(menu.item(withMenuTag: .saveLayout)?.isEnabled == false)
        #expect(menu.item(withMenuTag: .updateLayout)?.isEnabled == false)
        let items = menu.items.filter { $0.representedObject is LayoutPreset }
        #expect(items.map(\.isEnabled) == [false, true])
        let window = ImageWindow(image: NSImage(size: state.frame.size))
        defer { window.dismiss() }
        delegate.zOrderedWindows = [window]
        delegate.updateLayoutMenu(menu, presets: [saved])
        #expect(menu.item(withMenuTag: .saveLayout)?.isEnabled == true)
        #expect(menu.item(withMenuTag: .updateLayout)?.isEnabled == true)
        let actions: [MenuItemTag: Selector] = [
            .updateLayout: #selector(AppDelegate.updateLayoutFromMenu(_:)),
            .renameLayout: #selector(AppDelegate.renameLayoutFromMenu(_:)),
            .deleteLayout: #selector(AppDelegate.deleteLayoutFromMenu(_:))
        ]
        for (tag, action) in actions {
            let submenu = try #require(menu.item(withMenuTag: tag)?.submenu)
            #expect(submenu.items.isEmpty)
            submenu.delegate?.menuNeedsUpdate?(submenu)
            submenu.delegate?.menuNeedsUpdate?(submenu)
            #expect(submenu.items.map(\.action) == [action])
            #expect(submenu.items.compactMap { $0.representedObject as? LayoutPreset } == [saved])
        }
        delegate.updateLayoutMenu(menu, presets: [])
        #expect(menu.items.map(\.tag) == [MenuItemTag.saveLayout.rawValue, MenuItemTag.createLayout.rawValue])
    }

}

@Suite @MainActor struct StatusBarSettingsTests {
    @Test func reopeningSettingsKeepsCurrentLanguageAndTheme() throws {
        let login = LaunchAtLoginManager(service: MockLoginItemService(mockStatus: .notRegistered))
        let delegate = AppDelegate(loginManager: login)
        let root = NSMenu()
        delegate.updateStatusMenu(root)
        let settings = try #require(root.item(withMenuTag: .settingsSubmenu)?.submenu)
        settings.delegate?.menuNeedsUpdate?(settings)
        let choices = settings.items.flatMap { $0.submenu?.items ?? [] }.filter { $0.state == .on }
        let language = LanguageManager.shared.currentLanguage
        let theme = delegate.preferences.theme
        let selectedLanguage = try #require(choices.first { $0.action == #selector(AppDelegate.changeLanguage(_:)) })
        let selectedTheme = try #require(choices.first { $0.action == #selector(AppDelegate.changeTheme(_:)) })
        try #require(selectedLanguage.representedObject as? String == language.rawValue)
        try #require(selectedTheme.representedObject as? String == theme.rawValue)
        delegate.changeLanguage(selectedLanguage)
        delegate.changeTheme(selectedTheme)
        #expect(LanguageManager.shared.currentLanguage == language)
        #expect(delegate.preferences.theme == theme)
    }

    @Test func settingsMenuRefreshesLanguageWithoutDuplicatingSliders() throws {
        let loginManager = LaunchAtLoginManager(service: MockLoginItemService(mockStatus: .notRegistered))
        let delegate = AppDelegate(loginManager: loginManager)
        let menu = NSMenu()
        let theme = delegate.preferences.theme
        for language in Language.allCases {
            delegate.updateSettingsMenu(menu, language: language)
            let sliders = menu.items.filter { $0.tag == MenuItemTag.ghostModeAlphaSlider.rawValue }
            #expect(sliders.count == 1)
            #expect(sliders.first?.view != nil)
            let subitems = menu.items.flatMap { $0.submenu?.items ?? [] }
            let choices = subitems
                .filter { $0.action == #selector(AppDelegate.changeLanguage(_:)) && $0.state == .on }
            #expect(choices.compactMap { $0.representedObject as? String } == [language.rawValue])
            let themes = subitems.filter { $0.action == #selector(AppDelegate.changeTheme(_:)) }
            let themeNames = themes.compactMap { $0.representedObject as? String }
            let selectedThemes = themes.filter { $0.state == .on }
                .compactMap { $0.representedObject as? String }
            #expect(themeNames == AppTheme.allCases.map(\.rawValue))
            #expect(selectedThemes == [theme.rawValue])
        }
        let snap = try #require(menu.items.first { $0.action == #selector(AppDelegate.toggleWindowSnap(_:)) })
        let current = delegate.preferences.isSnapEnabled
        snap.state = current ? .off : .on
        menu.performActionForItem(at: menu.index(of: snap))
        #expect(snap.state == (current ? .on : .off))
        #expect(delegate.preferences.isSnapEnabled == current)
    }

    @Test func defaultImageChangesOnlyUpdateWindowsShowingTheDefault() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try #require(manager.defaultImage())
        let custom = try DraggableImageViewImageReplacementTests.makeImage(width: 180, height: 90)
        let name = try #require(manager.registerImage(custom, name: "custom"))
        let url = try #require(manager.registeredImageURL(named: name))
        let delegate = AppDelegate(imageManager: manager)
        let visible = ImageWindow(image: original)
        let hidden = ImageWindow(image: original)
        let registered = ImageWindow(image: custom)
        registered.displayName = name
        hidden.setHidden(true)
        delegate.zOrderedWindows = [visible, hidden, registered]
        defer { delegate.zOrderedWindows.forEach { $0.dismiss() } }

        let menu = NSMenu()
        var alerts: [NSAlert] = []
        delegate.presentAlert = { alert in
            alerts.append(alert)
            return .alertFirstButtonReturn
        }
        delegate.selectImageFile = { _ in url }
        delegate.updateSettingsMenu(menu, language: .japanese)
        let change = try #require(menu.items.first { $0.action == #selector(AppDelegate.changeDefaultImageFromMenu) })
        #expect(menu.items.allSatisfy { $0.action != #selector(AppDelegate.resetDefaultImage) })
        menu.performActionForItem(at: menu.index(of: change))
        #expect(manager.hasCustomDefault)
        let updated = try #require(manager.defaultImage())
        #expect(updated !== original)
        #expect(visible.imageView.sourceImage === updated)
        #expect(hidden.imageView.sourceImage === updated)
        #expect(hidden.isHidden)
        #expect(registered.imageView.sourceImage === custom)

        let missing = directory.appendingPathComponent("missing.png")
        delegate.selectImageFile = { _ in missing }
        menu.performActionForItem(at: menu.index(of: change))
        #expect(alerts.map(\.messageText) == [L("image.error.load_failed")])
        #expect(alerts.first?.informativeText.contains(missing.lastPathComponent) == true)
        #expect(manager.defaultImage() === updated)
        #expect(visible.imageView.sourceImage === updated)

        delegate.updateSettingsMenu(menu, language: .japanese)
        let reset = try #require(menu.items.first { $0.action == #selector(AppDelegate.resetDefaultImage) })
        menu.performActionForItem(at: menu.index(of: reset))
        #expect(!manager.hasCustomDefault)
        let restored = try #require(manager.defaultImage())
        #expect(visible.imageView.sourceImage === restored)
        #expect(hidden.imageView.sourceImage === restored)
        #expect(hidden.isHidden)
        #expect(registered.imageView.sourceImage === custom)
        #expect(alerts.count == 1)
        delegate.updateSettingsMenu(menu, language: .japanese)
        #expect(menu.items.allSatisfy { $0.action != #selector(AppDelegate.resetDefaultImage) })
    }

    @Test func resetDefaultImagePreservesImageAndReportsFailureWhenFileBecomesDirectory() throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let manager = ImageManager(baseDirectory: directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = try DraggableImageViewImageReplacementTests.makeImage(width: 20, height: 10)
        let name = try #require(manager.registerImage(image, name: "custom"))
        let url = try #require(manager.registeredImageURL(named: name))
        try #require(manager.setCustomDefault(from: url))
        let current = try #require(manager.defaultImage())
        let delegate = AppDelegate(imageManager: manager)
        let window = ImageWindow(image: current)
        delegate.zOrderedWindows = [window]
        defer { window.dismiss() }
        let menu = NSMenu()
        delegate.updateSettingsMenu(menu, language: .japanese)
        let reset = try #require(menu.items.first { $0.action == #selector(AppDelegate.resetDefaultImage) })
        let destination = try #require(manager.customDefaultURL)
        try FileManager.default.removeItem(at: destination)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let marker = destination.appendingPathComponent("preserved.txt")
        try Data("keep".utf8).write(to: marker)
        var messages: [String] = []
        delegate.presentAlert = { alert in
            messages.append(alert.messageText)
            return .alertFirstButtonReturn
        }
        menu.performActionForItem(at: menu.index(of: reset))
        #expect(messages == [L("image.default_reset_failed")])
        #expect(window.imageView.sourceImage === current)
        #expect(try Data(contentsOf: marker) == Data("keep".utf8))
    }

}

extension StatusBarMenuTests {
    @Test func summarySeparatesHiddenGhostsFromVisibleBadges() {
        var summary = MenuStateUtils.WindowSummary()
        #expect(!summary.allHidden)
        summary.include(isHidden: true, isGhosted: true, angle: 0, opacity: 1)
        #expect(summary.allHidden)
        #expect(summary.hasGhostedWindows)
        #expect(summary.visibleGhostCount == 0)
        summary.include(isHidden: false, isGhosted: false, angle: 45, opacity: 0.5)
        #expect(!summary.allHidden)
        #expect(summary.visibleCount == 1)
        #expect(summary.canResetRotation)
        #expect(summary.canResetOpacity)
    }

    @Test func bulkResetMenuRetainsDisabledItemsAfterValidation() throws {
        let delegate = AppDelegate()
        var summary = MenuStateUtils.WindowSummary()
        summary.include(isHidden: false, isGhosted: true, angle: 0, opacity: 1)
        let parent = delegate.buildBulkResetMenuItem(summary: summary)
        let submenu = try #require(parent.submenu)
        submenu.update()
        let enabled = submenu.items.filter { !$0.isSeparatorItem }.map(\.isEnabled)
        #expect(parent.isEnabled)
        #expect(enabled == [false, false, true])
    }

    @Test func menuLoadsRegisteredImagesOnlyForTheOpenedSubmenu() throws {
        let delegate = AppDelegate()
        let window = ImageWindow(image: NSImage(size: NSSize(width: 100, height: 100)))
        window.windowId = 73
        window.displayName = "first.png"
        delegate.zOrderedWindows = [window]
        let actions = NSMenu()
        delegate.updateWindowActions(actions, windowID: window.windowId)
        let parent = try #require(actions.item(withMenuTag: .changeImageSubmenu))
        let submenu = try #require(parent.submenu)
        #expect(submenu.items.count == 1)
        #expect(submenu.items.allSatisfy { $0.representedObject == nil })

        delegate.updateStatusSubmenu(submenu, imageNames: { ["first.png", "second.png"] })
        let images = submenu.items.filter { $0.representedObject is String }
        #expect(images.compactMap { $0.representedObject as? String } == ["first.png", "second.png"])
        #expect(images.map(\.tag) == [73, 73])
        #expect(images.map(\.state) == [.on, .off])

        window.setHidden(true)
        delegate.updateStatusSubmenu(submenu, imageNames: {
            Issue.record("非表示ウィンドウの登録画像を評価しました")
            return []
        })
        #expect(submenu.items.isEmpty)
    }

    @Test func newWindowMenuRefreshesRegisteredImagesWhenOpened() throws {
        let delegate = AppDelegate()
        let parent = delegate.buildNewWindowMenuItem()
        let main = NSMenu()
        main.addItem(parent)
        let submenu = try #require(parent.submenu)
        let fixedActions = submenu.items.map(\.action)
        #expect(fixedActions == [
            #selector(AppDelegate.addNewWindowWithNewImageFromMenu), #selector(AppDelegate.addNewWindowFromMenu)
        ])

        delegate.updateStatusSubmenu(submenu, imageNames: { ["first.png", "second.png"] })
        let imageItems = submenu.items.filter { $0.representedObject is String }
        #expect(imageItems.compactMap { $0.representedObject as? String } == ["first.png", "second.png"])
        #expect(imageItems.allSatisfy { $0.action == #selector(AppDelegate.addNewWindowWithImageFromMenu(_:)) })

        delegate.updateStatusSubmenu(submenu, imageNames: { ["third.png"] })
        #expect(submenu.items.compactMap { $0.representedObject as? String } == ["third.png"])
        delegate.updateStatusSubmenu(submenu, imageNames: { [] })
        #expect(submenu.items.map(\.action) == fixedActions)
    }

    @Test func selectingFlipTargetsTheWindowAndKeepsItsHighlight() throws {
        let delegate = AppDelegate()
        let image = NSImage(size: NSSize(width: 100, height: 100))
        let first = ImageWindow(image: image)
        let second = ImageWindow(image: image)
        first.windowId = 17
        second.windowId = 73
        delegate.zOrderedWindows = [first, second]
        delegate.lastHighlightedWindow = second

        let list = NSMenu()
        delegate.updateImageWindowsSubmenu(list)
        let menu = try #require(list.items.last?.submenu)
        #expect(list.items.allSatisfy { $0.submenu?.numberOfItems == 0 })
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(list.items.first?.submenu?.numberOfItems == 0)
        let flip = try #require(menu.items.first { $0.action == #selector(AppDelegate.toggleFlipByWindowId(_:)) })
        delegate.menu(menu, willHighlight: flip)
        #expect(delegate.lastHighlightedWindow === second)
        #expect(flip.state == .off)
        menu.performActionForItem(at: menu.index(of: flip))
        #expect(!first.imageView.isFlippedHorizontally)
        #expect(second.imageView.isFlippedHorizontally)

        menu.delegate?.menuNeedsUpdate?(menu)
        let refreshedFlip = menu.items.first { $0.action == flip.action }
        #expect(refreshedFlip?.state == .on)
        delegate.zOrderedWindows = [first]
        menu.delegate?.menuNeedsUpdate?(menu)
        #expect(menu.items.isEmpty)
    }

    @Test func reopeningUsesLiveWindowOrderAndHandlesMenuTagAsWindowID() throws {
        let delegate = AppDelegate()
        let image = NSImage(size: CGSize(width: 32, height: 32))
        let first = delegate.makeImageWindow(image: image, displayName: "a", windowId: 1)
        let second = delegate.makeImageWindow(image: image, displayName: "b", windowId: MenuItemTag.changeImageSubmenu.rawValue)
        defer {
            first.dismiss()
            second.dismiss()
        }
        delegate.zOrderedWindows = [first, second]
        let list = NSMenu()
        delegate.updateImageWindowsSubmenu(list)
        let actions = try #require(list.items.last?.submenu)
        actions.delegate?.menuNeedsUpdate?(actions)
        let move = #selector(AppDelegate.moveWindowForwardByWindowId(_:))
        #expect(actions.items.first { $0.action == move }?.isEnabled == true)
        let change = try #require(actions.items.first { $0.hasSubmenu }?.submenu)
        delegate.updateStatusSubmenu(change, imageNames: { ["b.png"] })
        #expect(change.items.last?.representedObject as? String == "b.png")
        first.setHidden(true)
        actions.delegate?.menuNeedsUpdate?(actions)
        #expect(actions.items.first { $0.action == move }?.isEnabled == false)
        delegate.zOrderedWindows = []
        delegate.updateImageWindowsSubmenu(list)
        #expect(list.items.isEmpty)
    }

    @Test func bulkResetOnlyChangesWindowsOutsideTolerance() {
        let delegate = AppDelegate()
        let image = NSImage(size: NSSize(width: 100, height: 100))
        let withinTolerance = ImageWindow(image: image)
        let outsideTolerance = ImageWindow(image: image)
        withinTolerance.imageView.rotationAngle = 359.999
        withinTolerance.imageView.opacityLevel = 0.995
        outsideTolerance.imageView.rotationAngle = 45
        outsideTolerance.imageView.opacityLevel = 0.5
        delegate.zOrderedWindows = [withinTolerance, outsideTolerance]

        delegate.resetAllRotations()
        delegate.resetAllOpacity()
        #expect(withinTolerance.imageView.rotationAngle == 359.999)
        #expect(withinTolerance.imageView.opacityLevel == 0.995)
        #expect(outsideTolerance.imageView.rotationAngle == 0)
        #expect(outsideTolerance.imageView.opacityLevel == 1)
    }

}
