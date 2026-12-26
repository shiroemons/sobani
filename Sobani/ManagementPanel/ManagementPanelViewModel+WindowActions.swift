import AppKit

// MARK: - Window Actions

extension ManagementPanelViewModel {

    var isShowingWindows: Bool { isPanelVisible && activeTab == .images }

    func isShowingDetails(for windowId: Int) -> Bool {
        isShowingWindows && selectedWindowIds.count == 1 && selectedWindowIds.contains(windowId)
    }

    func flipWindow(windowId: Int) {
        updateWindow(windowId) { $0.toggleFlip() }
    }

    func openCropEditor(windowId: Int) {
        findImageWindow(by: windowId)?.enterCropMode()
    }

    func openAdjustPanel(windowId: Int) {
        findImageWindow(by: windowId)?.showAdjustmentPanel()
    }

    // 一覧の構築時に全画像の透過マスクを作らず、詳細を表示した窓だけ判定する。
    func canRemoveBackground(windowId: Int) -> Bool {
        isPanelVisible && findImageWindow(by: windowId)?.isRemoveBackgroundAvailable == true
    }

    func removeBackground(windowId: Int) {
        guard isShowingWindows, let imageWindow = findImageWindow(by: windowId), imageWindow.isRemoveBackgroundAvailable else { return }
        imageWindow.removeBackground(using: backgroundRemovalManager) { [weak self] in
            self?.triggerRefresh()
        }
    }

    func resetDisplay(windowId: Int) {
        updateWindow(windowId) { $0.resetDisplay() }
    }

    // MARK: - Ghost Mode Custom Opacity

    func setCustomGhostAlphaEnabled(windowId: Int, enabled: Bool) {
        editGhostAlpha(windowId: windowId) { $0.setCustomGhostAlphaEnabled(enabled) }
    }

    func adjustCustomGhostAlpha(windowId: Int, alpha: CGFloat) {
        editGhostAlpha(windowId: windowId) { window in
            guard window.canAdjustCustomGhostAlpha else { return }
            window.setCustomGhostAlpha(alpha)
        }
    }

    private func editGhostAlpha(windowId: Int, change: (ImageWindow) -> Void) {
        guard isShowingDetails(for: windowId),
              let window = findImageWindow(by: windowId), window.isGhostMode else { return }
        let previous = window.customGhostAlpha
        change(window)
        if previous != window.customGhostAlpha { triggerRefresh() }
    }

    // MARK: - 画像の選択

    func changeDefaultImage() async {
        let panel = ImageFileDialog.makeDefaultImagePanel()
        guard let url = await runDialog(panel).first else { return }
        appDelegate?.changeDefaultImage(from: url, in: imageManager)
    }

    func addImageFromFile(createWindow: Bool = true) {
        let panel = ImageFileDialog.makeOpenPanel(message: L("file.select_new_image_message"))
        panel.allowsMultipleSelection = true
        Task {
            let urls = await runDialog(panel)
            guard !urls.isEmpty, let appDelegate else { return }
            let failedNames = appDelegate.registerImages(at: urls, createWindows: createWindow, in: imageManager)
            ImageFileDialog.showLoadFailedAlert(fileNames: failedNames, using: appDelegate.presentAlert)
        }
    }

    func imagePreview(name: String, maxPixelSize: CGFloat) -> NSImage? {
        // パネルを隠している間も一覧の選択は保ち、画像への参照だけを外す。
        guard isPanelVisible else { return nil }
        if name == AppConstants.defaultImageName {
            return CroppedImageHelper.defaultThumbnail(maxPixelSize: maxPixelSize, in: imageManager)
        }
        return imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: maxPixelSize)
    }

    // MARK: - Registered Images

    func addFromRegisteredImage(name: String) {
        if appDelegate?.createNewWindow(imageName: name, in: imageManager) == false {
            refreshRegisteredImageNames()
        }
    }

    func registeredImagePreview(name: String) -> NSImage? {
        imagePreview(name: name, maxPixelSize: AppConstants.managementPreviewMaxHeight)
    }

    func imageDeletion(named name: String) -> RegisteredImageDeletion? {
        guard let appDelegate else { return nil }
        return RegisteredImageDeletion(
            name: name, windows: appDelegate.allImageWindows, presets: presetManager, images: imageManager
        )
    }

    func windowCountUsingImage(named name: String) -> Int {
        windowCountByImageName[name] ?? 0
    }

    // MARK: - Window Management

    struct WindowDeletion {
        let windowIds: Set<Int>
        let title: String
    }

    /// 最後の窓を閉じるとアプリが終了するため、その場合だけ確認を待つ。
    func requestDeletion(of windowIds: Set<Int>) -> WindowDeletion? {
        guard !windowIds.isEmpty, let current = appDelegate?.zOrderedWindows, let first = current.first else {
            return nil
        }
        let ids = current.lazy.map(\.windowId)
        guard Self.deletionRemovesAllWindows(deleting: windowIds, existingIds: ids) else {
            deleteWindows(windowIds: windowIds)
            return nil
        }
        // 選択に残った古い ID を、確認中に追加された窓の削除に使わない。
        let title = current.count == 1
            ? String(format: L("management.delete_confirm_single"), first.localizedDisplayName)
            : String(format: L("management.delete_confirm_multi"), current.count)
        return WindowDeletion(windowIds: Set(ids), title: title)
    }

    nonisolated static func deletionRemovesAllWindows(
        deleting windowIds: Set<Int>, existingIds: some Collection<Int>
    ) -> Bool {
        !existingIds.isEmpty && existingIds.allSatisfy(windowIds.contains)
    }

    func deleteWindows(windowIds: Set<Int>) {
        appDelegate?.closeImageWindows { windowIds.contains($0.windowId) }
        selectedWindowIds.subtract(windowIds)
    }

    func duplicateWindow(windowId: Int) {
        guard let appDelegate, let imageWindow = findImageWindow(by: windowId),
              let image = imageWindow.imageView.sourceImage else { return }
        let source = WindowStateManager.captureState(from: imageWindow, displayAnchor: nil)
        var copy = source.withPosition(
            originX: source.originX + 20, originY: source.originY - 20, displayAnchor: nil
        )
        copy.windowId = appDelegate.issueWindowId()
        copy.isHidden = false
        // 同名の登録画像が差し替わっていても、複製元と同じ内容を表示する。
        let duplicate = appDelegate.makeImageWindow(
            image: image, displayName: copy.imageName, windowId: copy.windowId, in: imageWindow.imageManager
        )
        duplicate.restore(from: copy, reusingCropFrom: imageWindow.imageView, positionLogger: appDelegate.positionLogger)
        appDelegate.addImageWindows([duplicate])
    }

    func centerWindow(windowId: Int) {
        updateWindow(windowId) { $0.centerOnScreen() }
    }

    func moveHandler(for rows: [WindowInfo]) -> (IndexSet, Int) -> Void {
        // ドラッグ開始時の行順だけを残し、閉じた窓の元画像やサムネイルは保持しない。
        let ids = rows.map(\.windowId)
        return { [weak self] source, destination in
            guard let self, isShowingWindows, let appDelegate,
                  let last = source.last, last < ids.count,
                  (0...ids.count).contains(destination),
                  appDelegate.zOrderedWindows.lazy.map(\.windowId).elementsEqual(ids) else { return }
            var updated = appDelegate.zOrderedWindows
            updated.move(fromOffsets: source, toOffset: destination)
            appDelegate.applyWindowOrder(updated, trigger: .reorder)
        }
    }

    // MARK: - Layout Delegate Methods

    func captureCurrentWindowStates() -> [WindowState]? {
        appDelegate?.persistableWindowStates()
    }

    func applyLayout(_ preset: LayoutPreset) -> Bool {
        guard appDelegate?.applySavedLayout(preset, in: presetManager, images: imageManager) == true else { return false }
        presetBrowser.showToast(.success(String(format: L("layout.applied_message"), preset.name)))
        return true
    }

    func updateLayout(_ preset: LayoutPreset) {
        guard appDelegate?.updateLayout(preset, in: presetManager) == true else { return }
        presetBrowser.showToast(.success(String(format: L("layout.updated_message"), preset.name)))
    }

    func createNewLayout(name: String) {
        appDelegate?.createNewLayout(name: name, in: presetManager, images: imageManager)
    }

    @discardableResult
    func savePreset(name: String, states: [WindowState]) -> Bool {
        guard !states.isEmpty else { return false }
        return presetManager.savePreset(name: name, states: states, allowOverwrite: false)
    }

    @discardableResult
    func renamePreset(_ preset: LayoutPreset, to newName: String) -> Bool {
        presetManager.renamePreset(preset, to: newName, allowOverwrite: false)
    }

    func deletePreset(_ preset: LayoutPreset) -> Bool {
        guard let deleted = presetManager.deletePreset(preset) else { return false }
        presetBrowser.showToast(.deleted(deleted))
        return true
    }

    func restoreDeletedPreset(_ preset: LayoutPreset) -> Bool {
        guard presetBrowser.toast == .deleted(preset), presetManager.restorePreset(preset) else { return false }
        presetBrowser.dismissToast()
        return true
    }
}
