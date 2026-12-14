import Cocoa
import os.log

private let layoutPresetLogger = Logger(category: "LayoutPreset")

// MARK: - AppDelegate + Layout Preset

extension AppDelegate {
    // MARK: - Window Array Management

    func addImageWindows(_ windows: [ImageWindow]) {
        guard !windows.isEmpty else { return }
        // 個別に開いたときと同様、最後に選択した画像が最前面に来る。
        zOrderedWindows.insert(contentsOf: windows.reversed(), at: 0)
        for window in windows where !window.isHidden {
            window.window.orderFront(nil)
        }
        notifyWindowListDidChange(.windowAdd)
    }

    func closeImageWindows(where shouldClose: (ImageWindow) -> Bool) {
        var removed: [ImageWindow] = []
        zOrderedWindows.removeAll { window in
            guard shouldClose(window) else { return false }
            removed.append(window)
            return true
        }
        guard !removed.isEmpty else { return }
        // 最後の復元対象を解放すると再配置が走るため、対象をすべて一覧から除いた後で解放する。
        for window in removed {
            window.dismiss()
            releaseAutomaticRestoration(windowId: window.windowId)
        }
        notifyWindowListDidChange(.windowRemove)
        quitIfNoWindows()
    }

    func reorderWindows(from sourceIndices: IndexSet, to destination: Int) {
        var updated = zOrderedWindows
        updated.move(fromOffsets: sourceIndices, toOffset: destination)
        applyWindowOrder(updated, trigger: .reorder)
    }

    /// Z-order（背面→前面）順でウィンドウ状態をキャプチャする
    func captureCurrentWindowStates() -> [WindowState] {
        let screens = ScreenInfo.current()
        return zOrderedWindows.reversed().map {
            WindowStateManager.captureState(from: $0, screens: screens)
        }
    }

    /// 現在のウィンドウをすべて閉じ、プリセットのウィンドウで置き換える。
    ///
    /// ウィンドウのないプリセットでは何もしない（全ウィンドウが閉じてアプリが終了してしまうため）。
    func applyLayout(_ preset: LayoutPreset, images: ImageManager = .shared) {
        guard !preset.states.isEmpty else {
            layoutPresetLogger.warning("applyLayout skipped: preset '\(preset.name, privacy: .public)' has no windows")
            return
        }
        cancelLaunchRestoration()
        cancelWakeRestoration()
        screenRestorationManager.clearAllPending()

        zOrderedWindows.forEach { $0.dismiss() }

        var states = preset.states
        for index in states.indices { states[index].windowId = issueWindowId() }
        restoreWindows(states, images: images)
        notifyWindowListDidChange(.layout)
    }

    func restoreWindows(
        _ states: [WindowState], screens: [ScreenInfo] = ScreenInfo.current(), images: ImageManager = .shared
    ) {
        let windows = createImageWindows(from: states, in: images)
        // 復元後の再編集は窓ごとに独立させ、同じ元画像と切り出し範囲の描画結果だけを共有する。
        var rendered: [String: [CropRect: DraggableImageView]] = [:]
        let resolutions = zip(windows, states).map { window, state in
            let source = state.cropRect.flatMap { rendered[window.displayName]?[$0] }
            let resolution = window.restore(from: state, screens: screens, reusingCropFrom: source)
            if let crop = window.imageView.cropRect, source == nil {
                rendered[window.displayName, default: [:]][crop] = window.imageView
            }
            return resolution
        }
        zOrderedWindows = windows.reversed()
        applyZOrderToWindows()
        beginLaunchRestoration(windows: windows, savedStates: states, resolutions: resolutions, screens: screens)
    }

    func buildLayoutMenuItem() -> NSMenuItem {
        let layoutItem = NSMenuItem(title: L("layout.title"), action: nil, keyEquivalent: "")
        layoutItem.tag = MenuItemTag.layoutSubmenu.rawValue
        layoutItem.image = menuIcon("square.grid.2x2")
        let submenu = NSMenu()
        submenu.autoenablesItems = false

        let saveItem = NSMenuItem(
            title: L("layout.save_current"),
            action: #selector(saveLayoutFromMenu),
            keyEquivalent: ""
        )
        saveItem.target = self
        saveItem.tag = MenuItemTag.saveLayout.rawValue
        saveItem.isEnabled = !zOrderedWindows.isEmpty
        saveItem.image = menuIcon("square.and.arrow.down")
        submenu.addItem(saveItem)

        let createItem = NSMenuItem(
            title: L("layout.create_new"),
            action: #selector(createNewLayoutFromMenu),
            keyEquivalent: ""
        )
        createItem.target = self
        createItem.tag = MenuItemTag.createLayout.rawValue
        createItem.image = menuIcon("plus.square")
        submenu.addItem(createItem)

        let presets = LayoutPresetManager.shared.loadPresets()
        if !presets.isEmpty {
            submenu.addItem(NSMenuItem.separator())

            let savedLabel = NSMenuItem(title: L("layout.saved"), action: nil, keyEquivalent: "")
            savedLabel.isEnabled = false
            submenu.addItem(savedLabel)

            for preset in presets {
                let item = NSMenuItem(
                    title: preset.name,
                    action: #selector(applyLayoutFromMenu(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = preset
                item.isEnabled = !preset.states.isEmpty
                submenu.addItem(item)
            }

            submenu.addItem(NSMenuItem.separator())

            let updateItem = buildLayoutPresetSubmenu(
                title: L("layout.update"), tag: .updateLayout,
                action: #selector(updateLayoutFromMenu(_:)), presets: presets
            )
            updateItem.isEnabled = !zOrderedWindows.isEmpty
            updateItem.image = menuIcon("arrow.triangle.2.circlepath")
            submenu.addItem(updateItem)

            let renameItem = buildLayoutPresetSubmenu(
                title: L("layout.rename"), tag: .renameLayout,
                action: #selector(renameLayoutFromMenu(_:)), presets: presets
            )
            renameItem.image = menuIcon("pencil")
            submenu.addItem(renameItem)

            let deleteItem = buildLayoutPresetSubmenu(
                title: L("layout.delete"), tag: .deleteLayout,
                action: #selector(deleteLayoutFromMenu(_:)), presets: presets
            )
            deleteItem.image = menuIcon("trash")
            submenu.addItem(deleteItem)
        }

        layoutItem.submenu = submenu
        return layoutItem
    }

    @objc func saveLayoutFromMenu() {
        guard !zOrderedWindows.isEmpty else { return }
        guard let name = promptLayoutName(
            messageText: L("layout.save_title"),
            informativeText: L("layout.save_message"),
            okTitle: L("layout.save_button")
        ) else { return }

        let states = persistableWindowStates()
        if states.isEmpty || !LayoutPresetManager.shared.savePreset(name: name, states: states) {
            AlertFactory.showLayoutError()
        }
    }

    @objc func createNewLayoutFromMenu() {
        guard let name = promptLayoutName(
            messageText: L("layout.create_title"),
            informativeText: L("layout.create_message"),
            okTitle: L("layout.create_button")
        ) else { return }

        createNewLayout(name: name, overwriteConfirmed: true)
    }

    func createNewLayout(
        name rawName: String, overwriteConfirmed: Bool = false,
        in manager: LayoutPresetManager = .shared, images: ImageManager = .shared
    ) {
        guard let name = LayoutPresetManager.normalizedName(rawName) else { return }
        let mainFrame = NSScreen.mainFrameOrFallback
        let defaultImageSize = images.defaultImage()?.size
            ?? NSSize(width: AppConstants.defaultWindowHeight, height: AppConstants.defaultWindowHeight)
        let windowSize = ImageWindow.calculateWindowSize(
            imageSize: defaultImageSize, maxHeight: AppConstants.defaultWindowHeight
        )
        let origin = GeometryUtils.centeredOrigin(size: windowSize, in: mainFrame)
        let defaultState = WindowState(
            imageName: AppConstants.defaultImageName,
            originX: origin.x,
            originY: origin.y,
            width: windowSize.width,
            height: windowSize.height,
            isFlippedHorizontally: false
        )
        guard manager.savePreset(name: name, states: [defaultState], allowOverwrite: overwriteConfirmed) else {
            AlertFactory.showLayoutError()
            return
        }

        if let preset = manager.loadPreset(named: name) {
            applyLayout(preset, images: images)
        }
    }

    @objc func applyLayoutFromMenu(_ sender: NSMenuItem) {
        guard let selection = sender.representedObject as? LayoutPreset,
              applySavedLayout(selection, in: .shared) else {
            AlertFactory.showLayoutError()
            return
        }
    }

    func applySavedLayout(
        _ selection: LayoutPreset, in manager: LayoutPresetManager, images: ImageManager = .shared
    ) -> Bool {
        guard let preset = manager.currentPreset(for: selection), !preset.states.isEmpty else { return false }
        applyLayout(preset, images: images)
        return true
    }

    @objc func updateLayoutFromMenu(_ sender: NSMenuItem) {
        guard let existing = sender.representedObject as? LayoutPreset, !zOrderedWindows.isEmpty,
              AlertFactory.confirmLayoutUpdate(existing.name) else { return }
        let states = persistableWindowStates()
        guard LayoutPresetManager.shared.updatePreset(existing, states: states) else {
            AlertFactory.showLayoutError()
            return
        }
    }

    @objc func deleteLayoutFromMenu(_ sender: NSMenuItem) {
        guard let preset = sender.representedObject as? LayoutPreset else { return }

        NSApp.activate()
        let alert = AlertFactory.confirmation(
            messageText: L("layout.delete_confirm_title"),
            informativeText: String(format: L("layout.delete_confirm_message"), preset.name),
            okTitle: L("layout.delete_button")
        )

        guard alert.runModal() == .alertFirstButtonReturn else { return }
        if LayoutPresetManager.shared.deletePreset(preset) == nil {
            AlertFactory.showLayoutError()
        }
    }

    @objc func renameLayoutFromMenu(_ sender: NSMenuItem) {
        guard let preset = sender.representedObject as? LayoutPreset else { return }
        let name = preset.name

        // 大文字小文字だけの変更などで自分自身と同じファイルになる名前は「既存」とみなさない
        guard let newName = promptLayoutName(
            messageText: L("layout.rename_title"),
            informativeText: L("layout.rename_message"),
            okTitle: L("layout.rename_button"),
            initialValue: name,
            renaming: name
        ), newName != name else { return }

        if !LayoutPresetManager.shared.renamePreset(preset, to: newName) {
            AlertFactory.showLayoutError()
            layoutPresetLogger.warning(
                "renamePreset failed: '\(name, privacy: .public)' -> '\(newName, privacy: .public)'"
            )
        }
    }

    private func buildLayoutPresetSubmenu(
        title: String, tag: MenuItemTag, action: Selector, presets: [LayoutPreset]
    ) -> NSMenuItem {
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menuItem.tag = tag.rawValue
        let sub = NSMenu()
        for preset in presets {
            let item = NSMenuItem(title: preset.name, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = preset
            sub.addItem(item)
        }
        menuItem.submenu = sub
        return menuItem
    }

    /// レイアウト名を入力させるアラートを表示し、有効な名前を返す。
    /// - Parameters:
    ///   - messageText: アラートのタイトル
    ///   - informativeText: アラートの説明文
    ///   - okTitle: OKボタンのラベル
    ///   - initialValue: テキストフィールドの初期値（デフォルト: 空文字）
    ///   - originalName: リネーム元のプリセット名。上書き確認で自分自身を既存プリセットとみなさない
    /// - Returns: 正規化（前後の空白を除去）した名前。キャンセル・空文字・上書きキャンセル時は nil
    private func promptLayoutName(
        messageText: String,
        informativeText: String,
        okTitle: String,
        initialValue: String = "",
        renaming originalName: String? = nil
    ) -> String? {
        let alert = AlertFactory.make(
            style: .informational,
            messageText: messageText,
            informativeText: informativeText,
            buttonTitles: [okTitle, L("common.cancel")]
        )
        let textField = makeLayoutNameField(for: alert)
        textField.stringValue = initialValue
        // 開いた直後から入力できるよう、テキストフィールドを最初のファーストレスポンダにする
        NSApp.activate()
        alert.layout()
        alert.window.initialFirstResponder = textField
        guard alert.runModal() == .alertFirstButtonReturn,
              let name = LayoutPresetManager.normalizedName(textField.stringValue),
              confirmOverwriteIfNeeded(name: name, excluding: originalName) else { return nil }
        return name
    }

    private func makeLayoutNameField(for alert: NSAlert) -> NSTextField {
        let textField = NSTextField(
            frame: NSRect(
                x: 0, y: 0,
                width: AppConstants.layoutDialogFieldWidth,
                height: AppConstants.layoutDialogFieldHeight
            )
        )
        textField.placeholderString = L("layout.name_placeholder")
        alert.accessoryView = textField
        return textField
    }

    /// 指定された名前のプリセットが（`excludedName` 以外に）既に存在する場合、上書き確認ダイアログを表示する。
    /// - Returns: 上書きOK（または存在しない）の場合は true、キャンセルの場合は false
    private func confirmOverwriteIfNeeded(name: String, excluding excludedName: String? = nil) -> Bool {
        guard LayoutPresetManager.shared.presetExists(named: name, excluding: excludedName) else { return true }
        guard let target = LayoutPresetManager.shared.loadPreset(named: name) else {
            AlertFactory.showLayoutError()
            return false
        }
        let overwriteAlert = AlertFactory.confirmation(
            messageText: L("layout.overwrite_title"),
            informativeText: String(format: L("layout.overwrite_message"), name),
            okTitle: L("layout.overwrite_button")
        )
        guard overwriteAlert.runModal() == .alertFirstButtonReturn else { return false }
        guard LayoutPresetManager.shared.currentPreset(for: target) != nil else {
            AlertFactory.showLayoutError()
            return false
        }
        return true
    }

}
