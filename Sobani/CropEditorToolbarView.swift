import Cocoa

// MARK: - Enums

enum ToolbarMode: String {
    case correction   // デフォルト: モードボタン + ルーラーダイヤル
    case aspectRatio  // アスペクト比セレクターのみ
}

enum StraightenMode: CaseIterable {
    case straighten              // 水平傾き補正
    case verticalPerspective     // 垂直パース補正
    case horizontalPerspective   // 水平パース補正

    var symbolName: String {
        switch self {
        case .straighten: return "circle.and.line.horizontal"
        case .verticalPerspective: return "trapezoid.and.line.vertical"
        case .horizontalPerspective: return "trapezoid.and.line.horizontal"
        }
    }

    var localizationKey: String {
        switch self {
        case .straighten: return "crop_editor.straighten"
        case .verticalPerspective: return "crop_editor.vertical_perspective"
        case .horizontalPerspective: return "crop_editor.horizontal_perspective"
        }
    }
}

// MARK: - CropEditorToolbarView

/// クロップエディタ下部ツールバー（iPhone風 2モード切替）
@MainActor
final class CropEditorToolbarView: NSView {

    // MARK: - Constants

    private static let modeButtonSize: CGFloat = 36
    private static let modeButtonSpacing: CGFloat = 16
    private static let toolbarTopMargin: CGFloat = 16
    private static let toolbarRowSpacing: CGFloat = 16

    // MARK: - Callbacks

    var onStraightenAngleChanged: ((CGFloat) -> Void)?
    var onAspectRatioSelected: ((AspectRatioPreset) -> Void)?
    var onSliderDragEnded: (() -> Void)?
    var onShapeSelected: ((CropShape) -> Void)?
    var onCornersLinkedToggled: ((Bool) -> Void)?

    // MARK: - State

    private var toolbarMode: ToolbarMode = .aspectRatio
    private var straightenMode: StraightenMode = .straighten

    private var modeAngles: [StraightenMode: CGFloat] = [
        .straighten: 0,
        .verticalPerspective: 0,
        .horizontalPerspective: 0
    ]

    // MARK: - Subviews

    private var sliderView: StraightenSliderView?
    private var selectorView: AspectRatioSelectorView?
    private var shapeSelectorView: CropShapeSelectorView?
    private var modeButtonViews: [ModeButtonView] = []

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupSubviews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupSubviews()
    }

    // MARK: - Setup

    private func setupSubviews() {
        wantsLayer = true
        layer?.backgroundColor = CropEditorPanelController.toolbarBackgroundCGColor()

        // ルーラーダイヤル（上部。初期モードが .aspectRatio のため非表示で開始）
        let slider = StraightenSliderView(frame: .zero)
        slider.onAngleChanged = { [weak self] angle in
            self?.handleSliderAngleChanged(angle)
        }
        slider.onDragEnded = { [weak self] in
            self?.onSliderDragEnded?()
        }
        slider.isHidden = toolbarMode != .correction
        addSubview(slider)
        sliderView = slider

        // アスペクト比セレクター
        let selector = AspectRatioSelectorView(frame: .zero)
        selector.onPresetSelected = { [weak self] preset in
            self?.onAspectRatioSelected?(preset)
        }
        selector.isHidden = toolbarMode != .aspectRatio
        addSubview(selector)
        selectorView = selector

        // 形状セレクター
        let shapeSelector = CropShapeSelectorView(frame: .zero)
        shapeSelector.onShapeSelected = { [weak self] shape in
            self?.onShapeSelected?(shape)
        }
        shapeSelector.onCornersLinkedToggled = { [weak self] linked in
            self?.onCornersLinkedToggled?(linked)
        }
        shapeSelector.isHidden = toolbarMode != .aspectRatio
        addSubview(shapeSelector)
        shapeSelectorView = shapeSelector

        // モードボタン行（下部）
        let created = createModeButtonViews()
        for view in created {
            view.isHidden = toolbarMode != .correction
            addSubview(view)
        }
        modeButtonViews = created

        updateModeButtonViews()
    }

    private struct ModeButtonSpec {
        let symbol: String
        let tooltip: String
        let mode: StraightenMode
    }

    private func createModeButtonViews() -> [ModeButtonView] {
        let specs: [ModeButtonSpec] = StraightenMode.allCases.map { mode in
            ModeButtonSpec(symbol: mode.symbolName, tooltip: L(mode.localizationKey), mode: mode)
        }

        return specs.map { spec in
            let view = ModeButtonView(symbolName: spec.symbol)
            view.toolTip = spec.tooltip
            view.onClick = { [weak self] in
                self?.switchStraightenMode(to: spec.mode)
            }
            return view
        }
    }

    // MARK: - Layout

    override func layout() {
        super.layout()

        switch toolbarMode {
        case .correction:
            layoutCorrectionMode()
        case .aspectRatio:
            layoutAspectRatioMode()
        }
    }

    private func switchStraightenMode(to mode: StraightenMode) {
        sliderView?.commitPendingInteraction()
        let result = Self.resolveModeSwitchAngle(
            targetMode: mode, currentMode: straightenMode, modeAngles: modeAngles
        )
        if result.shouldReset {
            modeAngles = Self.anglesAfterReset(modeAngles, resettingMode: mode)
            sliderView?.stopFadeTrail()
            sliderView?.setAngleSilently(0)
            updateModeButtonViews()
            onStraightenAngleChanged?(0)
            onSliderDragEnded?()
            return
        }
        straightenMode = mode
        sliderView?.stopFadeTrail()
        sliderView?.setAngleSilently(result.newAngle)
        updateModeButtonViews()
        needsLayout = true
    }

    // MARK: - Slider Callback

    private func handleSliderAngleChanged(_ angle: CGFloat) {
        modeAngles = Self.anglesAfterSliderChange(modeAngles, currentMode: straightenMode, newAngle: angle)
        onStraightenAngleChanged?(angle)
        updateModeButtonViews()
    }

    // MARK: - Helpers

    private func angleForMode(_ mode: StraightenMode) -> CGFloat {
        modeAngles[mode, default: 0]
    }

    // MARK: - Public API

    var currentToolbarMode: ToolbarMode {
        toolbarMode
    }

    var currentStraightenMode: StraightenMode {
        straightenMode
    }

    /// 傾き補正スライダーをドラッグ・慣性・スクロールで操作中か
    var isStraightenSliderInteracting: Bool {
        sliderView?.isInteracting ?? false
    }

    func setMode(_ mode: ToolbarMode) {
        guard mode != toolbarMode else { return }
        sliderView?.commitPendingInteraction()
        toolbarMode = mode
        needsLayout = true
    }

    /// 進行中のスライダー慣性・スクロール記録を確定させる
    func commitPendingSliderInteraction() {
        sliderView?.commitPendingInteraction()
    }

    func resetStraightenAngle() {
        modeAngles = Self.anglesAfterFullReset()
        sliderView?.reset()
        updateModeButtonViews()
    }

    func updateAspectRatioSelection(_ preset: AspectRatioPreset) {
        selectorView?.updateSelection(preset)
    }

    func updateShapeSelection(_ shape: CropShape) {
        shapeSelectorView?.selectedShape = shape
    }

    func setCornersLinked(_ linked: Bool) {
        shapeSelectorView?.setCornersLinked(linked)
    }

    func updateShapeAspectOrientation(_ orientation: CropGeometry.AspectOrientation) {
        shapeSelectorView?.updateAspectOrientation(orientation)
    }

    func cleanup() {
        sliderView?.stopTimers()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = CropEditorPanelController.toolbarBackgroundCGColor()
    }

    /// 全モードの角度を一括同期する（初期化・Undo/Redo共通）
    func syncAngles(
        straighten: CGFloat, verticalPerspective: CGFloat, horizontalPerspective: CGFloat
    ) {
        sliderView?.cancelPendingInteraction()
        modeAngles = Self.buildSyncedAngles(
            straighten: straighten,
            verticalPerspective: verticalPerspective,
            horizontalPerspective: horizontalPerspective
        )
        sliderView?.setAngleSilently(angleForMode(straightenMode))
        updateModeButtonViews()
    }

    // MARK: - Testable Static Methods

    /// モード切替時の角度を決定する
    /// - Returns: (newAngle, shouldReset) — newAngle: スライダーに設定すべき角度, shouldReset: リセット操作かどうか
    nonisolated static func resolveModeSwitchAngle(
        targetMode: StraightenMode,
        currentMode: StraightenMode,
        modeAngles: [StraightenMode: CGFloat]
    ) -> (newAngle: CGFloat, shouldReset: Bool) {
        if targetMode == currentMode {
            return (0, true)
        }
        return (modeAngles[targetMode, default: 0], false)
    }

    /// 全モードの角度を一括更新した新しい辞書を返す
    nonisolated static func buildSyncedAngles(
        straighten: CGFloat,
        verticalPerspective: CGFloat,
        horizontalPerspective: CGFloat
    ) -> [StraightenMode: CGFloat] {
        [
            .straighten: straighten,
            .verticalPerspective: verticalPerspective,
            .horizontalPerspective: horizontalPerspective
        ]
    }

    /// 指定モードの角度をリセットした新しい辞書を返す
    nonisolated static func anglesAfterReset(
        _ modeAngles: [StraightenMode: CGFloat],
        resettingMode: StraightenMode
    ) -> [StraightenMode: CGFloat] {
        var result = modeAngles
        result[resettingMode] = 0
        return result
    }

    /// 全モードの角度をリセットした辞書を返す
    nonisolated static func anglesAfterFullReset() -> [StraightenMode: CGFloat] {
        [
            .straighten: 0,
            .verticalPerspective: 0,
            .horizontalPerspective: 0
        ]
    }

    /// スライダー角度変更時に更新された辞書を返す
    nonisolated static func anglesAfterSliderChange(
        _ modeAngles: [StraightenMode: CGFloat],
        currentMode: StraightenMode,
        newAngle: CGFloat
    ) -> [StraightenMode: CGFloat] {
        var result = modeAngles
        result[currentMode] = newAngle
        return result
    }
}

// MARK: - Layout

extension CropEditorToolbarView {

    private func layoutCorrectionMode() {
        // 上段: モードボタン（上端から16pt）
        let buttonY = bounds.height - Self.modeButtonSize - Self.toolbarTopMargin
        // 下段: ルーラー（モードボタンから16pt下）
        let rulerY = buttonY - Self.toolbarRowSpacing - AppConstants.cropEditorRulerHeight

        // ボタン行: 選択中ボタンが中央に来るようにオフセット
        let modes = StraightenMode.allCases
        let selectedIndex = CGFloat(modes.firstIndex(of: straightenMode) ?? 0)
        let startX = bounds.midX - Self.modeButtonSize / 2
            - selectedIndex * (Self.modeButtonSize + Self.modeButtonSpacing)

        for (index, buttonView) in modeButtonViews.enumerated() {
            let buttonX = startX + CGFloat(index) * (Self.modeButtonSize + Self.modeButtonSpacing)
            buttonView.frame = NSRect(
                x: buttonX, y: buttonY, width: Self.modeButtonSize, height: Self.modeButtonSize)
            buttonView.isHidden = false
        }

        // ルーラーダイヤル（下部）
        sliderView?.frame = NSRect(
            x: 0,
            y: rulerY,
            width: bounds.width,
            height: AppConstants.cropEditorRulerHeight
        )
        sliderView?.isHidden = false

        // セレクターを隠す
        selectorView?.isHidden = true
        shapeSelectorView?.isHidden = true
    }

    private func layoutAspectRatioMode() {
        // モードボタン・ルーラーを隠す
        for buttonView in modeButtonViews {
            buttonView.isHidden = true
        }
        sliderView?.isHidden = true

        let shapeHeight = CropShapeSelectorView.viewHeight
        let selectorHeight = AspectRatioSelectorView.viewHeight

        // 上段: 形状セレクタ（上端から16pt）
        let shapeY = bounds.height - shapeHeight - Self.toolbarTopMargin
        shapeSelectorView?.frame = NSRect(x: 0, y: shapeY, width: bounds.width, height: shapeHeight)
        shapeSelectorView?.isHidden = false

        // 下段: アスペクト比セレクタ（形状セレクタから16pt下）
        let selectorY = shapeY - Self.toolbarRowSpacing - selectorHeight
        selectorView?.frame = NSRect(
            x: 0, y: selectorY, width: bounds.width, height: selectorHeight)
        selectorView?.isHidden = false
    }
}

// MARK: - Button Management

extension CropEditorToolbarView {

    private func updateModeButtonViews() {
        let modes = StraightenMode.allCases
        for (index, buttonView) in modeButtonViews.enumerated() {
            guard index < modes.count else { continue }
            let newSelected = modes[index] == straightenMode
            let newAngle = angleForMode(modes[index])
            if buttonView.isSelected != newSelected {
                buttonView.isSelected = newSelected
            }
            if !GeometryUtils.isApproximatelyEqual(buttonView.angle, newAngle) {
                buttonView.angle = newAngle
            }
        }
    }
}

// MARK: - ModeButtonView

/// iPhone風プログレスアーク付きモードボタン
private class ModeButtonView: NSView {
    private static let inset: CGFloat = 2
    private static let iconPointSize: CGFloat = 16
    private static let arcLineWidth: CGFloat = 2.0
    private static let baseCircleLineWidth: CGFloat = 1.5
    private static let angleFontSize: CGFloat = 13
    private static let unselectedCircleAlpha: CGFloat = 0.5
    private static let progressTrackAlpha: CGFloat = 0.3

    var symbolName: String
    private var cachedIcon: NSImage?

    var angle: CGFloat = 0 {
        didSet {
            if !GeometryUtils.isApproximatelyEqual(angle, oldValue) {
                needsDisplay = true
            }
        }
    }

    var isSelected: Bool = false {
        didSet {
            if isSelected != oldValue {
                cachedIcon = nil
                needsDisplay = true
            }
        }
    }

    var onClick: (() -> Void)?

    init(symbolName: String) {
        self.symbolName = symbolName
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds.insetBy(dx: Self.inset, dy: Self.inset)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(rect.width, rect.height) / 2
        let ellipseRect = CGRect(
            x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        let roundedAngle = angle.isFinite ? (Int(exactly: angle.rounded()) ?? 0) : 0
        if roundedAngle == 0 {
            // 値=0: サークル全体を描画
            let baseColor: NSColor = isSelected
                ? .labelColor : .secondaryLabelColor.withAlphaComponent(Self.unselectedCircleAlpha)
            let baseWidth: CGFloat = isSelected ? Self.arcLineWidth : Self.baseCircleLineWidth
            context.setStrokeColor(baseColor.cgColor)
            context.setLineWidth(baseWidth)
            context.addEllipse(in: ellipseRect)
            context.strokePath()

            // 選択中の背景
            if isSelected {
                let isDark = NSAppearance.currentDrawing().isDark
                if isDark {
                    let darkAlpha = AppConstants.cropEditorModeButtonSelectedDarkAlpha
                    context.setFillColor(NSColor(white: 1.0, alpha: darkAlpha).cgColor)
                } else {
                    context.setFillColor(NSColor.white.cgColor)
                }
                context.fillEllipse(in: ellipseRect)
            }

            // アイコン表示
            drawIcon(at: center)
        } else {
            // 値≠0: 薄いベースライン + プログレスアーク
            context.setStrokeColor(
                NSColor.secondaryLabelColor.withAlphaComponent(Self.progressTrackAlpha).cgColor
            )
            context.setLineWidth(Self.arcLineWidth)
            context.addEllipse(in: ellipseRect)
            context.strokePath()

            // プログレスアーク
            let proportion = min(abs(angle) / AppConstants.straightenMaxAngle, 1.0)
            let arcAngle = proportion * CGFloat.pi * 2
            let arcColor: NSColor = angle > 0 ? .systemOrange : .labelColor

            context.setStrokeColor(arcColor.cgColor)
            context.setLineWidth(Self.arcLineWidth)
            context.setLineCap(.round)
            let startAngle = CGFloat.pi / 2
            let endAngle = startAngle - arcAngle
            context.addArc(
                center: center, radius: radius,
                startAngle: startAngle, endAngle: endAngle, clockwise: true)
            context.strokePath()

            // 数値テキスト表示
            let textColor: NSColor = roundedAngle > 0 ? .systemOrange : .labelColor
            let text = "\(roundedAngle)"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(
                    ofSize: Self.angleFontSize, weight: .semibold),
                .foregroundColor: textColor
            ]
            let attrString = NSAttributedString(string: text, attributes: attrs)
            let size = attrString.size()
            let drawPoint = NSPoint(
                x: center.x - size.width / 2,
                y: center.y - size.height / 2
            )
            attrString.draw(at: drawPoint)
        }
    }

    private func drawIcon(at center: CGPoint) {
        let iconColor: NSColor = isSelected ? .labelColor : .secondaryLabelColor
        let icon: NSImage
        if let cached = cachedIcon {
            icon = cached
        } else {
            guard let baseImage = NSImage(
                systemSymbolName: symbolName, accessibilityDescription: nil) else { return }
            let colorConfig = NSImage.SymbolConfiguration(paletteColors: [iconColor])
            let sizeConfig = NSImage.SymbolConfiguration(
                pointSize: Self.iconPointSize, weight: .medium)
            let config = sizeConfig.applying(colorConfig)
            icon = baseImage.withSymbolConfiguration(config) ?? baseImage
            cachedIcon = icon
        }
        let imageSize = icon.size
        let imageRect = NSRect(
            x: center.x - imageSize.width / 2,
            y: center.y - imageSize.height / 2,
            width: imageSize.width,
            height: imageSize.height
        )
        icon.draw(in: imageRect)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cachedIcon = nil
        needsDisplay = true
    }
}
