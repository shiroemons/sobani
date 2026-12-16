import Cocoa

extension NSMenu {
    @MainActor func addResetItems(for window: ImageWindow, via delegate: AppDelegate? = nil) {
        func add(_ title: String, icon: String, local: Selector, byID: Selector, enabled: Bool = true) {
            let item = addItem(withTitle: title, action: delegate == nil ? local : byID, keyEquivalent: "")
            if let delegate {
                item.target = delegate
                item.tag = window.windowId
            } else {
                item.target = window
            }
            item.image = SFSymbolUtils.icon(icon)
            item.isEnabled = enabled
        }
        add(
            L("adjust.reset_rotation"), icon: "arrow.counterclockwise",
            local: #selector(ImageWindow.resetRotation), byID: #selector(AppDelegate.resetRotationByWindowId(_:)),
            enabled: MenuStateUtils.isRotationResetEnabled(angle: window.imageView.rotationAngle)
        )
        add(
            L("adjust.reset_opacity"), icon: AppConstants.opacitySymbol,
            local: #selector(ImageWindow.resetOpacity), byID: #selector(AppDelegate.resetOpacityByWindowId(_:)),
            enabled: MenuStateUtils.isOpacityResetEnabled(opacity: window.imageView.opacityLevel)
        )
        addItem(.separator())
        add(
            L("adjust.reset_display"), icon: AppConstants.resetSymbol,
            local: #selector(ImageWindow.resetDisplay), byID: #selector(AppDelegate.resetDisplayByWindowId(_:))
        )
    }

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
    func submenuItem(title: String, tag: MenuItemTag, icon: String) -> NSMenuItem {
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
            action: summary.allHidden ? #selector(showAllWindows) : #selector(hideAllWindows),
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

        let settings = menu.addItem(withTitle: L("menu.settings"), action: #selector(showSettings), keyEquivalent: ",")
        settings.keyEquivalentModifierMask = .command
        settings.target = self
        settings.image = menuIcon("gearshape")
        menu.addItem(submenuItem(title: L("menu.quick_settings"), tag: .settingsSubmenu, icon: "slider.horizontal.3"))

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
        menu.addQuitItems(target: self, quit: #selector(requestQuit), quitWithoutSaving: #selector(requestQuitWithoutSaving))
    }

    private func applyShortcut(_ action: KeyboardAction, to item: NSMenuItem) {
        guard hotkeySettings.isEnabled,
              let binding = hotkeyManager.registeredBinding(for: action) else { return }
        item.applyShortcut(binding)
    }
}

extension NSMenuItem {
    @MainActor func applyShortcut(_ binding: AppDelegate.HotkeyBinding) {
        let label = KeyCodeMapper.label(for: binding.keyCode)
        if let key = label.menuKeyEquivalent {
            keyEquivalent = key
            keyEquivalentModifierMask = binding.modifiers
        } else {
            title += "  " + KeyCodeMapper.shortcutDisplayString(keyName: label.displayName, modifiers: binding.modifiers)
        }
    }
}

extension AppDelegate {
    func buildAdjustmentMenuItems(into submenu: NSMenu, for imageWindow: ImageWindow) {
        let adjustItem = NSMenuItem(
            title: L("adjust.open"),
            action: #selector(showAdjustmentPanelByWindowId(_:)),
            keyEquivalent: ""
        )
        adjustItem.target = self
        adjustItem.tag = imageWindow.windowId
        adjustItem.isEnabled = !imageWindow.isHidden
        adjustItem.image = menuIcon(WindowCommand.adjust.symbol)
        submenu.addItem(adjustItem)

        submenu.addResetItems(for: imageWindow, via: self)
    }
}
