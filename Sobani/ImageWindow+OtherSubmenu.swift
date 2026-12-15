import Cocoa

// MARK: - ImageWindow + Other Submenu

extension ImageWindow {
    @objc func deleteRegisteredImage(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        guard let deletion = RegisteredImageDeletion(
            name: name, windows: delegate?.allImageWindows ?? [],
            presets: delegate?.presetManager ?? .shared, images: imageManager
        ) else {
            AlertFactory.showImageDeletionError(using: delegate?.presentAlert)
            return
        }
        let alert = AlertFactory.confirmation(
            messageText: L("registered_images.delete_confirm_title"),
            informativeText: deletion.message,
            okTitle: L("registered_images.delete")
        )
        let present = delegate?.presentAlert ?? AlertFactory.present
        guard present(alert) == .alertFirstButtonReturn else { return }
        deletion.perform(notifying: delegate)
    }

    func populateOtherSubmenu(_ otherSubmenu: NSMenu, names: [String]) {
        otherSubmenu.removeAllItems()

        otherSubmenu.addResetItems(for: self)

        otherSubmenu.addItem(NSMenuItem.separator())

        let cropItem = NSMenuItem(
            title: L("menu.crop"), action: #selector(enterCropModeAction), keyEquivalent: ""
        )
        cropItem.tag = MenuItemTag.cropImage.rawValue
        cropItem.target = self
        cropItem.isEnabled = !isRemovingBackground
        cropItem.image = SFSymbolUtils.icon(WindowCommand.crop.symbol)
        otherSubmenu.addItem(cropItem)

        let resetCropItem = NSMenuItem(
            title: L("menu.reset_crop"), action: #selector(resetCrop), keyEquivalent: ""
        )
        resetCropItem.tag = MenuItemTag.resetCrop.rawValue
        resetCropItem.target = self
        resetCropItem.isEnabled = imageView.savedCrop != nil
        resetCropItem.image = SFSymbolUtils.icon(WindowCommand.crop.symbol)
        otherSubmenu.addItem(resetCropItem)

        otherSubmenu.addItem(NSMenuItem.separator())

        otherSubmenu.addItem(deletionMenuItem(names: names))

        otherSubmenu.addItem(NSMenuItem.separator())

        let ghostItem = NSMenuItem(
            title: L("ghost.toggle"), action: #selector(applyGhostModeFromMenu(_:)), keyEquivalent: ""
        )
        ghostItem.tag = MenuItemTag.ghostModeToggle.rawValue
        ghostItem.target = self
        ghostItem.state = isGhostMode ? .on : .off
        ghostItem.image = SFSymbolUtils.icon(AppConstants.ghostModeSymbol)
        otherSubmenu.addItem(ghostItem)

        otherSubmenu.addItem(NSMenuItem.separator())

        let hideItem = NSMenuItem(
            title: L("window.hide"), action: #selector(hideThisWindow), keyEquivalent: ""
        )
        hideItem.tag = MenuItemTag.hideWindowToggle.rawValue
        hideItem.target = self
        hideItem.image = SFSymbolUtils.icon(AppConstants.hiddenWindowSymbol)
        otherSubmenu.addItem(hideItem)
    }

    private func deletionMenuItem(names: [String]) -> NSMenuItem {
        let parent = NSMenuItem(title: L("image.delete_registered"), action: nil, keyEquivalent: "")
        parent.image = SFSymbolUtils.icon("trash")
        parent.isEnabled = !names.isEmpty
        let submenu = NSMenu()
        submenu.delegate = self
        for name in names {
            let item = submenu.addItem(withTitle: name, action: #selector(deleteRegisteredImage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = name
        }
        parent.submenu = submenu
        return parent
    }
}
