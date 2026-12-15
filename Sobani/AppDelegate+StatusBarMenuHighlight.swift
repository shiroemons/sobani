import Cocoa

// MARK: - Menu Highlight

extension AppDelegate {
    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        ImagePreviewPanel.shared.showPreviewIfApplicable(
            for: item,
            registeredImageActions: [
                #selector(addNewWindowWithImageFromMenu(_:)),
                #selector(selectRegisteredImageByWindowId(_:))
            ],
            defaultImageActions: [
                #selector(addNewWindowFromMenu),
                #selector(resetToDefaultByWindowId(_:))
            ]
        )

        // 画像変更サブメニュー内では親の画像の枠を維持する。
        guard managesWindowHighlights(menu) else { return }
        guard item != nil else { return }
        lastHighlightedWindow?.hideHighlightBorder()
        lastHighlightedWindow = nil
        if let id = item?.representedObject as? Int, let imageWindow = imageWindow(forWindowId: id) {
            imageWindow.showHighlightBorder()
            lastHighlightedWindow = imageWindow
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        ImagePreviewPanel.shared.hide()
        // 次回は先頭から作り直すため、追跡終了後にスライダーやプリセットを解放する。
        if menu.supermenu == nil {
            statusMenuCleanup.schedule { [weak menu] in menu?.removeAllItems() }
        }
        guard managesWindowHighlights(menu) else { return }
        lastHighlightedWindow?.hideHighlightBorder()
        lastHighlightedWindow = nil
    }

    private func managesWindowHighlights(_ menu: NSMenu) -> Bool {
        menu === statusItem?.menu || menu.supermenu?.item(withMenuTag: .showCount)?.submenu === menu
    }

    func menuIcon(_ name: String) -> NSImage? {
        SFSymbolUtils.icon(name)
    }
}
