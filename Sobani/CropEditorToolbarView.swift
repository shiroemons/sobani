import Cocoa

// MARK: - Enums

enum ToolbarMode: String {
    case correction   // デフォルト: モードボタン + ルーラーダイヤル
    case aspectRatio  // アスペクト比セレクターのみ
}

enum StraightenMode: Int, CaseIterable {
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

    // MARK: - Subviews

    private let sliderView = StraightenSliderView(frame: .zero)
    private lazy var selectorView = AspectRatioSelectorView(frame: bounds)
    private lazy var shapeSelectorView = CropShapeSelectorView(frame: bounds)
    private lazy var modeButtonViews = createModeButtonViews()
    private var selectedModeButton: ModeButtonView { modeButtonViews[straightenMode.rawValue] }

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupSubviews()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        // 操作先とコールバックはインスタンスごとに再構成する。
        subviews = []
        setupSubviews()
    }

    // MARK: - Setup

    private func setupSubviews() {
        wantsLayer = true
        updateBackgroundColor()

        // ルーラーダイヤル（上部。初期モードが .aspectRatio のため非表示で開始）
        sliderView.onAngleChanged = { [weak self] angle in
            self?.handleSliderAngleChanged(angle)
        }
        sliderView.onDragEnded = { [weak self] in
            self?.onSliderDragEnded?()
        }
        sliderView.isHidden = toolbarMode != .correction
        addSubview(sliderView)

        // アスペクト比セレクター
        // 初回レイアウト前にも内部のスタックがボタンを収められる幅を渡す。
        selectorView.onPresetSelected = { [weak self] preset in
            self?.onAspectRatioSelected?(preset)
        }
        selectorView.isHidden = toolbarMode != .aspectRatio
        addSubview(selectorView)

        // 形状セレクター
        shapeSelectorView.onShapeSelected = { [weak self] shape in
            self?.onShapeSelected?(shape)
        }
        shapeSelectorView.onCornersLinkedToggled = { [weak self] linked in
            self?.onCornersLinkedToggled?(linked)
        }
        shapeSelectorView.isHidden = toolbarMode != .aspectRatio
        addSubview(shapeSelectorView)

        // モードボタン行（下部）
        for view in modeButtonViews {
            view.isHidden = toolbarMode != .correction
            addSubview(view)
        }
        selectedModeButton.isSelected = true
    }

    private func createModeButtonViews() -> [ModeButtonView] {
        StraightenMode.allCases.map { mode in
            let label = L(mode.localizationKey)
            let view = ModeButtonView(symbolName: mode.symbolName)
            view.toolTip = label
            view.setAccessibilityLabel(label)
            view.onClick = { [weak self] in
                self?.switchStraightenMode(to: mode)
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
        if mode == straightenMode {
            sliderView.reset()
            onSliderDragEnded?()
            return
        }
        sliderView.commitPendingInteraction()
        selectedModeButton.isSelected = false
        straightenMode = mode
        selectedModeButton.isSelected = true
        sliderView.stopFadeTrail()
        sliderView.setAngleSilently(selectedModeButton.angle)
        needsLayout = true
    }

    // MARK: - Slider Callback

    private func handleSliderAngleChanged(_ angle: CGFloat) {
        selectedModeButton.angle = angle
        onStraightenAngleChanged?(angle)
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
        sliderView.isInteracting
    }

    func setMode(_ mode: ToolbarMode) {
        guard mode != toolbarMode else { return }
        sliderView.commitPendingInteraction()
        toolbarMode = mode
        needsLayout = true
    }

    /// 進行中のスライダー慣性・スクロール記録を確定させる
    func commitPendingSliderInteraction() {
        sliderView.commitPendingInteraction()
    }

    func updateAspectRatioSelection(_ preset: AspectRatioPreset) {
        selectorView.updateSelection(preset)
    }

    func updateShapeSelection(_ shape: CropShape) {
        shapeSelectorView.selectedShape = shape
    }

    func setCornersLinked(_ linked: Bool) {
        shapeSelectorView.setCornersLinked(linked)
    }

    func updateShapeAspectOrientation(_ orientation: CropGeometry.AspectOrientation) {
        shapeSelectorView.updateAspectOrientation(orientation)
    }

    func cleanup() {
        sliderView.stopTimers()
        onStraightenAngleChanged = nil
        onAspectRatioSelected = nil
        onSliderDragEnded = nil
        onShapeSelected = nil
        onCornersLinkedToggled = nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackgroundColor()
    }

    private func updateBackgroundColor() {
        layer?.backgroundColor = CropEditorPanelController.toolbarBackgroundColor(for: effectiveAppearance).cgColor
    }

    /// 全モードの角度を一括同期する（初期化・Undo/Redo共通）
    func syncAngles(
        straighten: CGFloat, verticalPerspective: CGFloat, horizontalPerspective: CGFloat
    ) {
        sliderView.cancelPendingInteraction()
        modeButtonViews[StraightenMode.straighten.rawValue].angle = straighten
        modeButtonViews[StraightenMode.verticalPerspective.rawValue].angle = verticalPerspective
        modeButtonViews[StraightenMode.horizontalPerspective.rawValue].angle = horizontalPerspective
        sliderView.setAngleSilently(selectedModeButton.angle)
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
        let selectedIndex = CGFloat(straightenMode.rawValue)
        let startX = bounds.midX - Self.modeButtonSize / 2
            - selectedIndex * (Self.modeButtonSize + Self.modeButtonSpacing)

        for (index, buttonView) in modeButtonViews.enumerated() {
            let buttonX = startX + CGFloat(index) * (Self.modeButtonSize + Self.modeButtonSpacing)
            buttonView.frame = NSRect(
                x: buttonX, y: buttonY, width: Self.modeButtonSize, height: Self.modeButtonSize)
            buttonView.isHidden = false
        }

        // ルーラーダイヤル（下部）
        sliderView.frame = NSRect(
            x: 0,
            y: rulerY,
            width: bounds.width,
            height: AppConstants.cropEditorRulerHeight
        )
        sliderView.isHidden = false

        // セレクターを隠す
        selectorView.isHidden = true
        shapeSelectorView.isHidden = true
    }

    private func layoutAspectRatioMode() {
        // モードボタン・ルーラーを隠す
        for buttonView in modeButtonViews {
            buttonView.isHidden = true
        }
        sliderView.isHidden = true

        let shapeHeight = CropShapeSelectorView.viewHeight
        let selectorHeight = AspectRatioSelectorView.viewHeight

        // 上段: 形状セレクタ（上端から16pt）
        let shapeY = bounds.height - shapeHeight - Self.toolbarTopMargin
        shapeSelectorView.frame = NSRect(x: 0, y: shapeY, width: bounds.width, height: shapeHeight)
        shapeSelectorView.isHidden = false

        // 下段: アスペクト比セレクタ（形状セレクタから16pt下）
        let selectorY = shapeY - Self.toolbarRowSpacing - selectorHeight
        selectorView.frame = NSRect(
            x: 0, y: selectorY, width: bounds.width, height: selectorHeight)
        selectorView.isHidden = false
    }
}

// MARK: - ModeButtonView

/// iPhone風プログレスアーク付きモードボタン
private final class ModeButtonView: NSButton {
    private static let inset: CGFloat = 2
    private static let iconPointSize: CGFloat = 16
    private static let arcLineWidth: CGFloat = 2.0
    private static let baseCircleLineWidth: CGFloat = 1.5
    private static let angleFontSize: CGFloat = 13
    private static let unselectedCircleAlpha: CGFloat = 0.5
    private static let progressTrackAlpha: CGFloat = 0.3

    private let symbolName: String
    private var cachedIcon: NSImage?

    var angle: CGFloat = 0 {
        didSet {
            angle = CropGeometry.clampStraightenAngle(angle)
            if !GeometryUtils.isApproximatelyEqual(angle, oldValue) {
                needsDisplay = true
            }
        }
    }

    var isSelected: Bool = false {
        didSet {
            if isSelected != oldValue {
                setAccessibilitySelected(isSelected)
                cachedIcon = nil
                needsDisplay = true
            }
        }
    }

    var onClick: (() -> Void)?

    init(symbolName: String) {
        self.symbolName = symbolName
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        focusRingType = .exterior
        target = self
        action = #selector(activate)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds.insetBy(dx: Self.inset, dy: Self.inset)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let radius = min(rect.width, rect.height) / 2
        let ellipseRect = CGRect(
            x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)

        let roundedAngle = Int(angle.rounded())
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

    override var focusRingMaskBounds: NSRect {
        bounds.insetBy(dx: Self.inset, dy: Self.inset)
    }

    override func drawFocusRingMask() {
        NSBezierPath(ovalIn: focusRingMaskBounds).fill()
    }

    @objc private func activate() {
        onClick?()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cachedIcon = nil
        needsDisplay = true
    }
}
