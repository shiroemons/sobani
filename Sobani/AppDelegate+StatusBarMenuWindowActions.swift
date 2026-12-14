import Cocoa

// MARK: - Status Bar Menu Window Actions

extension AppDelegate {
    func updateWindowActions(_ menu: NSMenu, windowID: Int) {
        menu.removeAllItems()
        var target: ImageWindow?
        var visibleIndex = 0
        var visibleCount = 0
        for window in zOrderedWindows {
            if window.windowId == windowID {
                target = window
                visibleIndex = visibleCount
            }
            if !window.isHidden { visibleCount += 1 }
        }
        guard let target else { return }
        populateWindowActions(menu, for: target, visibleIndex: visibleIndex, visibleCount: visibleCount)
    }

    private func populateWindowActions(
        _ submenu: NSMenu,
        for imageWindow: ImageWindow,
        visibleIndex: Int,
        visibleCount: Int
    ) {
        submenu.autoenablesItems = false
        let windowId = imageWindow.windowId
        let canReorder = MenuStateUtils.canReorder(
            areWindowsHidden: imageWindow.isHidden,
            windowCount: visibleCount
        )

        buildLayerOrderItems(
            into: submenu,
            windowId: windowId,
            index: visibleIndex,
            count: visibleCount,
            canReorder: canReorder
        )

        submenu.addItem(NSMenuItem.separator())

        let changeImageItem = NSMenuItem(title: L("image.change"), action: nil, keyEquivalent: "")
        changeImageItem.tag = MenuItemTag.changeImageSubmenu.rawValue
        changeImageItem.representedObject = windowId
        changeImageItem.image = menuIcon(AppConstants.changeImageSymbol)
        if !imageWindow.isHidden {
            let changeSubmenu = NSMenu()
            changeSubmenu.delegate = self
            changeSubmenu.autoenablesItems = false
            // 開く前のサブメニューには、登録画像のリストを展開しない。
            changeSubmenu.addItem(makeChangeImageSelectItem(windowId: windowId))
            changeImageItem.submenu = changeSubmenu
        } else {
            changeImageItem.isEnabled = false
        }
        submenu.addItem(changeImageItem)

        submenu.addItem(NSMenuItem.separator())

        let flipItem = NSMenuItem(
            title: L("adjust.flip"),
            action: #selector(toggleFlipByWindowId(_:)),
            keyEquivalent: ""
        )
        flipItem.target = self
        flipItem.state = imageWindow.imageView.isFlippedHorizontally ? .on : .off
        flipItem.tag = windowId
        flipItem.isEnabled = !imageWindow.isHidden
        flipItem.image = menuIcon("arrow.left.and.right.righttriangle.left.righttriangle.right")
        submenu.addItem(flipItem)
        submenu.addItem(buildPerWindowOpacitySliderItem(for: imageWindow))

        submenu.addItem(NSMenuItem.separator())

        buildAdjustmentMenuItems(into: submenu, for: imageWindow, windowId: windowId)
        buildGhostAndBackgroundItems(into: submenu, for: imageWindow)

        submenu.addItem(NSMenuItem.separator())

        let hideTitle = imageWindow.isHidden ? L("window.show") : L("window.hide")
        let hideIcon = imageWindow.isHidden
            ? AppConstants.visibleWindowSymbol
            : AppConstants.hiddenWindowSymbol
        let hideItem = NSMenuItem(
            title: hideTitle,
            action: #selector(toggleHiddenByWindowId(_:)),
            keyEquivalent: ""
        )
        hideItem.target = self
        hideItem.tag = windowId
        hideItem.image = menuIcon(hideIcon)
        submenu.addItem(hideItem)

        let closeItem = NSMenuItem(
            title: L("menu.close_image"),
            action: #selector(closeWindowByWindowId(_:)),
            keyEquivalent: ""
        )
        closeItem.target = self
        closeItem.tag = windowId
        closeItem.image = menuIcon(AppConstants.closeSymbol)
        submenu.addItem(closeItem)
    }

    private func buildGhostAndBackgroundItems(
        into submenu: NSMenu,
        for imageWindow: ImageWindow
    ) {
        let windowId = imageWindow.windowId
        submenu.addItem(NSMenuItem.separator())

        let ghostItem = NSMenuItem(
            title: L("ghost.toggle"),
            action: #selector(toggleGhostModeByWindowId(_:)),
            keyEquivalent: ""
        )
        ghostItem.target = self
        ghostItem.tag = windowId
        ghostItem.state = imageWindow.isGhostMode ? .on : .off
        ghostItem.image = menuIcon(AppConstants.ghostModeSymbol)
        submenu.addItem(ghostItem)

        if imageWindow.isGhostMode {
            submenu.addItem(buildPerWindowGhostAlphaSliderItem(for: imageWindow))
        }

        submenu.addItem(NSMenuItem.separator())
        let removeBackgroundItem = NSMenuItem(
            title: L("image.remove_background"),
            action: #selector(removeBackgroundByWindowId(_:)),
            keyEquivalent: ""
        )
        removeBackgroundItem.target = self
        removeBackgroundItem.tag = windowId
        removeBackgroundItem.isEnabled = !imageWindow.isHidden && imageWindow.isRemoveBackgroundAvailable
        removeBackgroundItem.image = menuIcon("eraser.fill")
        submenu.addItem(removeBackgroundItem)
    }

    private func makeChangeImageSelectItem(windowId: Int) -> NSMenuItem {
        let selectItem = NSMenuItem(
            title: L("image.change_select"),
            action: #selector(changeImageByWindowId(_:)),
            keyEquivalent: ""
        )
        selectItem.target = self
        selectItem.tag = windowId
        selectItem.image = menuIcon("photo")
        return selectItem
    }

    func updateWindowSubmenu(
        _ menu: NSMenu,
        imageNames: () -> [String] = { ImageManager.shared.registeredImageNames() }
    ) {
        // 窓 ID とメニューのタグは同じ数値になり得るため、親項目はサブメニューの参照で特定する。
        guard let parent = menu.supermenu?.items.first(where: { $0.submenu === menu }) else { return }
        if parent.tag == MenuItemTag.addNewWindowSubmenu.rawValue {
            return updateNewWindowMenu(menu, imageNames: imageNames)
        }
        guard let windowId = parent.representedObject as? Int else { return }
        guard parent.tag == MenuItemTag.changeImageSubmenu.rawValue else {
            return updateWindowActions(menu, windowID: windowId)
        }
        menu.removeAllItems()
        guard let imageWindow = imageWindow(forWindowId: windowId), !imageWindow.isHidden else { return }
        menu.addItem(makeChangeImageSelectItem(windowId: windowId))

        let resetItem = NSMenuItem(
            title: L("image.default_reset"),
            action: #selector(resetToDefaultByWindowId(_:)),
            keyEquivalent: ""
        )
        resetItem.target = self
        resetItem.tag = windowId
        resetItem.isEnabled = imageWindow.displayName != AppConstants.defaultImageName
        resetItem.image = menuIcon("arrow.counterclockwise")
        menu.addItem(resetItem)

        menu.addRegisteredImageItems(
            names: imageNames(),
            target: self,
            action: #selector(selectRegisteredImageByWindowId(_:))
        ) { item, name in
            item.tag = windowId
            item.state = (name == imageWindow.displayName) ? .on : .off
        }

    }

    func buildLayerOrderItems(
        into menu: NSMenu,
        windowId: Int,
        index: Int,
        count: Int,
        canReorder: Bool
    ) {
        let canMoveForward = MenuStateUtils.canMoveForward(index: index, canReorder: canReorder)
        let canMoveBackward = MenuStateUtils.canMoveBackward(index: index, count: count, canReorder: canReorder)
        let toFrontItem = NSMenuItem(
            title: L("window.move_to_front"),
            action: #selector(moveWindowToFrontByWindowId(_:)),
            keyEquivalent: ""
        )
        toFrontItem.target = self
        toFrontItem.tag = windowId
        toFrontItem.isEnabled = canMoveForward
        toFrontItem.image = menuIcon("square.3.layers.3d.top.filled")
        menu.addItem(toFrontItem)

        let forwardItem = NSMenuItem(
            title: L("window.move_forward"),
            action: #selector(moveWindowForwardByWindowId(_:)),
            keyEquivalent: ""
        )
        forwardItem.target = self
        forwardItem.tag = windowId
        forwardItem.isEnabled = canMoveForward
        forwardItem.image = menuIcon("chevron.up")
        menu.addItem(forwardItem)

        let backwardItem = NSMenuItem(
            title: L("window.move_backward"),
            action: #selector(moveWindowBackwardByWindowId(_:)),
            keyEquivalent: ""
        )
        backwardItem.target = self
        backwardItem.tag = windowId
        backwardItem.isEnabled = canMoveBackward
        backwardItem.image = menuIcon("chevron.down")
        menu.addItem(backwardItem)

        let toBackItem = NSMenuItem(
            title: L("window.move_to_back"),
            action: #selector(moveWindowToBackByWindowId(_:)),
            keyEquivalent: ""
        )
        toBackItem.target = self
        toBackItem.tag = windowId
        toBackItem.isEnabled = canMoveBackward
        toBackItem.image = menuIcon("square.3.layers.3d.bottom.filled")
        menu.addItem(toBackItem)
    }

    @objc func toggleFlipByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.toggleFlip()
    }

    @objc func showAdjustmentPanelByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.showAdjustmentPanel()
    }

    @objc func resetRotationByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.resetRotation()
    }

    @objc func resetOpacityByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.resetOpacity()
    }

    @objc func resetDisplayByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.resetDisplay()
    }

    @objc func moveWindowToFrontByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        moveWindowToFront(imageWindow)
        statusItem?.menu?.cancelTracking()
    }

    @objc func moveWindowForwardByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        moveWindowForward(imageWindow)
        statusItem?.menu?.cancelTracking()
    }

    @objc func moveWindowBackwardByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        moveWindowBackward(imageWindow)
        statusItem?.menu?.cancelTracking()
    }

    @objc func moveWindowToBackByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        moveWindowToBack(imageWindow)
        statusItem?.menu?.cancelTracking()
    }

    @objc func closeWindowByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.closeThisWindow()
    }

    @objc func removeBackgroundByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.removeBackground()
    }

    @objc func changeImageByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.changeImage()
    }

    @objc func selectRegisteredImageByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag),
              let name = sender.representedObject as? String else { return }
        imageWindow.selectRegisteredImage(named: name)
    }

    @objc func resetToDefaultByWindowId(_ sender: NSMenuItem) {
        guard let imageWindow = imageWindow(forWindowId: sender.tag) else { return }
        imageWindow.resetToDefault()
    }
}
