import AppKit

// MARK: - Window Actions

extension ManagementPanelViewModel {

    func flipWindow(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.toggleFlip()
        triggerRefresh()
    }

    func openCropEditor(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.enterCropMode()
    }

    func openAdjustPanel(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.showAdjustmentPanel()
    }

    // 一覧の構築時に全画像の透過マスクを作らず、詳細を表示した窓だけ判定する。
    func canRemoveBackground(windowId: Int) -> Bool {
        isPanelVisible && findImageWindow(by: windowId)?.isRemoveBackgroundAvailable == true
    }

    func removeBackground(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId), imageWindow.isRemoveBackgroundAvailable else { return }
        imageWindow.removeBackground { [weak self] in
            self?.triggerRefresh()
        }
    }

    func resetDisplay(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.resetDisplay()
        triggerRefresh()
    }

    // MARK: - Ghost Mode Custom Opacity

    func setCustomGhostAlpha(windowId: Int, alpha: CGFloat) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.setCustomGhostAlpha(alpha)
        triggerRefresh()
    }

    func clearCustomGhostAlpha(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.setCustomGhostAlpha(nil)
        triggerRefresh()
    }

    // MARK: - Image Addition

    func addImageFromFile(createWindow: Bool = true) {
        let panel = ImageFileDialog.makeOpenPanel(message: L("file.select_new_image_message"))
        panel.allowsMultipleSelection = true
        Task {
            guard await runDialog(panel) == .OK, let appDelegate else { return }
            let failedNames = appDelegate.registerImages(at: panel.urls, createWindows: createWindow, in: imageManager)
            ImageFileDialog.showLoadFailedAlert(fileNames: failedNames)
        }
    }

    // MARK: - Registered Images

    func addFromRegisteredImage(name: String) {
        appDelegate?.createNewWindow(imageName: name, in: imageManager)
    }

    func registeredImagePreview(name: String) -> NSImage? {
        registeredImagePreview(name: name, maxPixelSize: AppConstants.managementPreviewMaxHeight)
    }

    func registeredImagePreview(name: String, maxPixelSize: CGFloat) -> NSImage? {
        // パネルを隠している間も一覧の選択は保ち、画像への参照だけを外す。
        guard isPanelVisible else { return nil }
        return imageManager.loadRegisteredThumbnailCached(named: name, maxPixelSize: maxPixelSize)
    }

    func removeRegisteredImage(_ file: ImageManager.ImageFile) {
        let name = file.url.lastPathComponent
        guard imageManager.removeRegisteredImage(named: name, matching: file) else {
            AlertFactory.showImageDeletionError()
            return
        }
        // この画像を表示中のウィンドウをデフォルト画像へ戻す（存在しない画像名を保持させない）。
        // 選択の解除と一覧の更新は registeredImagesDidChange / imageWindowStateDidChange の監視側で行われる
        appDelegate?.imageWindowDidDeleteImage(named: name, in: imageManager)
    }

    func windowCountUsingImage(named name: String) -> Int {
        windowCountByImageName[name] ?? 0
    }

    // MARK: - Window Management

    /// 指定ウィンドウを削除すると、すべてのウィンドウがなくなる（＝アプリが終了する）か。
    func deletionRemovesAllWindows(_ windowIds: Set<Int>) -> Bool {
        Self.deletionRemovesAllWindows(
            deleting: windowIds, existingIds: appDelegate?.zOrderedWindows.map(\.windowId) ?? []
        )
    }

    nonisolated static func deletionRemovesAllWindows(deleting windowIds: Set<Int>, existingIds: [Int]) -> Bool {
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
            image: image, displayName: copy.imageName, windowId: copy.windowId
        )
        duplicate.restore(from: copy, reusingCropFrom: imageWindow.imageView)
        appDelegate.addImageWindows([duplicate])
    }

    func centerWindow(windowId: Int) {
        guard let imageWindow = findImageWindow(by: windowId) else { return }
        imageWindow.centerOnScreen()
        triggerRefresh()
    }

    func moveWindows(from source: IndexSet, to destination: Int) {
        appDelegate?.reorderWindows(from: source, to: destination)
    }

    // MARK: - Layout Delegate Methods

    func captureCurrentWindowStates() -> [WindowState]? {
        appDelegate?.persistableWindowStates()
    }

    func applyLayout(_ preset: LayoutPreset) -> Bool {
        appDelegate?.applySavedLayout(preset, in: presetManager) ?? false
    }

    func createNewLayout(name: String) {
        appDelegate?.createNewLayout(name: name, in: presetManager)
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
}
