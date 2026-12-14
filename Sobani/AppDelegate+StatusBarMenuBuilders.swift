import Cocoa

extension NSMenu {
    func addQuitItems(target: AnyObject, quit: Selector, quitWithoutSaving: Selector) {
        let standard = addItem(withTitle: L("menu.quit"), action: quit, keyEquivalent: "q")
        standard.keyEquivalentModifierMask = [.command]
        standard.tag = MenuItemTag.quit.rawValue
        standard.target = target
        standard.image = SFSymbolUtils.icon("power")

        let alternate = addItem(withTitle: L("menu.quit_without_saving"), action: quitWithoutSaving, keyEquivalent: "q")
        alternate.keyEquivalentModifierMask = [.command, .option]
        alternate.isAlternate = true
        alternate.tag = MenuItemTag.quitWithoutSaving.rawValue
        alternate.target = target
        alternate.image = standard.image
    }
}

// MARK: - Status Bar Menu Builder Helpers

extension AppDelegate {
    private func submenuItem(title: String, tag: MenuItemTag, icon: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.tag = tag.rawValue
        item.image = menuIcon(icon)
        item.submenu = NSMenu()
        item.submenu?.delegate = self
        return item
    }

    func buildWindowControlMenuItems(into menu: NSMenu, summary: MenuStateUtils.WindowSummary) {
        let toggleTitle = summary.allHidden ? L("window.show_all") : L("window.hide_all")
        let toggleItem = NSMenuItem(
            title: toggleTitle,
            action: #selector(toggleAllWindowsVisibility),
            keyEquivalent: ""
        )
        applyShortcut(.toggleVisibility, to: toggleItem)
        toggleItem.target = self
        toggleItem.isEnabled = !zOrderedWindows.isEmpty
        toggleItem.image = menuIcon(
            summary.allHidden ? AppConstants.visibleWindowSymbol : AppConstants.hiddenWindowSymbol
        )
        menu.addItem(toggleItem)

        let bringFrontItem = NSMenuItem(
            title: L("window.bring_to_front"),
            action: #selector(bringAllToFront),
            keyEquivalent: "f"
        )
        bringFrontItem.target = self
        bringFrontItem.image = menuIcon("square.3.layers.3d.top.filled")
        menu.addItem(bringFrontItem)

        menu.addItem(submenuItem(title: L("layout.title"), tag: .layoutSubmenu, icon: "square.grid.2x2"))

        menu.addItem(NSMenuItem.separator())

        menu.addItem(buildBulkResetMenuItem(summary: summary))

        let closeAllItem = NSMenuItem(
            title: L("menu.close_all"),
            action: #selector(closeAllWindows),
            keyEquivalent: ""
        )
        closeAllItem.target = self
        closeAllItem.image = menuIcon(AppConstants.closeSymbol)
        menu.addItem(closeAllItem)

        menu.addItem(NSMenuItem.separator())

        menu.addItem(submenuItem(title: L("menu.settings"), tag: .settingsSubmenu, icon: "gearshape"))

        let managementItem = NSMenuItem(
            title: L("management.title"),
            action: #selector(showManagementPanel),
            keyEquivalent: ""
        )
        applyShortcut(.toggleManagement, to: managementItem)
        managementItem.target = self
        managementItem.tag = MenuItemTag.managementPanel.rawValue
        managementItem.image = menuIcon("macwindow.on.rectangle")
        menu.addItem(managementItem)

        let onboardingItem = NSMenuItem(
            title: L("menu.show_onboarding"),
            action: #selector(showOnboarding),
            keyEquivalent: ""
        )
        onboardingItem.target = self
        onboardingItem.tag = MenuItemTag.showOnboarding.rawValue
        onboardingItem.image = menuIcon("questionmark.circle")
        menu.addItem(onboardingItem)

        menu.addItem(NSMenuItem.separator())
        menu.addQuitItems(target: self, quit: #selector(quitFromMenu), quitWithoutSaving: #selector(quitWithoutSavingFromMenu))
    }

    private func applyShortcut(_ action: KeyboardAction, to item: NSMenuItem) {
        guard HotkeySettings.shared.isEnabled,
              let binding = CarbonHotkeyManager.shared.registeredBinding(for: action) else { return }
        if let key = KeyCodeMapper.menuKeyEquivalent(for: binding.keyCode) {
            item.keyEquivalent = key
            item.keyEquivalentModifierMask = binding.modifiers
        } else {
            item.title += "  " + KeyCodeMapper.shortcutDisplayString(keyCode: binding.keyCode, modifiers: binding.modifiers)
        }
    }

    func buildAdjustmentMenuItems(
        into submenu: NSMenu,
        for imageWindow: ImageWindow,
        windowId: Int
    ) {
        let adjustItem = NSMenuItem(
            title: L("adjust.open"),
            action: #selector(showAdjustmentPanelByWindowId(_:)),
            keyEquivalent: ""
        )
        adjustItem.target = self
        adjustItem.tag = windowId
        adjustItem.isEnabled = !imageWindow.isHidden
        adjustItem.image = menuIcon("slider.horizontal.3")
        submenu.addItem(adjustItem)

        let resetRotationItem = NSMenuItem(
            title: L("adjust.reset_rotation"),
            action: #selector(resetRotationByWindowId(_:)),
            keyEquivalent: ""
        )
        resetRotationItem.target = self
        resetRotationItem.tag = windowId
        resetRotationItem.isEnabled = MenuStateUtils.isRotationResetEnabled(
            angle: imageWindow.imageView.rotationAngle
        )
        resetRotationItem.image = menuIcon("arrow.counterclockwise")
        submenu.addItem(resetRotationItem)

        let resetOpacityItem = NSMenuItem(
            title: L("adjust.reset_opacity"),
            action: #selector(resetOpacityByWindowId(_:)),
            keyEquivalent: ""
        )
        resetOpacityItem.target = self
        resetOpacityItem.tag = windowId
        resetOpacityItem.isEnabled = MenuStateUtils.isOpacityResetEnabled(
            opacity: imageWindow.imageView.opacityLevel
        )
        resetOpacityItem.image = menuIcon(AppConstants.opacitySymbol)
        submenu.addItem(resetOpacityItem)

        submenu.addItem(NSMenuItem.separator())

        let resetDisplayItem = NSMenuItem(
            title: L("adjust.reset_display"),
            action: #selector(resetDisplayByWindowId(_:)),
            keyEquivalent: ""
        )
        resetDisplayItem.target = self
        resetDisplayItem.tag = windowId
        resetDisplayItem.image = menuIcon(AppConstants.resetSymbol)
        submenu.addItem(resetDisplayItem)
    }
}
