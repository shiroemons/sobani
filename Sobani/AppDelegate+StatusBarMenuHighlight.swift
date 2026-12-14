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
        guard menu === statusItem?.menu || menu.items.contains(where: { $0.representedObject is Int }) else { return }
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
        guard menu === statusItem?.menu || menu.items.contains(where: { $0.representedObject is Int }) else { return }
        lastHighlightedWindow?.hideHighlightBorder()
        lastHighlightedWindow = nil
    }

    func menuIcon(_ name: String) -> NSImage? {
        SFSymbolUtils.icon(name)
    }
}
