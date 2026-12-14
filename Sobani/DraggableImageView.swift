import Cocoa
import os.log

extension NSEvent {
    nonisolated static func scrollPoints(_ delta: CGFloat, isPrecise: Bool) -> CGFloat {
        isPrecise ? delta : delta * AppConstants.scrollPointsPerLine
    }

    var verticalScrollPoints: CGFloat {
        Self.scrollPoints(scrollingDeltaY, isPrecise: hasPreciseScrollingDeltas)
    }

    var verticalScrollLines: CGFloat {
        verticalScrollPoints / AppConstants.scrollPointsPerLine
    }
}

// MARK: - Draggable Image View

@MainActor
final class DraggableImageView: NSImageView {
    private let logger = Logger(category: "DraggableImageView")

    var aspectRatio: CGFloat = 1.0
    private var initialMouseInWindow: NSPoint = .zero
    private var dragStartScreenLocation: NSPoint = .zero
    private var isDraggingAll = false
    private var isSnapEnabled = false
    private var cachedOtherWindowFrames: [CGRect]?
    /// ドラッグ対象（一括ドラッグでは表示中の全ウィンドウ）と開始時の原点。
    /// mouseUp で実際に動いたウィンドウだけ位置変更を通知する。
    private var dragStartOrigins: [(imageView: DraggableImageView, origin: NSPoint)] = []
    var isFlippedHorizontally: Bool = false {
        didSet { needsLayout = true }
    }
    var rotationAngle: CGFloat = 0 {
        didSet {
            needsLayout = true
            onRotationChanged?()
        }
    }
    var onRotationChanged: (() -> Void)?
    var opacityLevel: CGFloat = 1.0 {
        didSet {
            if onOpacityChanged != nil {
                onOpacityChanged?()
            } else {
                alphaValue = opacityLevel
            }
        }
    }
    var onOpacityChanged: (() -> Void)?
    var scrollRotationHandler: ((CGFloat) -> Void)?
    var onMouseDown: (() -> Void)?
    var onDropImage: ((URL, Bool) -> Void)?
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onSizeChanged: (() -> Void)?
    var onPositionChanged: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    private(set) var cropRect: CropRect?
    // 復元時に描画できなかった範囲は、実表示には使わず再保存と再編集のために残す。
    private var unrenderedCrop: CropRect?
    var savedCrop: CropRect? { cropRect ?? unrenderedCrop }
    private(set) var originalImage: NSImage? {
        didSet { cachedSourceHasAlpha = nil }
    }
    var isAdjustmentPanelActive: Bool = false
    private var cachedAlphaMask: AlphaMask?
    private var alphaMaskBuildAttempted: Bool = false
    private var cachedSourceHasAlpha: Bool?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    weak var imageWindowDelegate: ImageWindowDelegate?

    /// 一括ドラッグ・一括リサイズ・スナップの対象にする、表示中のウィンドウ
    private var visibleImageWindows: [ImageWindow] {
        (imageWindowDelegate?.allImageWindows ?? []).filter { !$0.isHidden }
    }

    override func mouseDown(with event: NSEvent) {
        let moveAll = event.modifierFlags.contains(.option)
        if moveAll {
            imageWindowDelegate?.applyZOrderToWindows()
        } else {
            onMouseDown?()
        }
        if event.clickCount >= 2 {
            isDraggingAll = false
            dragStartOrigins = []
            if event.clickCount == 2 { onDoubleClick?() }
            return
        }
        isDraggingAll = moveAll
        isSnapEnabled = SnapSettings.isEnabled

        if isDraggingAll {
            guard let currentWindow = window else { return }
            dragStartScreenLocation = currentWindow.convertPoint(toScreen: event.locationInWindow)
            dragStartOrigins = visibleImageWindows.map { ($0.imageView, $0.window.frame.origin) }
        } else if let currentWindow = window {
            initialMouseInWindow = event.locationInWindow
            cachedOtherWindowFrames = visibleImageWindows
                .filter { $0.window !== currentWindow }
                .map { $0.window.frame }
            dragStartOrigins = [(self, currentWindow.frame.origin)]
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragStartOrigins.isEmpty else { return }
        if isDraggingAll, let currentWindow = window {
            let screenPoint = currentWindow.convertPoint(toScreen: event.locationInWindow)
            // ドラッグ開始点からの総移動量で計算し、毎フレームの丸め誤差の蓄積を防ぐ
            let totalDeltaX = screenPoint.x - dragStartScreenLocation.x
            let totalDeltaY = screenPoint.y - dragStartScreenLocation.y
            for target in dragStartOrigins {
                guard let targetWindow = target.imageView.window else { continue }
                targetWindow.setFrameOrigin(NSPoint(
                    x: target.origin.x + totalDeltaX,
                    y: target.origin.y + totalDeltaY
                ))
            }
        } else if let currentWindow = window {
            let current = event.locationInWindow
            let deltaX = current.x - initialMouseInWindow.x
            let deltaY = current.y - initialMouseInWindow.y
            var origin = currentWindow.frame.origin
            origin.x += deltaX
            origin.y += deltaY

            if isSnapEnabled {
                let proposedFrame = NSRect(origin: origin, size: currentWindow.frame.size)
                let otherFrames = cachedOtherWindowFrames ?? []
                let screenFrame = currentWindow.screen?.visibleFrame
                    ?? NSScreen.main?.visibleFrame
                    ?? NSRect(origin: .zero, size: AppConstants.fallbackScreenSize)
                let snap = SnapUtils.calculateSnap(
                    draggingFrame: proposedFrame,
                    otherFrames: otherFrames,
                    screenVisibleFrame: screenFrame
                )
                if !GeometryUtils.isApproximatelyZero(snap.deltaX) {
                    origin.x += snap.deltaX
                }
                if !GeometryUtils.isApproximatelyZero(snap.deltaY) {
                    origin.y += snap.deltaY
                }
            }

            currentWindow.setFrameOrigin(origin)
        }
    }

    override func mouseUp(with event: NSEvent) {
        isDraggingAll = false
        cachedOtherWindowFrames = nil
        // クリックだけで動いていないウィンドウには位置変更を通知しない
        let movedViews = dragStartOrigins.filter { target in
            guard let currentOrigin = target.imageView.window?.frame.origin else { return false }
            return Self.hasMoved(from: target.origin, to: currentOrigin)
        }
        dragStartOrigins = []
        for target in movedViews {
            target.imageView.onPositionChanged?()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let points = event.verticalScrollPoints
        guard points.isFinite, !GeometryUtils.isApproximatelyZero(points) else { return }
        if let handler = scrollRotationHandler {
            handler(points)
            return
        }
        let scaleFactor = Self.scaleFactor(fromScrollDelta: points)
        if event.modifierFlags.contains(.option) {
            for imageWindow in visibleImageWindows {
                resizeWindow(
                    imageWindow.window, imageView: imageWindow.imageView, scaleFactor: scaleFactor)
            }
        } else {
            guard let window = window else { return }
            resizeWindow(window, imageView: self, scaleFactor: scaleFactor)
        }
    }

    private func resizeWindow(
        _ window: NSWindow, imageView: DraggableImageView, scaleFactor: CGFloat) {
        // 丸めたウィンドウ中心ではなく画像の中心を基準にする（繰り返すと位置がずれていくため）
        let frames = Self.calculateResizedFrames(
            currentHeight: imageView.frame.height,
            scaleFactor: scaleFactor,
            aspectRatio: imageView.aspectRatio,
            rotationAngle: imageView.rotationAngle,
            imageCenter: CGPoint(
                x: window.frame.minX + imageView.frame.midX,
                y: window.frame.minY + imageView.frame.midY
            )
        )
        // 上限・下限クランプでサイズが変化していない場合は再描画・状態通知を省略する
        guard !GeometryUtils.isApproximatelyEqual(frames.imageViewFrame.height, imageView.frame.height)
            || !GeometryUtils.isApproximatelyEqual(frames.imageViewFrame.width, imageView.frame.width) else {
            return
        }
        window.setFrame(frames.windowFrame, display: false)
        imageView.frame = frames.imageViewFrame
        imageView.needsLayout = true
        imageView.onSizeChanged?()
    }

    override func layout() {
        super.layout()
        let transform = Self.imageTransform(
            rotationDegrees: rotationAngle,
            isFlipped: isFlippedHorizontally,
            boundsWidth: bounds.width,
            boundsHeight: bounds.height
        )
        layer?.setAffineTransform(transform)
    }

    // MARK: - Crop Support

    func restoreCrop(_ crop: CropRect?) {
        resetCrop()
        guard let crop, !applyCrop(crop) else { return }
        unrenderedCrop = crop
        if let size = image?.size, size.width > 0, size.height > 0 {
            aspectRatio = size.width / size.height
        }
    }

    @discardableResult
    func applyCrop(_ crop: CropRect, source: NSImage? = nil) -> Bool {
        guard let original = source ?? originalImage ?? image else { return false }
        guard let cgImage = Self.extractCGImage(from: original) else {
            logger.error("Failed to get CGImage from original image for crop")
            return false
        }
        guard let croppedCG = CropImageProcessor.applyFullCrop(to: cgImage, cropRect: crop) else {
            logger.error("CropImageProcessor.applyFullCrop returned nil")
            return false
        }
        // 描画に成功するまでは、直前のクロップと元画像を一緒に保つ。
        originalImage = original
        unrenderedCrop = nil
        cropRect = crop
        let croppedImage = NSImage(
            cgImage: croppedCG,
            size: NSSize(width: croppedCG.width, height: croppedCG.height))
        image = croppedImage
        if CGFloat(croppedCG.height) > 0 {
            aspectRatio = CGFloat(croppedCG.width) / CGFloat(croppedCG.height)
        }
        needsDisplay = true
        return true
    }

    /// 表示する画像そのものを差し替える（画像変更・ドロップ・デフォルトに戻す等）。
    ///
    /// 旧画像に対するクロップ範囲と元画像は新しい画像とは無関係なので破棄する。
    func replaceImage(_ newImage: NSImage) {
        unrenderedCrop = nil
        originalImage = nil
        cropRect = nil
        image = newImage
    }

    @discardableResult
    func setOriginalImage(_ newImage: NSImage) -> Bool {
        if let cropRect { return applyCrop(cropRect, source: newImage) }
        replaceImage(newImage)
        return true
    }

    func resetCrop() {
        unrenderedCrop = nil
        guard let originalImage else { return }
        replaceImage(originalImage)
        if originalImage.size.height > 0 {
            aspectRatio = originalImage.size.width / originalImage.size.height
        }
    }

    // MARK: - Testable Static Methods

    /// ドラッグの前後でウィンドウ原点が動いたか
    nonisolated static func hasMoved(from start: NSPoint, to end: NSPoint) -> Bool {
        !GeometryUtils.isApproximatelyEqual(start.x, end.x) || !GeometryUtils.isApproximatelyEqual(start.y, end.y)
    }

    /// スクロールデルタからスケールファクターを計算する。
    ///
    /// 指数関数にすることで +δ と −δ の拡大縮小が打ち消し合い（往復しても大きさがずれない）、
    /// 大きな負のデルタでも倍率が負にならない。
    nonisolated static func scaleFactor(fromScrollDelta points: CGFloat) -> CGFloat {
        exp(points * AppConstants.scrollScaleSensitivity)
    }

    /// リサイズ時のウィンドウフレームと画像ビューフレームを計算する（画像の中心を固定）
    nonisolated static func calculateResizedFrames(
        currentHeight: CGFloat, scaleFactor: CGFloat, aspectRatio: CGFloat,
        rotationAngle: CGFloat, imageCenter: CGPoint,
        minHeight: CGFloat = AppConstants.minImageHeight,
        maxHeight: CGFloat = AppConstants.maxImageHeight
    ) -> (windowFrame: NSRect, imageViewFrame: NSRect) {
        let newSize = ImageWindow.clampedImageSize(
            height: currentHeight * scaleFactor, aspectRatio: aspectRatio,
            minHeight: minHeight, maxHeight: maxHeight
        )
        return ImageWindow.anchoredFrames(imageCenter: imageCenter, imageSize: newSize, rotationAngle: rotationAngle)
    }

    /// 回転・反転のアフィン変換を計算する（中心基準）。
    ///
    /// 先に左右反転し、その後に回転する。反転の有無にかかわらず、見た目の傾きは
    /// ダイアルに表示される角度（時計回り `rotationDegrees` 度）と一致する。
    nonisolated static func imageTransform(
        rotationDegrees: CGFloat, isFlipped: Bool,
        boundsWidth: CGFloat, boundsHeight: CGFloat
    ) -> CGAffineTransform {
        var transform = CGAffineTransform.identity
        let centerX = boundsWidth / 2
        let centerY = boundsHeight / 2

        if isFlipped {
            transform = CGAffineTransform.identity
                .translatedBy(x: centerX, y: centerY)
                .scaledBy(x: -1, y: 1)
                .translatedBy(x: -centerX, y: -centerY)
        }

        if !GeometryUtils.isApproximatelyZero(rotationDegrees) {
            let radians = -rotationDegrees * .pi / 180
            let rotation = CGAffineTransform.identity
                .translatedBy(x: centerX, y: centerY)
                .rotated(by: radians)
                .translatedBy(x: -centerX, y: -centerY)
            // CGAffineTransform は行ベクトル規約のため、a.concatenating(b) は「a の後に b」を適用する
            transform = transform.concatenating(rotation)
        }

        return transform
    }

}

// MARK: - CGImage Extraction

extension DraggableImageView {
    /// NSImage から CGImage を安全に取得する（EXIF 回転・非正方 DPI も表示向きへ正規化）
    /// cgImage(forProposedRect:) が nil、または向き・縦横比が NSImage.size と一致しない場合は
    /// NSBitmapImageRep に描画して正規化する
    nonisolated static func extractCGImage(from nsImage: NSImage) -> CGImage? {
        let imageSize = nsImage.size
        // 高速パス: 埋め込みCGImageがNSImageの表示向き・縦横比と一致し、EXIF回転がない場合のみ直接取得
        if let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
           !needsOrientationNormalization(nsImage: nsImage, cgImage: cgImage) {
            return cgImage
        }

        // 低速パス: NSBitmapImageRep に描画して向きと DPI を正規化（Retina対応）
        let pixelSize = normalizedPixelSize(for: nsImage, imageSize: imageSize)
        guard pixelSize.width > 0, pixelSize.height > 0 else { return nil }

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize.width, pixelsHigh: pixelSize.height,
            bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0) else {
            return nil
        }

        guard let context = NSGraphicsContext(bitmapImageRep: bitmapRep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        nsImage.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height),
            from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        return bitmapRep.cgImage
    }

    private nonisolated static func needsOrientationNormalization(
        nsImage: NSImage, cgImage: CGImage
    ) -> Bool {
        let imageSize = nsImage.size
        guard imageSize.width > 0, imageSize.height > 0, cgImage.width > 0, cgImage.height > 0 else {
            return false
        }
        let imageRatio = imageSize.width / imageSize.height
        let pixelRatio = CGFloat(cgImage.width) / CGFloat(cgImage.height)
        return abs(imageRatio - pixelRatio) / max(imageRatio, pixelRatio) > 0.01
    }

    private nonisolated static func normalizedPixelSize(
        for nsImage: NSImage, imageSize: NSSize
    ) -> (width: Int, height: Int) {
        if let rep = nsImage.bestRepresentation(for: .infinite, context: nil, hints: nil),
           rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            let maxPixel = max(rep.pixelsWide, rep.pixelsHigh)
            if imageSize.width > 0, imageSize.height > 0 {
                let scale = CGFloat(maxPixel) / max(imageSize.width, imageSize.height)
                return (
                    width: max(1, Int((imageSize.width * scale).rounded())),
                    height: max(1, Int((imageSize.height * scale).rounded()))
                )
            }
            return (width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return (width: Int(imageSize.width), height: Int(imageSize.height))
    }
}

// MARK: - Hit Test Static Helpers

extension DraggableImageView {
    nonisolated static func displayRect(viewSize: CGSize, imageSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return .zero }
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let displayWidth = imageSize.width * scale
        let displayHeight = imageSize.height * scale
        let originX = (viewSize.width - displayWidth) / 2
        let originY = (viewSize.height - displayHeight) / 2
        return CGRect(x: originX, y: originY, width: displayWidth, height: displayHeight)
    }

    nonisolated static func imagePointFromViewPoint(
        viewPoint: CGPoint,
        viewSize: CGSize,
        imageSize: CGSize,
        rotationDegrees: CGFloat,
        isFlipped: Bool
    ) -> CGPoint? {
        let transform = imageTransform(
            rotationDegrees: rotationDegrees,
            isFlipped: isFlipped,
            boundsWidth: viewSize.width,
            boundsHeight: viewSize.height
        )
        let invertedTransform = transform.inverted()
        let transformedPoint = viewPoint.applying(invertedTransform)

        guard transformedPoint.x >= 0, transformedPoint.x <= viewSize.width,
              transformedPoint.y >= 0, transformedPoint.y <= viewSize.height else { return nil }

        let rect = displayRect(viewSize: viewSize, imageSize: imageSize)
        guard rect.width > 0, rect.height > 0 else { return nil }
        guard rect.contains(transformedPoint) else { return nil }

        let imageX = (transformedPoint.x - rect.minX) * imageSize.width / rect.width
        let imageY = imageSize.height - (transformedPoint.y - rect.minY) * imageSize.height / rect.height
        return CGPoint(x: imageX, y: imageY)
    }

    nonisolated static func alphaMaskPixelIndex(
        imagePoint: CGPoint,
        imageSize: CGSize,
        mask: AlphaMask
    ) -> Int? {
        guard imagePoint.x.isFinite, imagePoint.y.isFinite,
              imagePoint.x >= 0, imagePoint.y >= 0,
              imageSize.width.isFinite, imageSize.height.isFinite,
              imageSize.width > 0, imageSize.height > 0 else { return nil }
        // Y 軸を反転するため、表示矩形の下端はちょうど imageSize.height になる。
        guard imagePoint.x < imageSize.width, imagePoint.y <= imageSize.height,
              mask.width > 0, mask.height > 0 else { return nil }
        let pixelX = min(Int(imagePoint.x / imageSize.width * CGFloat(mask.width)), mask.width - 1)
        let pixelY = min(Int(imagePoint.y / imageSize.height * CGFloat(mask.height)), mask.height - 1)
        return pixelY * mask.width + pixelX
    }

    /// CGImageAlphaInfo が透明情報を持つかどうかを判定
    nonisolated static func isAlphaInfoTransparent(_ alphaInfo: CGImageAlphaInfo) -> Bool {
        switch alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast: return true
        default: return false
        }
    }

    /// アルファマスクの長辺の上限（ピクセル）。ヒットテストは比率で参照するため、縮小しても判定位置はずれない。
    nonisolated static let alphaMaskMaxDimension = 2048

    /// 長辺を `maxDimension` 以下に縮小したマスクのサイズ（縦横比を保ち、各辺 1 以上）
    nonisolated static func alphaMaskSize(width: Int, height: Int, maxDimension: Int) -> (width: Int, height: Int) {
        let scale = GeometryUtils.downscaleFactor(
            for: CGSize(width: width, height: height), maxDimension: CGFloat(maxDimension)
        )
        guard scale < 1 else { return (width, height) }
        return (
            max(1, Int((CGFloat(width) * scale).rounded())),
            max(1, Int((CGFloat(height) * scale).rounded()))
        )
    }

    /// 画像のアルファ値だけを取り出したマスクを作る。大きな画像は長辺 `maxDimension` に縮小する。
    nonisolated static func buildAlphaMask(
        from cgImage: CGImage, maxDimension: Int = alphaMaskMaxDimension
    ) -> AlphaMask? {
        guard cgImage.width > 0, cgImage.height > 0 else { return nil }
        let (width, height) = alphaMaskSize(width: cgImage.width, height: cgImage.height, maxDimension: maxDimension)
        var bytes = [UInt8](repeating: 0, count: width * height)
        let success = bytes.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
                  )
            else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return success ? AlphaMask(width: width, height: height, bytes: bytes) : nil
    }
}

// MARK: - Alpha Mask Cache

extension DraggableImageView {
    override var image: NSImage? {
        get { super.image }
        set {
            guard super.image !== newValue else { return }
            super.image = newValue
            invalidateAlphaMask()
        }
    }

    /// 表示画像が変わったら（クロップの適用・解除を含む）ヒットテスト用のマスクを破棄する。
    ///
    /// 透過判定は元画像で行うため、クロップ中（`originalImage` あり）は表示画像が変わっても破棄しない
    /// （元画像の差し替えは `originalImage` の didSet で破棄される）。
    private func invalidateAlphaMask() {
        cachedAlphaMask = nil
        alphaMaskBuildAttempted = false
        if originalImage == nil {
            cachedSourceHasAlpha = nil
        }
    }

    func ensureAlphaMask() -> AlphaMask? {
        if alphaMaskBuildAttempted { return cachedAlphaMask }
        alphaMaskBuildAttempted = true
        guard let img = image, let cgImage = Self.extractCGImage(from: img) else { return nil }
        cachedAlphaMask = Self.buildAlphaMask(from: cgImage)
        return cachedAlphaMask
    }

    /// 元画像（クロップ前）が透過ピクセルを含むか。背景除去の可否判定に使う。
    ///
    /// 円形などのクロップは表示画像に透過を作るため、表示画像ではなく元画像で判定する。
    /// クロップしていなければヒットテスト用のマスクを流用する。
    func sourceImageHasAlpha() -> Bool {
        if let cached = cachedSourceHasAlpha { return cached }
        let result = computeSourceImageHasAlpha()
        cachedSourceHasAlpha = result
        return result
    }

    private func computeSourceImageHasAlpha() -> Bool {
        guard let source = originalImage ?? image,
              let cgImage = Self.extractCGImage(from: source),
              Self.isAlphaInfoTransparent(cgImage.alphaInfo) else { return false }
        let mask = originalImage == nil ? ensureAlphaMask() : Self.buildAlphaMask(from: cgImage)
        return mask?.bytes.contains { $0 < UInt8.max } ?? false
    }
}

// MARK: - Hit Test

extension DraggableImageView {
    /// 非表示移行時に待機中のアルファマスクキャッシュを解放してメモリを節約する（再表示時に再構築される）
    func releaseAlphaMaskCache() {
        cachedAlphaMask = nil
        alphaMaskBuildAttempted = false
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let img = image, let superview = superview else { return super.hitTest(point) }
        let imageSize = img.size
        let localPoint = convert(point, from: superview)
        guard let imagePoint = Self.imagePointFromViewPoint(
            viewPoint: localPoint,
            viewSize: bounds.size,
            imageSize: imageSize,
            rotationDegrees: rotationAngle,
            isFlipped: isFlippedHorizontally
        ) else { return nil }
        // 調整パネル表示中は透過ピクセル判定をスキップし、回転後の画像矩形全体で操作できるようにする
        if isAdjustmentPanelActive { return self }
        guard let mask = ensureAlphaMask() else { return self }
        guard let idx = Self.alphaMaskPixelIndex(
            imagePoint: imagePoint,
            imageSize: imageSize,
            mask: mask
        ) else { return nil }
        return mask.bytes[idx] >= AppConstants.hitTestAlphaThreshold ? self : nil
    }
}

// MARK: - NSDraggingDestination

extension DraggableImageView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = DragDropUtils.extractImageURLs(from: sender)
        guard !urls.isEmpty else { return [] }
        onDragEntered?()
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onDragExited?()
        let urls = DragDropUtils.extractImageURLs(from: sender)
        guard let url = urls.first else { return false }
        let isOption = NSEvent.modifierFlags.contains(.option)
        onDropImage?(url, isOption)
        return true
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        // NSImageView のデフォルト動作
        // （image プロパティの自動差し替え）を無効化
    }
}

// MARK: - Alpha Mask

struct AlphaMask {
    let width: Int
    let height: Int
    /// row-major, top-down (CGImage座標系)
    let bytes: [UInt8]
}
