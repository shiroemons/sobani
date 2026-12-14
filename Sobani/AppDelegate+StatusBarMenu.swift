import Cocoa
import ServiceManagement
import UniformTypeIdentifiers

// MARK: - Status Bar Menu

extension AppDelegate {
    func setupStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem?.button {
            button.image = NSImage(
                systemSymbolName: "person.fill",
                accessibilityDescription: "Sobani"
            )
            button.image?.size = NSSize(
                width: AppConstants.statusBarIconSize,
                height: AppConstants.statusBarIconSize
            )
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.delegate = self
        statusItem?.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === statusItem?.menu {
            updateStatusMenu(menu)
        } else {
            updateStatusSubmenu(menu)
        }
    }

    func updateStatusSubmenu(
        _ menu: NSMenu,
        imageNames: () -> [String] = { ImageManager.shared.registeredImageNames() }
    ) {
        // 窓 ID とメニューのタグは同じ数値になり得るため、親項目はサブメニューの参照で特定する。
        guard let parent = menu.supermenu?.items.first(where: { $0.submenu === menu }) else { return }
        let tag = MenuItemTag(rawValue: parent.tag)
        if let windowID = parent.representedObject as? Int {
            if tag == .changeImageSubmenu {
                updateChangeImageMenu(menu, windowId: windowID, imageNames: imageNames)
            } else {
                updateWindowActions(menu, windowID: windowID)
            }
            return
        }
        updateGeneralSubmenu(menu, tag: tag, imageNames: imageNames)
    }

    private func updateGeneralSubmenu(_ menu: NSMenu, tag: MenuItemTag?, imageNames: () -> [String]) {
        switch tag {
        case .addNewWindowSubmenu:
            updateNewWindowMenu(menu, imageNames: imageNames)
        case .showCount:
            updateImageWindowsSubmenu(menu)
        case .layoutSubmenu:
            updateLayoutMenu(menu, presets: LayoutPresetManager.shared.loadPresets())
        case .settingsSubmenu:
            updateSettingsMenu(menu, language: LanguageManager.shared.currentLanguage)
        case .updateLayout:
            updateLayoutActionMenu(menu, action: #selector(updateLayoutFromMenu(_:)))
        case .renameLayout:
            updateLayoutActionMenu(menu, action: #selector(renameLayoutFromMenu(_:)))
        case .deleteLayout:
            updateLayoutActionMenu(menu, action: #selector(deleteLayoutFromMenu(_:)))
        default:
            break
        }
    }

    func updateStatusMenu(_ menu: NSMenu) {
        menu.removeAllItems()

        let aboutItem = NSMenuItem(
            title: L("menu.about"),
            action: #selector(showAbout),
            keyEquivalent: ""
        )
        aboutItem.target = self
        aboutItem.image = menuIcon("info.circle")
        menu.addItem(aboutItem)
        menu.addItem(buildUpdateMenuItem())

        menu.addItem(NSMenuItem.separator())

        menu.addItem(buildNewWindowMenuItem())

        let summary = windowMenuSummary()
        // 全ウィンドウ非表示のときは hiddenFormat 側で既に非表示件数を示すためバッジを重ねない
        let hiddenCount = summary.allHidden ? 0 : zOrderedWindows.count - summary.visibleCount
        let countTitle = MenuStateUtils.formatWindowCountText(
            count: zOrderedWindows.count - hiddenCount,
            isHidden: summary.allHidden,
            showingFormat: L("status.showing_count"),
            hiddenFormat: L("status.hidden_window_count"),
            badges: [
                StatusBadge(value: summary.visibleGhostCount, format: L("status.ghost_count")),
                StatusBadge(value: hiddenCount, format: L("status.hidden_count"))
            ]
        )
        let countItem = NSMenuItem(title: countTitle, action: nil, keyEquivalent: "")
        countItem.tag = MenuItemTag.showCount.rawValue
        if !zOrderedWindows.isEmpty {
            countItem.submenu = NSMenu()
            countItem.submenu?.delegate = self
        } else {
            countItem.isEnabled = false
        }
        menu.addItem(countItem)

        menu.addItem(NSMenuItem.separator())

        buildWindowControlMenuItems(into: menu, summary: summary)
    }

    private func windowMenuSummary() -> MenuStateUtils.WindowSummary {
        var summary = MenuStateUtils.WindowSummary()
        for window in zOrderedWindows {
            summary.include(
                isHidden: window.isHidden,
                isGhosted: window.isGhostMode,
                angle: window.imageView.rotationAngle,
                opacity: window.imageView.opacityLevel
            )
        }
        return summary
    }

    func buildUpdateMenuItem() -> NSMenuItem {
        let manager = SparkleManager.shared
        let item = NSMenuItem(
            title: L("update.check"),
            action: manager.checkForUpdatesAction,
            keyEquivalent: ""
        )
        item.target = manager.updaterTarget
        item.isEnabled = manager.canCheckForUpdates
        item.image = menuIcon("arrow.triangle.2.circlepath")
        return item
    }

    func buildResetRotationMenuItem(hasRotation: Bool) -> NSMenuItem {
        let item = NSMenuItem(
            title: L("adjust.reset_all_rotation"),
            action: #selector(resetAllRotations),
            keyEquivalent: ""
        )
        item.target = self
        item.isEnabled = hasRotation
        item.image = menuIcon("arrow.counterclockwise")
        return item
    }

    func buildResetOpacityMenuItem(hasOpacity: Bool) -> NSMenuItem {
        let item = NSMenuItem(
            title: L("adjust.reset_all_opacity"),
            action: #selector(resetAllOpacity),
            keyEquivalent: ""
        )
        item.target = self
        item.isEnabled = hasOpacity
        item.image = menuIcon(AppConstants.opacitySymbol)
        return item
    }

    func buildBulkResetMenuItem(summary: MenuStateUtils.WindowSummary) -> NSMenuItem {
        let item = NSMenuItem(title: L("menu.bulk_reset"), action: nil, keyEquivalent: "")
        item.tag = MenuItemTag.bulkResetSubmenu.rawValue
        item.image = menuIcon(AppConstants.resetSymbol)
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let rotationItem = buildResetRotationMenuItem(hasRotation: summary.canResetRotation)
        submenu.addItem(rotationItem)

        let opacityItem = buildResetOpacityMenuItem(hasOpacity: summary.canResetOpacity)
        submenu.addItem(opacityItem)

        submenu.addItem(NSMenuItem.separator())

        let ghostResetItem = NSMenuItem(
            title: L("ghost.disable_all"),
            action: #selector(disableAllGhostMode),
            keyEquivalent: ""
        )
        ghostResetItem.target = self
        ghostResetItem.tag = MenuItemTag.ghostModeAllDisable.rawValue
        ghostResetItem.isEnabled = summary.hasGhostedWindows
        ghostResetItem.image = menuIcon(AppConstants.visibleWindowSymbol)
        submenu.addItem(ghostResetItem)

        item.submenu = submenu
        item.isEnabled = MenuStateUtils.isBulkResetEnabled(
            hasRotation: summary.canResetRotation,
            hasOpacity: summary.canResetOpacity,
            hasGhost: summary.hasGhostedWindows
        )
        return item
    }

    func buildNewWindowMenuItem() -> NSMenuItem {
        let newWindowItem = NSMenuItem(
            title: L("image.add_display"),
            action: nil,
            keyEquivalent: ""
        )
        newWindowItem.tag = MenuItemTag.addNewWindowSubmenu.rawValue
        newWindowItem.image = menuIcon("plus.rectangle.on.rectangle")
        let submenu = NSMenu()
        submenu.delegate = self

        let selectImageItem = NSMenuItem(
            title: L("image.select"),
            action: #selector(addNewWindowWithNewImageFromMenu),
            keyEquivalent: ""
        )
        selectImageItem.target = self
        selectImageItem.image = menuIcon("photo")
        submenu.addItem(selectImageItem)

        let defaultWindowItem = NSMenuItem(
            title: L("image.default"),
            action: #selector(addNewWindowFromMenu),
            keyEquivalent: ""
        )
        defaultWindowItem.target = self
        defaultWindowItem.image = menuIcon("person.fill")
        submenu.addItem(defaultWindowItem)

        newWindowItem.submenu = submenu
        return newWindowItem
    }

    func updateNewWindowMenu(_ menu: NSMenu, imageNames: () -> [String]) {
        // 画像選択とデフォルト画像の項目を残し、登録画像の区画だけ更新する。
        while menu.numberOfItems > 2 {
            menu.removeItem(at: menu.numberOfItems - 1)
        }
        menu.addRegisteredImageItems(
            names: imageNames(),
            target: self,
            action: #selector(addNewWindowWithImageFromMenu(_:))
        )
    }

    func updateImageWindowsSubmenu(_ submenu: NSMenu) {
        submenu.removeAllItems()
        submenu.autoenablesItems = false

        let font = NSFont.menuFont(ofSize: 0)

        typealias WindowInfo = (
            imageWindow: ImageWindow,
            info: (leftText: String, rightText: String)
        )
        let windowInfoList: [WindowInfo] = zOrderedWindows.enumerated().map { index, imageWindow in
            let screen = imageWindow.window.screen
                ?? NSScreen.screen(containing: imageWindow.window.frame)
            let rawName = screen?.localizedName ?? ""
            let info = MenuStateUtils.buildWindowInfoText(
                index: index, displayName: imageWindow.localizedDisplayName,
                windowId: imageWindow.windowId,
                imageSize: (
                    imageWindow.imageView.frame.width,
                    imageWindow.imageView.frame.height
                ),
                screenName: rawName.isEmpty ? L("image.unknown") : rawName
            )
            return (imageWindow, info)
        }

        let maxLeftWidth: CGFloat = windowInfoList.reduce(0) { maxWidth, pair in
            // swiftlint:disable:next legacy_objc_type
            let width = (pair.info.leftText as NSString).size(withAttributes: [.font: font]).width
            return max(maxWidth, width)
        }
        let tabPosition = maxLeftWidth + AppConstants.menuTabPadding

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.tabStops = [NSTextTab(textAlignment: .left, location: tabPosition)]

        let ghostIcon = menuIcon(AppConstants.ghostModeSymbol)
        let hiddenIcon = menuIcon(AppConstants.hiddenWindowSymbol)
        for (imageWindow, info) in windowInfoList {
            let fullText = "\(info.leftText)\t\(info.rightText)"

            let attributedTitle = NSAttributedString(
                string: fullText,
                attributes: [.font: font, .paragraphStyle: paragraphStyle]
            )

            let item = NSMenuItem(title: info.leftText, action: nil, keyEquivalent: "")
            item.attributedTitle = attributedTitle
            if imageWindow.isHidden {
                item.image = hiddenIcon
            } else if imageWindow.isGhostMode {
                item.image = ghostIcon
            }
            item.representedObject = imageWindow.windowId
            // スライダーと背景除去の透過判定は操作対象の窓だけに限定する。
            item.submenu = NSMenu()
            item.submenu?.delegate = self
            submenu.addItem(item)
        }
    }

    private func buildLanguageMenuItem(currentLanguage: Language) -> NSMenuItem {
        let languageItem = NSMenuItem(title: L("language.title"), action: nil, keyEquivalent: "")
        languageItem.image = menuIcon("globe")
        let languageSubmenu = NSMenu()
        for language in Language.allCases {
            let item = NSMenuItem(
                title: language.displayName,
                action: #selector(changeLanguage(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = language.rawValue
            item.state = language == currentLanguage ? .on : .off
            languageSubmenu.addItem(item)
        }
        languageItem.submenu = languageSubmenu
        return languageItem
    }

    func buildThemeMenuItem() -> NSMenuItem {
        let themeItem = NSMenuItem(title: L("theme.title"), action: nil, keyEquivalent: "")
        themeItem.image = menuIcon(AppConstants.themeParentSymbol)
        let themeSubmenu = NSMenu()
        let currentTheme = AppThemeSettings.currentTheme
        for theme in AppTheme.allCases {
            let item = NSMenuItem(
                title: theme.displayName,
                action: #selector(changeTheme(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = theme.rawValue
            item.state = theme == currentTheme ? .on : .off
            item.image = menuIcon(theme.iconName)
            themeSubmenu.addItem(item)
        }
        themeItem.submenu = themeSubmenu
        return themeItem
    }

    func updateSettingsMenu(_ submenu: NSMenu, language: Language) {
        submenu.removeAllItems()

        let loginItem = NSMenuItem(
            title: L("menu.launch_at_login"),
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        loginItem.target = self
        let loginStatus = LaunchAtLoginManager.shared.status
        loginItem.state = loginStatus == .enabled ? .on : (loginStatus == .requiresApproval ? .mixed : .off)
        loginItem.image = menuIcon("play.circle")
        submenu.addItem(loginItem)

        let snapItem = NSMenuItem(
            title: L("menu.snap_placement"),
            action: #selector(toggleWindowSnap),
            keyEquivalent: ""
        )
        snapItem.target = self
        snapItem.state = SnapSettings.isEnabled ? .on : .off
        snapItem.image = menuIcon("rectangle.arrowtriangle.2.inward")
        submenu.addItem(snapItem)

        submenu.addItem(NSMenuItem.separator())
        submenu.addItem(buildGhostAlphaSliderItem())

        submenu.addItem(NSMenuItem.separator())

        let changeDefaultItem = NSMenuItem(
            title: L("image.default_change"),
            action: #selector(changeDefaultImageFromMenu),
            keyEquivalent: ""
        )
        changeDefaultItem.target = self
        changeDefaultItem.image = menuIcon("photo")
        submenu.addItem(changeDefaultItem)

        if ImageManager.shared.hasCustomDefault {
            let resetDefaultItem = NSMenuItem(
                title: L("image.default_reset_action"),
                action: #selector(resetDefaultImage),
                keyEquivalent: ""
            )
            resetDefaultItem.target = self
            resetDefaultItem.image = menuIcon("arrow.counterclockwise")
            submenu.addItem(resetDefaultItem)
        }

        submenu.addItem(NSMenuItem.separator())

        submenu.addItem(buildLanguageMenuItem(currentLanguage: language))
        submenu.addItem(buildThemeMenuItem())
    }

    @objc func perWindowOpacitySliderChanged(_ sender: NSSlider) {
        let value = CGFloat(sender.doubleValue)
        if let container = sender.superview {
            SliderMenuItemFactory.updatePercentLabel(in: container, value: value)
        }
        imageWindow(forWindowId: sender.tag)?.applyOpacity(value)
    }

    @objc func perWindowGhostAlphaSliderChanged(_ sender: NSSlider) {
        let value = CGFloat(sender.doubleValue)
        if let container = sender.superview {
            SliderMenuItemFactory.updatePercentLabel(in: container, value: value)
        }
        imageWindow(forWindowId: sender.tag)?.setCustomGhostAlpha(value)
    }

    @objc func togglePerWindowGhostAlphaCustom(_ sender: NSButton) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.setCustomGhostAlpha(sender.state == .on ? GhostModeSettings.globalAlpha : nil)

        guard let container = sender.superview else { return }
        SliderMenuItemFactory.update(container, value: imageWindow.effectiveGhostAlpha)
        SliderMenuItemFactory.setSliderEnabled(imageWindow.customGhostAlpha != nil, in: container)
    }

    @objc func ghostAlphaSliderChanged(_ sender: NSSlider) {
        let value = CGFloat(sender.doubleValue)
        if let container = sender.superview {
            SliderMenuItemFactory.updatePercentLabel(in: container, value: value)
        }
        applyGlobalGhostAlpha(value)
        // 開いている管理パネルに共通値（「デフォルトを使用（xx%）」の表示）を反映させる
        NotificationCenter.default.post(
            name: AppConstants.imageWindowStateDidChange,
            object: nil,
            userInfo: [AppConstants.notificationTriggerKey: AppConstants.SnapshotTrigger.ghostAlpha.rawValue]
        )
    }

    @objc func changeLanguage(_ sender: NSMenuItem) {
        guard let languageRaw = sender.representedObject as? String,
              let language = Language(rawValue: languageRaw) else { return }

        let currentLanguage = LanguageManager.shared.currentLanguage
        guard language != currentLanguage else { return }

        LanguageManager.shared.currentLanguage = language
    }

    @objc func changeTheme(_ sender: NSMenuItem) {
        guard let themeRaw = sender.representedObject as? String,
              let theme = AppTheme(rawValue: themeRaw) else { return }
        let currentTheme = AppThemeSettings.currentTheme
        guard theme != currentTheme else { return }
        AppThemeSettings.currentTheme = theme
    }

    @objc func showAbout() {
        let version = AppConstants.appVersion
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""

        // macOS 標準 About パネルが自動で「バージョン / Version」プレフィックスを付与するため値のみ渡す
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: version,
            .version: build == version ? "" : build
        ])
        NSApp.activate()
    }

    @objc func changeDefaultImageFromMenu() {
        NSApp.activate()
        let panel = ImageFileDialog.makeOpenPanel(
            title: L("dialog.select_default_image"),
            message: L("dialog.select_default_image_message")
        )
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard ImageManager.shared.setCustomDefault(from: url) else {
            ImageFileDialog.showLoadFailedAlert(fileNames: [url.lastPathComponent])
            return
        }
        refreshDefaultImageWindows()
    }

    @objc func resetDefaultImage() {
        guard ImageManager.shared.resetCustomDefault() else {
            NSApp.activate()
            AlertFactory.make(style: .warning, messageText: L("image.default_reset_failed")).runModal()
            return
        }
        refreshDefaultImageWindows()
    }

    private func refreshDefaultImageWindows() {
        guard let newDefault = ImageManager.shared.defaultImage() else { return }
        for imageWindow in zOrderedWindows
        where imageWindow.displayName == AppConstants.defaultImageName {
            imageWindow.applyImage(newDefault)
        }
    }

    @objc func showOnboarding() {
        // 表示中に作り直すと旧コントローラーが解放されてパネルが消えるため、既存のものを前面に出す
        if let existing = onboardingController, existing.isVisible {
            existing.bringToFront()
            return
        }
        let controller = OnboardingWindowController()
        controller.onAddImage = { [weak self] in
            self?.changeDefaultImageFromMenu()
        }
        controller.show { [weak self] in
            self?.onboardingController = nil
        }
        onboardingController = controller
    }

    @objc func resetAllRotations() {
        for imageWindow in zOrderedWindows
        where MenuStateUtils.isRotationResetEnabled(angle: imageWindow.imageView.rotationAngle) {
            imageWindow.applyRotation(0)
        }
    }

    @objc func resetAllOpacity() {
        for imageWindow in zOrderedWindows
        where MenuStateUtils.isOpacityResetEnabled(opacity: imageWindow.imageView.opacityLevel) {
            imageWindow.applyOpacity(1.0)
        }
    }

    @objc func toggleGhostModeByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.setGhostMode(!imageWindow.isGhostMode)
    }

    @objc func toggleHiddenByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.setHidden(!imageWindow.isHidden)
    }

}
