import Cocoa

// MARK: - Rotatable Container

private final class RotatableContainer: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        // imageView 側で透過ピクセル判定と回転逆変換を行うため、委譲のみ。
        return (subviews.first as? DraggableImageView)?.hitTest(point)
    }
}

// MARK: - Image Window

/// デスクトップに表示される透明キャラクターウィンドウ。
///
/// 各ウィンドウは `NSWindow`（ボーダーレス透明）と `DraggableImageView` を保持し、
/// コンテキストメニュー、ゴーストモード、クロップ編集、背景除去、不透明度調整を提供する。
/// Z-order は `AppDelegate.zOrderedWindows` 配列で管理される。
@MainActor
final class ImageWindow: NSObject, NSMenuDelegate {
    let window: NSWindow
    let imageView: DraggableImageView
    let imageManager: ImageManager
    lazy var contextMenuCleanup = Debouncer(delay: 0, mode: .default)
    weak var delegate: ImageWindowDelegate? {
        didSet { imageView.imageWindowDelegate = delegate }
    }
    var displayName: String = AppConstants.defaultImageName
    var playback: SetPlayback?
    var displayedPicture: SetPicture?
    var manualSlot: PictureSlot?
    var renderedCanvas: CGSize?
    var setTimer: Timer?
    /// 保存した位置とメニューの操作対象を対応付ける一意識別子。
    var windowId: Int = 0
    var isApplyingState = false
    private(set) var adjustmentPanelController: AdjustmentPanelController?
    var spinnerOverlay: NSProgressIndicator?
    var isRemovingBackground = false {
        didSet { notifyStateDidChange(.editing) }
    }
    var backgroundRemovalToken = UUID()
    var backgroundRemovalRequest: BackgroundRemovalManager.Request?
    /// 背景除去を実行できるか（処理中でなく、元画像がまだ透過を含まない）
    var isRemoveBackgroundAvailable: Bool {
        playback == nil && !isRemovingBackground && !isEditingCrop && !imageView.sourceImageHasAlpha()
    }
    var isEditingCrop: Bool { cropEditorController?.isVisible == true }
    /// ゴーストモードの状態。有効時は `ignoresMouseEvents = true` になり、imageView の alpha は
    /// `opacityLevel × effectiveGhostAlpha`（ウィンドウ個別の値、なければ共通設定）になる。
    /// 無効化時は alpha がウィンドウ固有の `opacityLevel` に戻る（1.0 ではない）。
    private(set) var isGhostMode: Bool = false
    private(set) var isHidden: Bool = false
    private(set) var customGhostAlpha: CGFloat?
    private(set) var floatingMenuController: FloatingMenuController?
    private(set) var cropEditorController: CropEditorPanelController?

    isolated deinit {
        setTimer?.invalidate()
    }

    init(image: NSImage, imageManager: ImageManager = .shared) {
        self.imageManager = imageManager
        let aspectRatio = GeometryUtils.aspectRatio(of: image.size) ?? 1
        let imageFrame = NSRect(origin: .zero, size: Self.clampedImageSize(height: AppConstants.defaultWindowHeight, aspectRatio: aspectRatio))
        window = UnconstrainedWindow(
            contentRect: imageFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = SobaniWindowLevel.image
        window.isMovableByWindowBackground = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.isRestorable = false

        imageView = DraggableImageView(frame: imageFrame)
        imageView.image = image
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.aspectRatio = aspectRatio
        imageView.wantsLayer = true
        imageView.autoresizingMask = []

        let container = RotatableContainer(frame: imageFrame)
        container.wantsLayer = true
        container.addSubview(imageView)
        window.contentView = container

        super.init()
        setupMenu()

        imageView.onMouseDown = { [weak self] in
            guard let self else { return }
            self.delegate?.imageWindowDidBecomeActive(self)
        }
        imageView.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.showFloatingMenu(at: NSEvent.mouseLocation)
        }
        imageView.onRotationChanged = { [weak self] in
            guard let self else { return }
            self.adjustmentPanelController?.updateAngle(self.imageView.rotationAngle)
        }
        imageView.onOpacityChanged = { [weak self] in
            self?.refreshImageAlpha()
        }
        imageView.onPositionChanged = { [weak self] in
            self?.notifyStateDidChange(.position)
        }
        imageView.onSizeChanged = { [weak self] in
            self?.syncAdjustmentPanelSize()
            self?.notifyStateDidChange(.size)
        }
        imageView.onDragEntered = { [weak self] in self?.showHighlightBorder() }
        imageView.onDragExited = { [weak self] in self?.hideHighlightBorder() }
        imageView.onDropImage = { [weak self] url, isOption in
            guard let self else { return }
            if isOption {
                self.delegate?.imageWindowRequestedNewWindowWithFileURL(self, fileURL: url)
            } else {
                self.loadAndApplyImage(from: url)
            }
        }
        let spawnRange = -AppConstants.windowSpawnRandomOffset...AppConstants.windowSpawnRandomOffset
        window.setFrameOrigin(Self.spawnOrigin(
            windowSize: window.frame.size,
            screenFrame: NSScreen.mainFrameOrFallback,
            offset: CGVector(dx: CGFloat.random(in: spawnRange), dy: CGFloat.random(in: spawnRange))
        ))
    }

    func notifyStateDidChange(_ trigger: AppConstants.SnapshotTrigger) {
        guard !isApplyingState else { return }
        NotificationCenter.default.post(
            name: AppConstants.imageWindowStateDidChange,
            object: self,
            userInfo: [AppConstants.notificationTriggerKey: trigger.rawValue]
        )
    }

    /// 表示画像を別の画像に差し替える。旧画像のクロップは破棄し、高さを保ったまま新しい縦横比にする。
    func applyImage(_ image: NSImage) {
        guard imageView.replaceImage(image) else { return }
        // 進行中の背景除去があればキャンセル扱いにしてスピナーを外す
        cancelPendingBackgroundRemoval()
        // 開いているクロップエディタは旧画像を編集しているため閉じる
        closeCropEditor()
        let baseHeight = imageView.frame.height > 0 ? imageView.frame.height : AppConstants.defaultWindowHeight
        let clampedSize = Self.clampedImageSize(height: baseHeight, aspectRatio: imageView.aspectRatio)
        let previousSize = imageView.frame.size
        adjustWindowForRotation(imageSize: clampedSize)
        if previousSize != clampedSize { notifyStateDidChange(.size) }
        notifyStateDidChange(.image)
    }

    func closeCropEditor() {
        cropEditorController?.close()
        cropEditorController = nil
    }

    func toggleFlip() {
        imageView.isFlippedHorizontally.toggle()
        notifyStateDidChange(.flip)
    }

    @objc func showAdjustmentPanel() {
        if let controller = adjustmentPanelController {
            let wasVisible = controller.isVisible
            controller.close()
            if wasVisible { return }
        }
        let controller = AdjustmentPanelController()
        controller.delegate = self
        controller.onClose = { [weak self] in
            guard let self else { return }
            NotificationCenter.default.removeObserver(self, name: NSWindow.didMoveNotification, object: self.window)
            self.imageView.scrollRotationHandler = nil
            self.imageView.isAdjustmentPanelActive = false
            self.adjustmentPanelController = nil
        }
        controller.show(
            near: window,
            state: AdjustmentPanelState(
                angle: imageView.rotationAngle,
                position: imageFrameInScreen.origin,
                size: imageView.frame.size,
                aspectRatio: imageView.aspectRatio
            ),
            defaults: delegate?.preferences.defaults ?? .standard
        )
        adjustmentPanelController = controller
        imageView.isAdjustmentPanelActive = true
        imageView.scrollRotationHandler = { [weak self] delta in
            guard let self else { return }
            let angleDelta = delta * AppConstants.dialScrollSensitivity
            self.applyRotation(self.imageView.rotationAngle + angleDelta)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidMove), name: NSWindow.didMoveNotification, object: window
        )
    }

    @objc private func windowDidMove(_ notification: Notification) {
        adjustmentPanelController?.updatePosition(of: self)
    }

    /// 開いている調整パネルに現在のサイズと縦横比を反映する（クロップ・画像変更後に古い値が残らないように）。
    private func syncAdjustmentPanelSize() {
        adjustmentPanelController?.updateSize(imageView.frame.size, aspectRatio: imageView.aspectRatio)
    }

    @objc func resetRotation() { applyRotation(0) }
    @objc func resetOpacity() { applyOpacity(1.0) }

    func applyOpacity(_ opacity: CGFloat) {
        guard opacity.isFinite else { return }
        let clamped = GeometryUtils.clampedOpacity(opacity)
        guard clamped != imageView.opacityLevel else { return }
        imageView.opacityLevel = clamped
        notifyStateDidChange(.opacity)
    }

    func applyRotation(_ angle: CGFloat) {
        // NaN/無限大はフレームや CALayer を壊し、JSON 保存も失敗させるため無視する
        guard angle.isFinite else { return }
        let normalized = GeometryUtils.normalizeAngle(angle)
        guard normalized != imageView.rotationAngle else { return }
        imageView.rotationAngle = normalized
        adjustWindowForRotation()
        notifyStateDidChange(.rotation)
    }

    /// 画像の中心を固定したまま、回転後の外接矩形に合わせてウィンドウと imageView を配置し直す。
    ///
    /// - Parameter imageSize: 新しい imageView のサイズ。省略時は現在のサイズ。
    ///   サイズを変えるときは imageView.frame を先に書き換えず、ここに渡すこと（中心が保たれなくなる）。
    func adjustWindowForRotation(imageSize: NSSize? = nil) {
        let imageFrame = imageFrameInScreen
        placeImage(center: CGPoint(x: imageFrame.midX, y: imageFrame.midY), size: imageSize ?? imageFrame.size)
    }

    /// 画像の中心（スクリーン座標）とサイズを指定して、ウィンドウと imageView のフレームを設定する。
    ///
    /// 開いている調整パネルのサイズ表示もここで合わせる（配置を変えるすべての経路で古い値が残らないように）。
    func placeImage(center: CGPoint, size: NSSize) {
        // NaN/無限大はフレームを壊し、JSON 保存も失敗させるため無視する（配置の共通の入口なのでここで弾く）
        guard center.x.isFinite, center.y.isFinite, size.width.isFinite, size.height.isFinite else { return }
        let frames = Self.anchoredFrames(imageCenter: center, imageSize: size, rotationAngle: imageView.rotationAngle)
        window.setFrame(frames.windowFrame, display: false)
        imageView.frame = frames.imageViewFrame
        imageView.needsLayout = true
        // 窓の移動通知が来ない微小な変更でも、画像の原点は変わりうる。
        adjustmentPanelController?.updatePosition(of: self)
        syncAdjustmentPanelSize()
    }

    @objc func changeImage() {
        let select = delegate?.selectImageFile ?? ImageFileDialog.selectFile
        if let url = select(ImageFileDialog.makeOpenPanel()) { loadAndApplyImage(from: url) }
    }

    /// 外部の画像ファイルを登録してから表示する。
    ///
    /// 登録できなかった画像を表示すると、`displayName` が保存先に存在しない名前になり
    /// 再起動後にデフォルト画像へ戻ってしまうため、登録・読み込みに失敗したら画像は変えずにアラートで知らせる。
    func loadAndApplyImage(from url: URL) {
        guard let loaded = imageManager.registerAndLoadImage(from: url) else {
            ImageFileDialog.showLoadFailedAlert(fileNames: [url.lastPathComponent], using: delegate?.presentAlert)
            return
        }
        applyRegisteredImage(loaded)
    }

    /// 登録済み画像に切り替える。
    ///
    /// - Returns: 画像を読み込めて切り替えた場合 true。
    @discardableResult
    func selectRegisteredImage(named name: String) -> Bool {
        guard let resolved = imageManager.registeredImage(named: name) else {
            ImageFileDialog.showLoadFailedAlert(fileNames: [name], using: delegate?.presentAlert)
            return false
        }
        applyRegisteredImage(resolved)
        return true
    }

    private func applyRegisteredImage(_ resolved: (image: NSImage, displayName: String)) {
        leaveSet()
        if displayName == resolved.displayName, imageView.sourceImage === resolved.image { return }
        displayName = resolved.displayName
        applyImage(resolved.image)
    }

    @objc func selectRegisteredImage(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        selectRegisteredImage(named: name)
    }

    @objc func resetToDefault() {
        if let image = imageManager.defaultImage() { applyDefaultImage(image) }
    }

    func applyDefaultImage(_ image: NSImage) {
        leaveSet()
        displayName = AppConstants.defaultImageName
        applyImage(image)
    }

    @objc func addNewWindow() {
        delegate?.imageWindowRequestedNewWindow(self, imageName: nil)
    }

    @objc func addNewWindowWithImage(_ sender: NSMenuItem) {
        guard let name = sender.representedObject as? String else { return }
        delegate?.imageWindowRequestedNewWindow(self, imageName: name)
    }

    @objc func addNewWindowWithNewImage(_ sender: NSMenuItem) {
        guard let delegate else { return }
        let panel = ImageFileDialog.makeOpenPanel(message: L("dialog.select_add_image_message"))
        if let url = delegate.selectImageFile(panel) {
            delegate.imageWindowRequestedNewWindowWithFileURL(self, fileURL: url)
        }
    }

    @objc func closeThisWindow() {
        if let delegate {
            delegate.imageWindowDidClose(self)
        } else {
            dismiss()
        }
    }

    @objc func quitApp() {
        delegate?.requestQuit()
    }

    @objc func quitAppWithoutSaving() {
        delegate?.requestQuitWithoutSaving()
    }

    @objc func resetDisplay() {
        isApplyingState = true
        closeCropEditor()
        setCustomGhostAlpha(nil)
        applyOpacity(1.0)
        if isGhostMode {
            setGhostMode(false)
        }
        imageView.isFlippedHorizontally = false
        imageView.resetCrop()
        imageView.rotationAngle = 0
        resetPositionAndSize()
        isApplyingState = false
        notifyStateDidChange(.reset)
    }

    /// 位置とサイズだけを初期状態（メイン画面中央・既定の高さ・現在の縦横比）に戻す。
    ///
    /// 回転・反転・クロップ・不透明度・ゴーストは変更しない。通知は呼び出し側で行う。
    func resetPositionAndSize() {
        let size = Self.clampedImageSize(height: AppConstants.defaultWindowHeight, aspectRatio: imageView.aspectRatio)
        let screenFrame = NSScreen.mainFrameOrFallback
        placeImage(center: CGPoint(x: screenFrame.midX, y: screenFrame.midY), size: size)
    }
}

// MARK: - Ghost Mode

extension ImageWindow {
    var effectiveGhostAlpha: CGFloat {
        customGhostAlpha ?? inheritedGhostAlpha
    }

    private var inheritedGhostAlpha: CGFloat {
        delegate?.preferences.ghostAlpha ?? GhostModeSettings.globalAlpha
    }

    func toggleGhostMode() {
        setGhostMode(!isGhostMode)
    }

    func setGhostMode(_ enabled: Bool) {
        guard enabled != isGhostMode else { return }
        isGhostMode = enabled
        if isApplyingState {
            refreshImageAlpha()
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = AppConstants.ghostModeAnimationDuration
                refreshImageAlpha(animated: true)
            }
        }
        window.ignoresMouseEvents = enabled
        notifyStateDidChange(.ghost)
    }

    var canAdjustCustomGhostAlpha: Bool { isGhostMode && customGhostAlpha != nil }

    func setCustomGhostAlphaEnabled(_ enabled: Bool) {
        guard isGhostMode, enabled != (customGhostAlpha != nil) else { return }
        setCustomGhostAlpha(enabled ? effectiveGhostAlpha : nil)
    }

    func setCustomGhostAlpha(_ alpha: CGFloat?) {
        guard alpha?.isFinite != false else { return }
        let clamped = alpha.flatMap(WindowState.sanitizedGhostAlpha)
        guard clamped != customGhostAlpha else { return }
        customGhostAlpha = clamped
        if isGhostMode {
            refreshImageAlpha()
        }
        notifyStateDidChange(.ghostAlpha)
    }

    /// 不透明度とゴーストモードを合成した alpha を imageView に再適用する。
    ///
    /// ゴーストの共通 alpha を変えたときなど、
    /// ウィンドウ側の状態が変わらないまま見た目だけ更新したい場合に呼ぶ。
    func refreshImageAlpha(globalGhostAlpha: CGFloat? = nil, animated: Bool = false) {
        let target = animated ? imageView.animator() : imageView
        target.alphaValue = GeometryUtils.effectiveOpacity(
            imageView.opacityLevel, isGhost: isGhostMode,
            ghostAlpha: customGhostAlpha ?? globalGhostAlpha ?? inheritedGhostAlpha
        )
    }
}

// MARK: - Hidden Window

extension ImageWindow {
    /// 付属パネル（フローティングメニュー・調整パネル・クロップエディタ）をすべて閉じ、ウィンドウを画面から消す。
    ///
    /// 非表示化・クローズ・レイアウト適用など、ウィンドウが画面から消えるすべての経路で呼ぶこと。
    func dismiss() {
        cancelPendingBackgroundRemoval()
        floatingMenuController?.dismiss()
        floatingMenuController = nil
        adjustmentPanelController?.close()
        closeCropEditor()
        window.orderOut(nil)
    }

    func setHidden(_ hidden: Bool, deferOrdering: Bool = false) {
        guard hidden != isHidden else { return }
        isHidden = hidden
        if hidden {
            dismiss()
            imageView.releaseAlphaMaskCache()
        } else if !deferOrdering {
            if let delegate {
                delegate.applyZOrderToWindows()
            } else {
                window.orderFront(nil)
            }
        }
        notifyStateDidChange(.hidden)
    }

    @objc func hideThisWindow() {
        setHidden(true)
    }
}

// MARK: - Floating Menu

extension ImageWindow: FloatingMenuDelegate {
    func showFloatingMenu(at screenPoint: NSPoint) {
        guard !isHidden, !isEditingCrop else { return }
        let menu = floatingMenuController ?? FloatingMenuController()
        floatingMenuController = menu
        menu.delegate = self
        menu.isRemoveBackgroundEnabled = isRemoveBackgroundAvailable
        menu.isCropEnabled = !isRemovingBackground
        menu.currentOpacity = imageView.opacityLevel
        menu.show(atScreenPoint: screenPoint, in: window, defaults: delegate?.preferences.defaults ?? .standard)
    }

    func floatingMenuDidSelectCrop(_ menu: FloatingMenuController) { enterCropMode() }
    func floatingMenuDidSelectFlip(_ menu: FloatingMenuController) { toggleFlip() }
    func floatingMenuDidSelectAdjust(_ menu: FloatingMenuController) { showAdjustmentPanel() }
    func floatingMenuDidSelectRemoveBackground(_ menu: FloatingMenuController) { removeBackground() }
    func floatingMenuDidSelectClose(_ menu: FloatingMenuController) { closeThisWindow() }
    func floatingMenuDidSelectResetDisplay(_ menu: FloatingMenuController) { resetDisplay() }
    func floatingMenuDidSelectGhostMode(_ menu: FloatingMenuController) { setGhostMode(true) }
    func floatingMenuDidSelectHide(_ menu: FloatingMenuController) { setHidden(true) }

    func floatingMenu(_ menu: FloatingMenuController, didChangeOpacity opacity: CGFloat) {
        applyOpacity(opacity)
    }
}

// MARK: - Crop Mode

extension ImageWindow: CropEditorPanelDelegate {
    func enterCropMode() {
        if playback != nil {
            editSet()
            return
        }
        guard !isRemovingBackground, !isEditingCrop, let sourceImage = imageView.sourceImage else { return }
        let controller = CropEditorPanelController(cropRect: imageView.savedCrop ?? .full, defaults: delegate?.preferences.defaults ?? .standard)
        controller.delegate = self

        controller.show(image: sourceImage, near: window)
        cropEditorController = controller
        notifyStateDidChange(.editing)
    }

    @objc func enterCropModeAction() {
        enterCropMode()
    }

    @objc func resetCrop() {
        guard imageView.savedCrop != nil else { return }
        let oldSize = imageView.frame.size
        imageView.resetCrop()
        fitImageViewToAspectRatio(preservingAreaOf: oldSize)
        notifyStateDidChange(.crop)
    }

    func cropEditorDidConfirm(_ editor: CropEditorPanelController, cropRect: CropRect) -> Bool {
        // 復元時に描けなかった保存値はここで再試行できるようにする。
        if imageView.savedCrop == imageView.cropRect, cropRect.isEffectivelyEqual(to: imageView.cropRect ?? .full) {
            cropEditorController = nil
            notifyStateDidChange(.editing)
            return true
        }
        let oldSize = imageView.frame.size
        guard imageView.applyCrop(cropRect) else { return false }
        fitImageViewToAspectRatio(preservingAreaOf: oldSize)
        cropEditorController = nil
        notifyStateDidChange(.crop)
        return true
    }

    /// クロップで縦横比が変わったとき、表示面積を保ったまま imageView とウィンドウを新しい縦横比に合わせる。
    private func fitImageViewToAspectRatio(preservingAreaOf oldSize: NSSize) {
        guard let newSize = Self.areaPreservingImageSize(
            currentSize: oldSize, aspectRatio: imageView.aspectRatio
        ) else { return }
        adjustWindowForRotation(imageSize: NSSize(width: round(newSize.width), height: round(newSize.height)))
    }

    func cropEditorDidCancel(_ editor: CropEditorPanelController) {
        cropEditorController = nil
        notifyStateDidChange(.editing)
    }
}

// MARK: - Adjustment Panel Delegate

extension ImageWindow: AdjustmentPanelDelegate {
    func rotationPanel(_ panel: AdjustmentPanelController, didChangeAngle angle: CGFloat) {
        applyRotation(angle)
    }

    func adjustmentPanel(_ panel: AdjustmentPanelController, didChangePosition position: CGPoint) {
        setImageOrigin(position)
        notifyStateDidChange(.position)
    }

    func adjustmentPanel(_ panel: AdjustmentPanelController, didChangeSize size: CGSize) {
        adjustWindowForRotation(imageSize: size)
        notifyStateDidChange(.size)
    }

    func adjustmentPanel(_ panel: AdjustmentPanelController, didSelectMonitor screen: NSScreen) {
        // 元のディスプレイ上の相対位置を保って移し、移動先の可視領域に収める
        let newImageOrigin = ScreenRestorationUtils.computeRestoredOrigin(
            savedOrigin: imageFrameInScreen.origin,
            oldScreenFrame: NSScreen.screen(containing: window.frame)?.frame,
            currentScreenFrame: screen.frame
        )
        setImageOrigin(newImageOrigin)
        window.setFrameOrigin(ScreenRestorationUtils.clampOrigin(
            window.frame.origin, windowSize: window.frame.size, to: screen.visibleFrame
        ))
        panel.updatePosition(of: self)
        notifyStateDidChange(.position)
    }

    func adjustmentPanelDidResetPositionAndSize(_ panel: AdjustmentPanelController) {
        // パネルの「リセット」は位置・サイズのみ。クロップ・反転・回転などは保つ
        resetPositionAndSize()
        notifyStateDidChange(.position)
        notifyStateDidChange(.size)
    }
}

// MARK: - Image Window Delegate

@MainActor
protocol ImageWindowDelegate: AnyObject {
    var preferences: AppPreferences { get }
    var allImageWindows: [ImageWindow] { get }
    var presetManager: LayoutPresetManager { get }
    var presentAlert: AlertFactory.Presenter { get }
    var selectImageFile: ImageFileDialog.Picker { get }
    func applyZOrderToWindows()
    func imageWindowRequestedNewWindow(_ sender: ImageWindow, imageName: String?)
    func imageWindowRequestedNewWindowWithFileURL(_ sender: ImageWindow, fileURL: URL)
    func imageWindowDidClose(_ sender: ImageWindow)
    func imageWindowDidDeleteImage(named name: String, in manager: ImageManager)
    func imageWindowDidBecomeActive(_ sender: ImageWindow)
    func showSettingsTab()
    func requestQuit()
    func requestQuitWithoutSaving()
}
