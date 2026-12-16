import Cocoa
import os.log

// MARK: - Crop Editor Panel Delegate

@MainActor
protocol CropEditorPanelDelegate: AnyObject {
    func cropEditorDidConfirm(_ editor: CropEditorPanelController, cropRect: CropRect) -> Bool
    func cropEditorDidCancel(_ editor: CropEditorPanelController)
}

// MARK: - Crop Editor Panel Controller

@MainActor
final class CropEditorPanelController: NSObject {
    private let logger = Logger(category: "CropEditorPanelController")

    // MARK: - Constants

    static let panelGap: CGFloat = 20
    static let topBarSidePadding: CGFloat = 16
    static let topBarRowSpacing: CGFloat = 8
    static let separatorWidth: CGFloat = 1
    static let pillIconPointSize: CGFloat = 14
    static let revertPillWidth: CGFloat = 60
    static let revertFontSize: CGFloat = 12
    static let separatorInset: CGFloat = 4

    // MARK: - Appearance Helpers

    /// 現在の外観に応じたピル背景色を返す
    static func pillBackgroundCGColor(for appearance: NSAppearance) -> CGColor {
        if appearance.isDark {
            NSColor(
                white: 1.0, alpha: AppConstants.cropEditorPillBackgroundDarkAlpha
            ).cgColor
        } else {
            NSColor.white.cgColor
        }
    }

    /// 現在の外観に応じたセパレータ色を返す
    static func separatorCGColor() -> CGColor {
        NSColor.separatorColor.cgColor
    }

    /// 現在の外観に応じたツールバー背景NSColorを返す
    static func toolbarBackgroundColor(for appearance: NSAppearance) -> NSColor {
        let white = appearance.isDark
            ? AppConstants.cropEditorToolbarBackgroundDark
            : AppConstants.cropEditorToolbarBackgroundLight
        return NSColor(white: white, alpha: 1.0)
    }

    // MARK: - Properties

    weak var delegate: CropEditorPanelDelegate?
    var panel: NSPanel?
    var canvasView: CropEditorCanvasView?
    var toolbarView: CropEditorToolbarView?
    var topBarView: NSView?
    var originalImage: NSImage?
    var currentCropRect: CropRect
    private let defaults: UserDefaults

    var revertButton: NSButton?
    var doneButton: NSButton?
    var donePillContainer: NSView?
    private var initialCropRect: CropRect
    private var history: CropEditHistory?
    var undoButton: NSButton?
    var redoButton: NSButton?
    var modeButtons: (correction: NSButton, aspectRatio: NSButton)?

    /// 外観変更時にlayer背景色を再適用するためのピルコンテナ一覧（donePillContainerを除く）
    var pillContainers: [NSView] = []
    /// 外観変更時にlayer背景色を再適用するためのセパレータ一覧
    var separatorViews: [NSView] = []
    private var appearanceObserver: NSKeyValueObservation?
    private var glassActive = false

    var isVisible: Bool { panel?.isVisible ?? false }

    // MARK: - Init

    init(cropRect: CropRect = .full, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.currentCropRect = cropRect
        self.initialCropRect = cropRect
        super.init()
    }

    // MARK: - Show / Close

    func show(image: NSImage, near window: NSWindow) {
        close()
        initialCropRect = currentCropRect
        originalImage = image
        history = CropEditHistory(initialState: currentCropRect)

        let panelRect = NSRect(
            x: 0, y: 0,
            width: AppConstants.cropEditorPanelWidth, height: AppConstants.cropEditorPanelHeight
        )
        let newPanel = NSPanel(
            contentRect: panelRect,
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.title = L("crop_editor.title")
        newPanel.level = SobaniWindowLevel.editor
        newPanel.configureForFloating()
        newPanel.delegate = self

        let contentView = NSView(frame: panelRect)
        contentView.wantsLayer = true

        // Top bar (2-row iPhone-style)
        let topBar = createTopBar(width: AppConstants.cropEditorPanelWidth)
        topBar.frame.origin = NSPoint(
            x: 0, y: AppConstants.cropEditorPanelHeight - AppConstants.cropEditorTopBarHeight
        )
        contentView.addSubview(topBar)

        // Bottom toolbar
        let toolbar = CropEditorToolbarView(
            frame: NSRect(
                x: 0, y: 0,
                width: AppConstants.cropEditorPanelWidth,
                height: AppConstants.cropEditorToolbarHeight
            )
        )
        toolbar.onStraightenAngleChanged = { [weak self] angle in
            self?.handleStraightenAngleChanged(angle)
        }
        toolbar.onAspectRatioSelected = { [weak self] preset in
            self?.handleAspectRatioSelected(preset)
        }
        toolbar.onSliderDragEnded = { [weak self] in
            self?.canvasView?.isExternallyAdjusting = false
            self?.recordCurrentState()
        }
        toolbar.onShapeSelected = { [weak self] shape in
            self?.handleShapeSelected(shape)
        }
        toolbar.onCornersLinkedToggled = { [weak self] linked in
            self?.handleCornersLinkedToggled(linked)
        }
        contentView.addSubview(toolbar)
        toolbarView = toolbar
        let savedMode = restoreSavedToolbarMode()
        toolbar.setMode(savedMode)
        updateModeButtonsAppearance()
        syncToolbarState(to: currentCropRect)

        // Central canvas
        setupCanvasView(image: image, contentView: contentView)

        panel = newPanel
        installEditorBackground(on: newPanel, in: contentView)

        // Position near the target window
        let panelOrigin = NSPanel.auxiliaryPanelOrigin(near: window, panelSize: newPanel.frame.size, gap: Self.panelGap)
        newPanel.setFrameOrigin(panelOrigin)
        newPanel.makeKeyAndOrderFront(nil)

        updateRevertButtonVisibility()
        updateUndoRedoButtons()
        installAppearanceObserver(on: newPanel)
        logger.debug("Crop editor panel shown")
    }

    private func setupCanvasView(image: NSImage, contentView: NSView) {
        let canvasY = AppConstants.cropEditorToolbarHeight + AppConstants.cropEditorCanvasGap
        let canvasHeight = AppConstants.cropEditorPanelHeight
            - AppConstants.cropEditorTopBarHeight
            - AppConstants.cropEditorToolbarHeight
            - AppConstants.cropEditorCanvasGap * 2
        let canvas = CropEditorCanvasView(
            frame: NSRect(
                x: 0, y: canvasY,
                width: AppConstants.cropEditorPanelWidth, height: canvasHeight
            )
        )
        canvas.setImage(image)
        canvas.initializeFromCropRect(currentCropRect)
        canvas.onInteractionBegan = { [weak self] in
            self?.toolbarView?.commitPendingSliderInteraction()
        }
        canvas.onCropRectChanged = { [weak self] newRect in
            guard let self else { return }
            self.currentCropRect = newRect
            self.toolbarView?.updateShapeAspectOrientation(self.currentAspectOrientation(newRect))
            self.updateRevertButtonVisibility()
        }
        canvas.onDragEnded = { [weak self] in
            self?.recordCurrentState()
        }
        contentView.addSubview(canvas)
        canvasView = canvas
    }

    func close() {
        removeAppearanceObserver()
        revertButton = nil
        doneButton = nil
        donePillContainer = nil
        pillContainers = []
        separatorViews = []
        undoButton = nil
        redoButton = nil
        modeButtons = nil
        history = nil
        canvasView?.cleanup()
        canvasView = nil
        toolbarView?.cleanup()
        toolbarView = nil
        topBarView = nil
        panel?.delegate = nil
        if let panel, let sheet = panel.attachedSheet {
            panel.endSheet(sheet)
        }
        panel?.orderOut(nil)
        panel = nil
        originalImage = nil
    }

    /// 待機中のスクロールズームやスライダー慣性を履歴へ確定させてから次の編集へ進む
    func commitPendingInteractions() {
        canvasView?.flushPendingScroll()
        toolbarView?.commitPendingSliderInteraction()
    }

    // MARK: - Button Actions

    @objc func cancelTapped() {
        guard panel != nil else { return }
        currentCropRect = initialCropRect
        close()
        delegate?.cropEditorDidCancel(self)
    }

    @objc func doneTapped() {
        guard let panel, panel.attachedSheet == nil, let canvasView else { return }
        commitPendingInteractions()
        let finalRect = canvasView.computeFinalCropRect()
        currentCropRect = finalRect
        guard delegate?.cropEditorDidConfirm(self, cropRect: finalRect) == true else {
            let alert = AlertFactory.make(style: .warning, messageText: L("crop.apply_failed"))
            alert.beginSheetModal(for: panel, completionHandler: nil)
            return
        }
        close()
    }

    @objc func resetTapped() {
        commitPendingInteractions()
        currentCropRect = .full
        canvasView?.initializeFromCropRect(currentCropRect)
        switchToolbarMode(to: .correction)
        syncToolbarState(to: currentCropRect)
        recordCurrentState()
        updateRevertButtonVisibility()
    }

    @objc func flipTapped() {
        commitPendingInteractions()
        currentCropRect = CropGeometry.cropRectAfterFlip(currentCropRect)
        canvasView?.initializeFromCropRect(currentCropRect)
        syncToolbarState(to: currentCropRect)
        recordCurrentState()
        updateRevertButtonVisibility()
    }

    @objc func rotate90Tapped() {
        commitPendingInteractions()
        handleRotate90()
        recordCurrentState()
        updateRevertButtonVisibility()
    }

    @objc func undoTapped() {
        commitPendingInteractions()
        guard let state = history?.undo() else { return }
        applyHistoryState(state)
    }

    @objc func redoTapped() {
        commitPendingInteractions()
        guard let state = history?.redo() else { return }
        applyHistoryState(state)
    }

    @objc func correctionModeTapped() {
        switchToolbarMode(to: .correction)
    }

    @objc func aspectRatioModeTapped() {
        switchToolbarMode(to: .aspectRatio)
    }

    func switchToolbarMode(to mode: ToolbarMode) {
        guard let toolbarView, toolbarView.currentToolbarMode != mode else { return }
        toolbarView.setMode(mode)
        defaults.set(mode.rawValue, forKey: AppConstants.cropEditorLastToolbarModeKey)
        updateModeButtonsAppearance()
    }

    func updateModeButtonsAppearance() {
        guard let modeButtons, let currentMode = toolbarView?.currentToolbarMode else { return }
        modeButtons.correction.setAccessibilitySelected(currentMode == .correction)
        modeButtons.aspectRatio.setAccessibilitySelected(currentMode == .aspectRatio)
        modeButtons.correction.contentTintColor = currentMode == .correction ? .labelColor : .secondaryLabelColor
        modeButtons.aspectRatio.contentTintColor = currentMode == .aspectRatio ? .labelColor : .secondaryLabelColor
    }

    func restoreSavedToolbarMode() -> ToolbarMode {
        let key = AppConstants.cropEditorLastToolbarModeKey
        if let saved = defaults.string(forKey: key),
           let mode = ToolbarMode(rawValue: saved) {
            return mode
        }
        return .aspectRatio
    }
}

// MARK: - History & Toolbar State

extension CropEditorPanelController {

    // MARK: - History Helpers

    func applyHistoryState(_ state: CropRect) {
        currentCropRect = state
        canvasView?.initializeFromCropRect(state)
        syncToolbarState(to: state)
        updateRevertButtonVisibility()
        updateUndoRedoButtons()
    }

    func recordCurrentState() {
        history?.record(currentCropRect)
        updateUndoRedoButtons()
    }

    func updateUndoRedoButtons() {
        guard let history else { return }
        let canUndo = history.canUndo
        let canRedo = history.canRedo
        undoButton?.isEnabled = canUndo
        redoButton?.isEnabled = canRedo
        undoButton?.contentTintColor = canUndo ? .labelColor : .tertiaryLabelColor
        redoButton?.contentTintColor = canRedo ? .labelColor : .tertiaryLabelColor
    }

    // MARK: - Toolbar Sync

    func syncToolbarState(to cropRect: CropRect) {
        toolbarView?.syncAngles(
            straighten: cropRect.straightenAngle,
            verticalPerspective: cropRect.verticalPerspective,
            horizontalPerspective: cropRect.horizontalPerspective
        )
        // プリセットなし（nil）はフリー。選択表示を残すとリサイズの挙動と食い違う
        toolbarView?.updateAspectRatioSelection(
            AspectRatioPreset.from(presetName: cropRect.aspectRatioPreset) ?? .free
        )
        toolbarView?.updateShapeSelection(cropRect.shape)
        toolbarView?.setCornersLinked(cropRect.cornersLinked)
        toolbarView?.updateShapeAspectOrientation(currentAspectOrientation(cropRect))
    }

    /// 現在のクロップ領域のアスペクト比の向きを判定
    func currentAspectOrientation(_ cropRect: CropRect) -> CropGeometry.AspectOrientation {
        let imageSize = effectiveImageSize(for: cropRect)
        let pixelWidth = cropRect.width * imageSize.width
        let pixelHeight = cropRect.height * imageSize.height
        if GeometryUtils.isApproximatelyEqual(pixelWidth, pixelHeight) {
            return .square
        }
        return pixelWidth > pixelHeight ? .landscape : .portrait
    }

    // MARK: - Revert Button Visibility

    func updateRevertButtonVisibility() {
        let shouldShow = !currentCropRect.isEffectivelyEqual(to: .full)
        if let revertButton, shouldShow == revertButton.isHidden {
            revertButton.isHidden = !shouldShow
            revertButton.superview?.isHidden = !shouldShow
        }
        updateDoneButtonAppearance()
    }

    private func updateDoneButtonAppearance() {
        guard let panel, let donePillContainer else { return }
        // パネルの変更通知の時点では、子ビューに新しい外観が伝わっていないことがある。
        let appearance = panel.effectiveAppearance
        let hasChanges = !currentCropRect.isEffectivelyEqual(to: initialCropRect)
        if hasChanges {
            if #available(macOS 26, *) {
                donePillContainer.subviews.first(where: { $0 is NSGlassEffectView })?.removeFromSuperview()
            }
            appearance.performAsCurrentDrawingAppearance {
                donePillContainer.layer?.backgroundColor = NSColor.systemGreen.cgColor
            }
            doneButton?.contentTintColor = .white // 緑背景上では白固定
        } else {
            updatePill(donePillContainer, appearance: appearance)
            doneButton?.contentTintColor = .labelColor
        }
    }

}

// MARK: - Appearance

extension CropEditorPanelController {

    private func installEditorBackground(on panel: NSPanel, in content: NSView) {
        panel.installPanelBackground(in: content, defaults: defaults, kind: .editor) { [weak self, weak panel] active in
            guard let self, self.panel === panel else { return }
            applyGlass(active)
        }
    }

    func applyGlass(_ active: Bool) {
        glassActive = active
        updateAppearanceDependentColors()
    }

    private func updatePill(_ container: NSView, appearance: NSAppearance) {
        if #available(macOS 26, *) {
            let existing = container.subviews.first { $0 is NSGlassEffectView }
            if glassActive {
                container.layer?.backgroundColor = NSColor.clear.cgColor
                if existing == nil {
                    let glass = NSGlassEffectView(frame: container.bounds)
                    glass.cornerRadius = AppConstants.cropEditorPillCornerRadius
                    glass.autoresizingMask = [.width, .height]
                    container.addSubview(glass, positioned: .below, relativeTo: nil)
                }
                return
            }
            existing?.removeFromSuperview()
        }
        container.layer?.backgroundColor = Self.pillBackgroundCGColor(for: appearance)
    }

    private func installAppearanceObserver(on panel: NSPanel) {
        appearanceObserver = panel.observe(\.effectiveAppearance) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.updateAppearanceDependentColors()
            }
        }
    }

    func removeAppearanceObserver() {
        appearanceObserver?.invalidate()
        appearanceObserver = nil
    }

    private func updateAppearanceDependentColors() {
        guard let panel else { return }
        let appearance = panel.effectiveAppearance
        appearance.performAsCurrentDrawingAppearance {
            for container in pillContainers {
                updatePill(container, appearance: appearance)
            }
            let sepColor = Self.separatorCGColor()
            for separator in separatorViews {
                separator.layer?.backgroundColor = sepColor
            }
            // トップバー・パネル背景色の再適用
            let toolbarBg = glassActive ? NSColor.clear : Self.toolbarBackgroundColor(for: appearance)
            topBarView?.layer?.backgroundColor = toolbarBg.cgColor
            toolbarView?.layer?.backgroundColor = toolbarBg.cgColor
            panel.backgroundColor = toolbarBg
            // donePillContainerは状態依存のため updateDoneButtonAppearance で再適用
            updateDoneButtonAppearance()
        }
    }

}

// MARK: - NSWindowDelegate

extension CropEditorPanelController: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) {
        guard let panel, notification.object as? NSWindow === panel else { return }
        cancelTapped()
    }
}
