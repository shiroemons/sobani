import Cocoa

// MARK: - Crop Editor Canvas View

@MainActor
final class CropEditorCanvasView: NSView {

    // MARK: - Constants

    static let minZoom: CGFloat = 1.0
    static let maxZoom: CGFloat = 10.0
    static let zoomSensitivity: CGFloat = 0.02
    /// 編集表示用に保持する画像の長辺の上限（ピクセル）。巨大な画像を毎フレーム描画しないようにする
    static let displayImageMaxPixelSize: CGFloat = 2048

    // MARK: - Handle Position

    typealias HandlePosition = CropGeometry.ResizeHandle

    // MARK: - Drag State

    enum DragState {
        case idle
        case movingImage
        case resizingHandle(HandlePosition)
        case adjustingCornerRadius(CropGeometry.Corner)

        var isMovingImage: Bool {
            if case .movingImage = self { return true }
            return false
        }

        var isIdle: Bool {
            if case .idle = self { return true }
            return false
        }
    }

    // MARK: - Properties

    var cropRect: CropRect = .full {
        didSet {
            guard cropRect != oldValue else { return }
            needsDisplay = true
        }
    }
    var onCropRectChanged: ((CropRect) -> Void)?
    var onInteractionBegan: (() -> Void)?
    var onDragEnded: (() -> Void)?
    private(set) var displayImage: NSImage?
    private(set) var sourcePixels: CGSize = .zero

    var imageOffset: CGPoint = .zero
    var imageZoom: CGFloat = 1.0
    var dragState: DragState = .idle
    var dragStartPoint: NSPoint = .zero
    var dragStartCropRect: CropRect = .full
    var dragStartImageOffset: CGPoint = .zero
    var dragStartCropFrame: NSRect = .zero
    var activeDragCropFrame: NSRect?
    var dragStartImageDrawRect: NSRect = .zero
    let scrollEndDebouncer = Debouncer(delay: Debouncer.scrollEndSettleDelay)

    /// キャンバス外の操作（傾き補正スライダーのドラッグ・慣性・スクロール）で連続的に更新中か。
    /// false に戻したときに、落ち着いた状態を高品質で描き直す
    var isExternallyAdjusting = false {
        didSet {
            if oldValue, !isExternallyAdjusting {
                needsDisplay = true
            }
        }
    }

    /// ドラッグ・スクロールズーム・外部操作の最中か（毎フレームの描画負荷を抑えるため描画品質を下げる）
    var isInteracting: Bool {
        !dragState.isIdle || scrollEndDebouncer.isPending || isExternallyAdjusting
    }

    var cropShape: CropShape { cropRect.shape }
    var cornerRadii: CornerRadii { cropRect.cornerRadii }
    var cornersLinked: Bool { cropRect.cornersLinked }

    // MARK: - Setup

    /// 編集対象の画像を設定する。大きな画像は表示用に縮小したコピーを使う（座標計算はポイントサイズ基準のまま）
    func setImage(_ image: NSImage) {
        let source = CropImageSource.extractCGImage(from: image)
        sourcePixels = source.map { CGSize(width: $0.width, height: $0.height) } ?? image.size
        displayImage = Self.makeDisplayImage(from: image, source: source)
        needsDisplay = true
    }

    private static func makeDisplayImage(from image: NSImage, source: CGImage?) -> NSImage {
        guard let cgImage = source,
              CGFloat(max(cgImage.width, cgImage.height)) > displayImageMaxPixelSize,
              let downsampled = CropImageProcessor.applyFullCrop(
                to: cgImage, cropRect: .full, maxOutputPixelSize: displayImageMaxPixelSize
              ) else {
            return image
        }
        return NSImage(cgImage: downsampled, size: image.size)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        context.setFillColor(NSColor.black.cgColor)
        context.fill(bounds)

        let cropFrame: NSRect
        let imgDrawRect: NSRect
        if let activeDrag = activeDragCropFrame {
            cropFrame = activeDrag
            imgDrawRect = dragStartImageDrawRect
        } else {
            cropFrame = calculateCropFrameRect()
            imgDrawRect = calculateImageDrawRect(cropFrame: cropFrame)
        }
        guard cropFrame.width > 0, cropFrame.height > 0 else { return }

        // 形状パスを一度だけ計算（矩形は塗り分けで描くためパス不要）
        let shapePath: CGPath? = cropShape == .rectangle
            ? nil
            : CropGeometry.shapePath(cropShape, in: cropFrame, radii: cornerRadii)

        // 画像がキャンバス領域外に描画されないようクリッピング
        context.saveGState()
        context.clip(to: bounds)
        drawTransformedImage(context: context, imageDrawRect: imgDrawRect)
        context.restoreGState()
        drawOverlay(context: context, cropFrame: cropFrame, shapePath: shapePath)
        drawCropBorder(context: context, cropFrame: cropFrame, shapePath: shapePath)
        drawGrid(context: context, cropFrame: cropFrame, shapePath: shapePath)
        drawHandles(context: context, cropFrame: cropFrame)
        if cropShape == .roundedRectangle {
            drawCornerRadiusHandles(context: context, cropFrame: cropFrame)
        }
    }

    // MARK: - Coordinate Helpers

    func handleCornerPoint(
        for position: HandlePosition, cropFrame: NSRect
    ) -> NSPoint {
        switch position {
        case .topLeft: return NSPoint(x: cropFrame.minX, y: cropFrame.maxY)
        case .topRight: return NSPoint(x: cropFrame.maxX, y: cropFrame.maxY)
        case .bottomLeft: return NSPoint(x: cropFrame.minX, y: cropFrame.minY)
        case .bottomRight: return NSPoint(x: cropFrame.maxX, y: cropFrame.minY)
        case .top: return NSPoint(x: cropFrame.midX, y: cropFrame.maxY)
        case .bottom: return NSPoint(x: cropFrame.midX, y: cropFrame.minY)
        case .left: return NSPoint(x: cropFrame.minX, y: cropFrame.midY)
        case .right: return NSPoint(x: cropFrame.maxX, y: cropFrame.midY)
        }
    }

    // MARK: - Final Crop Rect

    /// 現在のズーム/オフセット状態から最終的な正規化 CropRect を計算
    func computeFinalCropRect() -> CropRect {
        // ハンドルリサイズや角丸ドラッグ中は cropRect 自体が最新値であり imageOffset は未同期のためそのまま返す
        switch dragState {
        case .resizingHandle, .adjustingCornerRadius:
            return cropRect
        case .idle, .movingImage:
            break
        }
        let cropFrame = calculateCropFrameRect()
        let imgRect = calculateImageDrawRect(cropFrame: cropFrame)
        guard imgRect.width > 0, imgRect.height > 0 else { return cropRect }

        let normalized = CropGeometry.viewRectToNormalizedCrop(
            cropFrame: cropFrame, imageRect: imgRect
        )

        return cropRect.with(
            x: normalized.x, y: normalized.y,
            width: normalized.width, height: normalized.height
        )
    }

    /// 待機中のスクロールズーム記録を即時確定させる
    func flushPendingScroll() {
        scrollEndDebouncer.flush()
    }

    // パネルを閉じた後も AppKit がビューを保持する間、画像と次の編集を切り離す。
    func cleanup() {
        cancelPendingInteraction()
        onCropRectChanged = nil
        onInteractionBegan = nil
        onDragEnded = nil
        isExternallyAdjusting = false
        displayImage = nil
        sourcePixels = .zero
    }

    private func cancelPendingInteraction() {
        scrollEndDebouncer.cancel()
        dragState = .idle
        activeDragCropFrame = nil
    }

    /// 幾何座標（x/y/width/height）・ズーム・オフセットを変えずに傾き・パース補正角のみを同期する
    func updateCorrectionAngles(
        straighten: CGFloat, verticalPerspective: CGFloat, horizontalPerspective: CGFloat
    ) {
        cropRect = cropRect.with(
            straightenAngle: straighten,
            verticalPerspective: verticalPerspective,
            horizontalPerspective: horizontalPerspective
        )
    }

    /// 幾何座標・ズーム・オフセットを変えずに角丸リンク状態のみを同期する
    func updateCornersLinked(_ linked: Bool) {
        cropRect = cropRect.with(cornersLinked: linked)
    }

    // MARK: - State Initialization

    /// 既存の CropRect からズーム/オフセットの初期状態を復元する
    /// コントローラから CropRect を反映するときは必ずこれを使う（ズームが残ったまま cropRect だけ差し替えると二重に効く）
    func initializeFromCropRect(_ rect: CropRect) {
        // 履歴の復元後に以前のドラッグイベントが届いても、復元した枠を上書きしない。
        cancelPendingInteraction()
        cropRect = rect
        imageZoom = Self.minZoom
        recalculateImageOffset()
        needsDisplay = true
    }

    /// パン・ズームの表示状態を cropRect に取り込み、ズーム 1 と対応するオフセットに戻す（見た目は変わらない）
    @discardableResult
    func commitViewTransformToCropRect() -> NSRect {
        cropRect = computeFinalCropRect()
        imageZoom = Self.minZoom
        return recalculateImageOffset()
    }

    /// cropRect に対応する imageOffset を再計算する（ズーム 1 を前提とする）
    @discardableResult
    func recalculateImageOffset() -> NSRect {
        let cropFrame = calculateCropFrameRect()
        guard cropFrame.width > 0, cropFrame.height > 0,
              cropRect.width > 0, cropRect.height > 0 else {
            imageOffset = .zero
            return .zero
        }
        let baseWidth = cropFrame.width / cropRect.width
        let baseHeight = cropFrame.height / cropRect.height
        let offsetX = baseWidth * (0.5 - cropRect.x) - cropFrame.width / 2
        let offsetY = baseHeight * (0.5 - cropRect.y) - cropFrame.height / 2
        imageOffset = CGPoint(x: offsetX, y: offsetY)
        return cropFrame
    }
}

// MARK: - Crop Frame & Image Rect Calculation

extension CropEditorCanvasView {

    /// 90° 回転を考慮した表示上の画像サイズ（ポイント）
    var effectiveImageSize: CGSize {
        guard let image = displayImage else { return .zero }
        return CropGeometry.effectiveSize(image.size, quarterTurns: cropRect.quarterTurns)
    }

    /// クロップ枠をキャンバス中央に配置
    func calculateCropFrameRect() -> NSRect {
        let effectiveSize = effectiveImageSize
        guard effectiveSize.width > 0, effectiveSize.height > 0 else {
            return .zero
        }

        // クロップ領域のアスペクト比を計算
        let cropAspect = (cropRect.width * effectiveSize.width)
            / max(cropRect.height * effectiveSize.height, AppConstants.normalizedTolerance)

        let availableRect = bounds.insetBy(
            dx: AppConstants.cropEditorCanvasPadding, dy: AppConstants.cropEditorCanvasPadding
        )
        guard availableRect.width > 0, availableRect.height > 0 else { return .zero }

        let frameWidth: CGFloat
        let frameHeight: CGFloat
        if cropAspect > availableRect.width / availableRect.height {
            frameWidth = availableRect.width
            frameHeight = frameWidth / cropAspect
        } else {
            frameHeight = availableRect.height
            frameWidth = frameHeight * cropAspect
        }

        return NSRect(
            x: availableRect.midX - frameWidth / 2,
            y: availableRect.midY - frameHeight / 2,
            width: frameWidth,
            height: frameHeight
        )
    }

    /// ズームとオフセットを考慮した画像の描画レクトを計算
    func calculateImageDrawRect(cropFrame: NSRect) -> NSRect {
        guard let image = displayImage, image.size.width > 0, image.size.height > 0 else {
            return .zero
        }

        // zoom=1.0でクロップ枠にちょうど画像全体が収まるスケールを基準にする
        let baseWidth = cropFrame.width / max(cropRect.width, AppConstants.normalizedTolerance)
        let baseHeight = cropFrame.height
            / max(cropRect.height, AppConstants.normalizedTolerance)

        let drawWidth = baseWidth * imageZoom
        let drawHeight = baseHeight * imageZoom

        // 画像中心 = クロップ枠中心 + オフセット
        let centerX = cropFrame.midX + imageOffset.x
        let centerY = cropFrame.midY + imageOffset.y

        return NSRect(
            x: centerX - drawWidth / 2,
            y: centerY - drawHeight / 2,
            width: drawWidth,
            height: drawHeight
        )
    }

}
