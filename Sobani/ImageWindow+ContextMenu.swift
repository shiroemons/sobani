import Cocoa

// MARK: - ImageWindow + Context Menu

extension ImageWindow {
    func setupMenu() {
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        imageView.menu = menu
    }

    private func populateContextMenu(_ menu: NSMenu) {
        let registeredItem = NSMenuItem(title: L("image.change"), action: nil, keyEquivalent: "")
        registeredItem.tag = MenuItemTag.changeImageSubmenu.rawValue
        registeredItem.submenu = NSMenu()
        registeredItem.submenu?.delegate = self
        registeredItem.image = SFSymbolUtils.icon(AppConstants.changeImageSymbol)
        menu.addItem(registeredItem)
        menu.appendPlaybackActions(for: self)
        menu.addItem(NSMenuItem.separator())

        let flipItem = NSMenuItem(title: L("adjust.flip"), action: #selector(applyFlipFromMenu(_:)), keyEquivalent: "")
        flipItem.tag = MenuItemTag.flipContext.rawValue
        flipItem.target = self
        flipItem.image = SFSymbolUtils.icon(WindowCommand.flip.symbol)
        menu.addItem(flipItem)
        menu.addItem(buildOpacitySliderMenuItem())

        let adjustPanelItem = NSMenuItem(title: L("adjust.open"), action: #selector(showAdjustmentPanel), keyEquivalent: "")
        adjustPanelItem.tag = MenuItemTag.adjustPanelContext.rawValue
        adjustPanelItem.target = self
        adjustPanelItem.image = SFSymbolUtils.icon(WindowCommand.adjust.symbol)
        menu.addItem(adjustPanelItem)
        menu.addItem(NSMenuItem.separator())

        let newWindowItem = NSMenuItem(title: L("image.add_display"), action: nil, keyEquivalent: "")
        newWindowItem.tag = MenuItemTag.addNewWindowSubmenu.rawValue
        newWindowItem.submenu = NSMenu()
        newWindowItem.submenu?.delegate = self
        newWindowItem.image = SFSymbolUtils.icon("plus.rectangle.on.rectangle")
        menu.addItem(newWindowItem)
        menu.addItem(NSMenuItem.separator())

        let otherItem = NSMenuItem(title: L("menu.other"), action: nil, keyEquivalent: "")
        otherItem.tag = MenuItemTag.otherSubmenu.rawValue
        let otherSubmenu = NSMenu()
        otherSubmenu.delegate = self
        otherSubmenu.autoenablesItems = false
        otherItem.submenu = otherSubmenu
        otherItem.image = SFSymbolUtils.icon("ellipsis.circle")
        menu.addItem(otherItem)
        menu.addItem(NSMenuItem.separator())

        let settings = menu.addItem(
            withTitle: L("menu.settings"),
            action: #selector(showSettingsTab),
            keyEquivalent: ","
        )
        settings.keyEquivalentModifierMask = .command
        settings.tag = MenuItemTag.settingsContext.rawValue
        settings.target = self
        settings.image = SFSymbolUtils.icon("gearshape")
        menu.addItem(.separator())

        let closeItem = NSMenuItem(title: L("menu.close_image"), action: #selector(closeThisWindow), keyEquivalent: "w")
        closeItem.tag = MenuItemTag.close.rawValue
        closeItem.target = self
        closeItem.image = SFSymbolUtils.icon(AppConstants.closeSymbol)
        menu.addItem(closeItem)

        menu.addQuitItems(target: self, quit: #selector(quitApp), quitWithoutSaving: #selector(quitAppWithoutSaving))
    }

    private func buildOpacitySliderMenuItem() -> NSMenuItem {
        let item = SliderMenuItemFactory.makeTwoRowItem(
            iconSymbol: AppConstants.opacitySymbol,
            text: L("adjust.opacity"),
            slider: SliderMenuItemFactory.SliderSpec(
                value: imageView.opacityLevel,
                range: AppConstants.opacityMin...AppConstants.opacityMax,
                target: self,
                action: #selector(contextMenuOpacitySliderChanged(_:))
            )
        )
        item.tag = MenuItemTag.opacitySliderContext.rawValue
        return item
    }

    @objc func applyFlipFromMenu(_ sender: NSMenuItem) {
        let flipped = sender.state == .off
        guard !isHidden, imageView.isFlippedHorizontally != flipped else { return }
        toggleFlip()
    }

    @objc func applyGhostModeFromMenu(_ sender: NSMenuItem) {
        setGhostMode(sender.state == .off)
    }

    @objc private func showSettingsTab() {
        delegate?.showSettingsTab()
    }

    @objc private func contextMenuOpacitySliderChanged(_ sender: NSSlider) {
        applyOpacity(SliderMenuItemFactory.valueAfterUpdatingLabel(sender))
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === imageView.menu else {
            updateContextSubmenu(menu)
            return
        }
        contextMenuCleanup.cancel()
        if playback != nil || menu.items.contains(where: { $0.action == #selector(nextPicture) }) {
            menu.removeAllItems()
        }
        // 復元時にすべての窓でスライダーの描画用ビューを確保しない。
        if menu.numberOfItems == 0 {
            populateContextMenu(menu)
        } else {
            updateTopLevelMenuTitles(menu)
        }

        if let flipItem = menu.item(withMenuTag: .flipContext) {
            flipItem.state = imageView.isFlippedHorizontally ? .on : .off
        }

        if let container = menu.item(withMenuTag: .opacitySliderContext)?.view {
            SliderMenuItemFactory.update(container, value: imageView.opacityLevel, title: L("adjust.opacity"))
        }
    }

    // 開かなかった階層では、登録画像の項目生成も背景除去用の透過判定も行わない。
    func updateContextSubmenu(_ menu: NSMenu) {
        guard let parent = menu.supermenu, parent === imageView.menu else { return }
        if parent.item(withMenuTag: .changeImageSubmenu)?.submenu === menu {
            populateChangeImageSubmenu(menu, names: imageManager.registeredImageNames())
        } else if parent.item(withMenuTag: .addNewWindowSubmenu)?.submenu === menu {
            populateNewWindowSubmenu(menu, names: imageManager.registeredImageNames())
        } else if parent.item(withMenuTag: .otherSubmenu)?.submenu === menu {
            populateOtherSubmenu(menu, names: imageManager.registeredImageNames())
        }
    }

    private func populateChangeImageSubmenu(_ submenu: NSMenu, names: [String]) {
        submenu.removeAllItems()
        submenu.autoenablesItems = false

        let changeItem = NSMenuItem(title: L("image.change_select"), action: #selector(changeImage), keyEquivalent: "o")
        changeItem.target = self
        changeItem.image = SFSymbolUtils.icon("photo")
        submenu.addItem(changeItem)

        let defaultItem = NSMenuItem(title: L("image.default_reset"), action: #selector(resetToDefault), keyEquivalent: "d")
        defaultItem.target = self
        defaultItem.isEnabled = displayName != AppConstants.defaultImageName || playback != nil
        defaultItem.image = SFSymbolUtils.icon("arrow.counterclockwise")
        submenu.addItem(defaultItem)
        submenu.appendSets(from: delegate as? AppDelegate, replacing: self)

        submenu.addRegisteredImageItems(
            names: names, target: self, action: #selector(selectRegisteredImage(_:))
        ) { [displayName, playback] item, name in
            item.state = name == displayName && playback == nil ? .on : .off
        }

        submenu.addItem(NSMenuItem.separator())
        let removeBackgroundItem = NSMenuItem(
            title: L("image.remove_background"),
            action: #selector(removeBackground as () -> Void),
            keyEquivalent: ""
        )
        removeBackgroundItem.target = self
        removeBackgroundItem.tag = MenuItemTag.removeBackground.rawValue
        removeBackgroundItem.isEnabled = isRemoveBackgroundAvailable
        removeBackgroundItem.image = SFSymbolUtils.icon(WindowCommand.removeBackground.symbol)
        submenu.addItem(removeBackgroundItem)
    }

    private func populateNewWindowSubmenu(_ newWindowSubmenu: NSMenu, names: [String]) {
        newWindowSubmenu.removeAllItems()
        let selectImageItem = NSMenuItem(title: L("image.select"), action: #selector(addNewWindowWithNewImage(_:)), keyEquivalent: "")
        selectImageItem.target = self
        newWindowSubmenu.addItem(selectImageItem)

        let defaultWindowItem = NSMenuItem(title: L("image.default"), action: #selector(addNewWindow), keyEquivalent: "n")
        defaultWindowItem.target = self
        newWindowSubmenu.addItem(defaultWindowItem)
        newWindowSubmenu.appendSets(from: delegate as? AppDelegate)

        newWindowSubmenu.addRegisteredImageItems(names: names, target: self, action: #selector(addNewWindowWithImage(_:)))
    }

    // MARK: - Menu Highlight (Image Preview)

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        ImagePreviewPanel.shared.showPreviewIfApplicable(
            for: item,
            registeredImageActions: [
                #selector(selectRegisteredImage(_:)),
                #selector(addNewWindowWithImage(_:)),
                #selector(deleteRegisteredImage(_:))
            ],
            defaultImageActions: [
                #selector(addNewWindow),
                #selector(resetToDefault)
            ],
            in: imageManager
        )
    }

    func menuDidClose(_ menu: NSMenu) {
        ImagePreviewPanel.shared.hide()
        guard menu === imageView.menu else { return }
        // AppKit の終了通知中は項目を変更できない。追跡終了後、窓ごとに残る登録画像一覧だけを手放す。
        contextMenuCleanup.schedule { [weak menu] in
            guard let menu else { return }
            for item in menu.items {
                item.submenu?.removeAllItems()
            }
        }
    }
}

// MARK: - ImageWindow + Menu Title Update

extension ImageWindow {
    nonisolated static let menuTitleMap: [MenuItemTag: String] = [
        .changeImageSubmenu: "image.change",
        .flipContext: "adjust.flip",
        .adjustPanelContext: "adjust.open",
        .addNewWindowSubmenu: "image.add_display",
        .otherSubmenu: "menu.other",
        .settingsContext: "menu.settings",
        .close: "menu.close_image",
        .quit: "menu.quit",
        .quitWithoutSaving: "menu.quit_without_saving"
    ]

    var localizedDisplayName: String {
        if let set = currentSet { return set.name + " · " + (displayedPicture?.title ?? "画像なし") }
        return Self.formatLocalizedDisplayName(
            displayName: displayName,
            defaultName: AppConstants.defaultImageName,
            localizedDefault: L("image.default_display")
        )
    }

    func updateTopLevelMenuTitles(_ menu: NSMenu) {
        for item in menu.items {
            if let key = Self.menuTitleLocalizationKey(forTag: item.tag) {
                item.title = L(key)
            }
        }
    }

    /// メニュータグに対応するローカライズキーを返す（該当なしならnil）
    nonisolated static func menuTitleLocalizationKey(forTag tag: Int) -> String? {
        guard let menuTag = MenuItemTag(rawValue: tag) else { return nil }
        return menuTitleMap[menuTag]
    }
}

// MARK: - ImageWindow + Highlight Border

extension ImageWindow {
    private static let highlightBorderWidth: CGFloat = 3.0

    func showHighlightBorder() {
        guard let contentView = window.contentView else { return }
        contentView.layer?.borderWidth = Self.highlightBorderWidth
        contentView.layer?.borderColor = NSColor.systemBlue.cgColor
    }

    func hideHighlightBorder() {
        window.contentView?.layer?.borderWidth = 0
        window.contentView?.layer?.borderColor = nil
    }
}
