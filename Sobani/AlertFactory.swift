import AppKit
import UniformTypeIdentifiers

@MainActor
enum ImageFileDialog {
    typealias Picker = (NSOpenPanel) -> URL?

    static let selectFile: Picker = { panel in
        NSApp.activate()
        return panel.runModal() == .OK ? panel.url : nil
    }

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

    static func makeDefaultImagePanel() -> NSOpenPanel {
        makeOpenPanel(
            title: L("dialog.select_default_image"),
            message: L("dialog.select_default_image_message")
        )
    }

    /// ユーザーが選んだ画像を読み込めなかったことを、対応形式とサイズ上限とともに知らせる。
    /// `fileNames` が空なら何もしない。
    static func showLoadFailedAlert(fileNames: [String], using presenter: AlertFactory.Presenter?) {
        guard !fileNames.isEmpty else { return }
        let hint = String(format: L("image.error.load_failed_hint"), "\(AppConstants.maxImagePixelDimension)")
        let alert = AlertFactory.make(
            style: .warning,
            messageText: L("image.error.load_failed"),
            informativeText: fileNames.joined(separator: "\n") + "\n\n" + hint
        )
        _ = (presenter ?? AlertFactory.present)(alert)
    }
}

// MARK: - Registered Image Deletion

@MainActor
struct RegisteredImageDeletion {
    private let file: ImageManager.ImageFile
    private let images: ImageManager
    let message: String

    init?(
        name: String, windows: [ImageWindow],
        presets: LayoutPresetManager = .shared, images: ImageManager = .shared
    ) {
        guard let file = images.registeredFile(named: name) else { return nil }
        self.file = file
        self.images = images
        let filename = file.url.lastPathComponent
        let affected = images.sets.collections.filter { $0.items.contains { $0.file == filename } }
        let warning = affected.isEmpty ? "" : "\n画像セット「" + affected.map(\.name).joined(separator: "」「") + "」からも外れます。"
        // 確認画面の再描画ごとに全レイアウトを読み直さない。
        message = String(
            format: L("registered_images.delete_usage"),
            filename, windows.count(where: { $0.displayName == filename }),
            presets.countPresets(using: filename, in: images)
        ) + warning
    }

    @discardableResult
    func perform(notifying delegate: ImageWindowDelegate?) -> Bool {
        let name = file.url.lastPathComponent
        let original = images.sets.collections
        guard images.sets.detach(file: name) else {
            AlertFactory.showImageDeletionError(using: delegate?.presentAlert)
            return false
        }
        guard images.removeRegisteredImage(named: name, matching: file) else {
            if images.sets.collections != original { images.sets.save(original) }
            AlertFactory.showImageDeletionError(using: delegate?.presentAlert)
            return false
        }
        delegate?.imageWindowDidDeleteImage(named: name, in: images)
        return true
    }
}

// MARK: - Alert Factory

@MainActor
enum AlertFactory {
    typealias Presenter = (NSAlert) -> NSApplication.ModalResponse

    static let present: Presenter = { alert in
        NSApp.activate()
        return alert.runModal()
    }

    static func showImageDeletionError(using presenter: Presenter?) {
        _ = (presenter ?? present)(make(style: .warning, messageText: L("registered_images.delete_failed")))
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
