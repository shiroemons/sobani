import AppKit
import UniformTypeIdentifiers

@MainActor
enum ImageFileDialog {
    static func makeOpenPanel(
        title: String = L("dialog.select_image"),
        message: String = L("dialog.select_image_message")
    ) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = L("dialog.select")
        panel.message = message
        panel.allowedContentTypes = [.png, .jpeg, .gif, .tiff, .heic]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.level = SobaniWindowLevel.dialog
        return panel
    }

    /// ユーザーが選んだ画像を読み込めなかったことを、対応形式とサイズ上限とともに知らせる。
    /// `fileNames` が空なら何もしない。
    static func showLoadFailedAlert(fileNames: [String]) {
        guard !fileNames.isEmpty else { return }
        NSApp.activate()
        let hint = String(format: L("image.error.load_failed_hint"), "\(AppConstants.maxImagePixelDimension)")
        AlertFactory.make(
            style: .warning,
            messageText: L("image.error.load_failed"),
            informativeText: fileNames.joined(separator: "\n") + "\n\n" + hint
        ).runModal()
    }
}

// MARK: - Alert Factory

@MainActor
enum AlertFactory {
    static func imageDeletionMessage(
        name: String, windowCount: Int, presets: LayoutPresetManager = .shared, images: ImageManager = .shared
    ) -> String {
        String(
            format: L("registered_images.delete_usage"),
            name, windowCount, presets.countPresets(using: name, in: images)
        )
    }

    static func showImageDeletionError() {
        make(style: .warning, messageText: L("registered_images.delete_failed")).runModal()
    }

    static func showLayoutError() {
        NSApp.activate()
        make(style: .warning, messageText: L("layout.operation_failed")).runModal()
    }

    static func confirmLayoutUpdate(_ name: String) -> Bool {
        NSApp.activate()
        return confirmation(
            messageText: L("layout.overwrite_title"),
            informativeText: String(format: L("layout.update_confirm_message"), name),
            okTitle: L("layout.overwrite_button")
        ).runModal() == .alertFirstButtonReturn
    }

    /// 情報/警告アラートを生成
    static func make(
        style: NSAlert.Style = .informational,
        messageText: String,
        informativeText: String = "",
        buttonTitles: [String] = [L("common.ok")]
    ) -> NSAlert {
        let alert = NSAlert()
        alert.alertStyle = style
        alert.messageText = messageText
        alert.informativeText = informativeText
        for title in buttonTitles {
            let button = alert.addButton(withTitle: title)
            if title == L("common.cancel") {
                button.keyEquivalent = "\u{1b}"
            }
        }
        return alert
    }

    /// 確認ダイアログ（OK/キャンセル）を生成
    static func confirmation(
        messageText: String,
        informativeText: String = "",
        okTitle: String = L("common.ok"),
        cancelTitle: String = L("common.cancel")
    ) -> NSAlert {
        make(
            style: .warning,
            messageText: messageText,
            informativeText: informativeText,
            buttonTitles: [okTitle, cancelTitle]
        )
    }
}
