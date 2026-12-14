import CoreGraphics

/// クロップ関連の幾何学計算ユーティリティ
enum CropGeometry {

    // MARK: - Image Transform

    /// 浮動小数点誤差でピクセル数が 1 増えるのを防ぐためのスナップ許容誤差（例: 300.00000000000006 → 300）
    private static let pixelSnapTolerance: CGFloat = 1e-6

    /// quarterTurns を考慮した表示上の画像サイズ（奇数回の 90° 回転で幅と高さを入れ替える）
    static func effectiveSize(_ size: CGSize, quarterTurns: Int) -> CGSize {
        guard normalizeQuarterTurns(quarterTurns) % 2 == 1 else { return size }
        return CGSize(width: size.height, height: size.width)
    }

    /// 元画像の中心を原点とする座標を、表示空間（y 軸上向き）へ写す線形変換
    ///
    /// 適用順は 90° 単位の時計回り回転 → 水平反転 → パース補正（cos による縮小）→ 傾き補正（正の角度で時計回り）。
    /// エディタのキャンバスと `CropImageProcessor` の両方がこの変換を使うため、プレビューと出力は常に一致する。
    static func contentTransform(for cropRect: CropRect) -> CGAffineTransform {
        var transform = quarterTurnTransform(cropRect.quarterTurns)
        if cropRect.isFlippedInCrop {
            transform = transform.concatenating(CGAffineTransform(scaleX: -1, y: 1))
        }
        transform = transform.concatenating(CGAffineTransform(
            scaleX: perspectiveScale(degrees: cropRect.horizontalPerspective),
            y: perspectiveScale(degrees: cropRect.verticalPerspective)
        ))
        if !GeometryUtils.isApproximatelyZero(cropRect.straightenAngle) {
            transform = transform.concatenating(
                CGAffineTransform(rotationAngle: -radians(fromDegrees: cropRect.straightenAngle))
            )
        }
        return transform
    }

    /// 元画像の座標（原点左下、`sourceSize` 単位）を、`imageRect` に配置した表示上の座標へ写す変換
    /// - Parameters:
    ///   - cropRect: 適用する変換（quarterTurns・反転・パース・傾き）を持つ CropRect
    ///   - sourceSize: 元画像のサイズ（ピクセルでもポイントでもよい）
    ///   - imageRect: 傾き補正・パース補正を除いた（90° 回転後の）画像全体が占める矩形。
    ///     傾き補正とパース補正はこの矩形の中心を基準に適用される
    static func imageTransform(
        for cropRect: CropRect, sourceSize: CGSize, imageRect: CGRect
    ) -> CGAffineTransform {
        let effective = effectiveSize(sourceSize, quarterTurns: cropRect.quarterTurns)
        guard effective.width > 0, effective.height > 0 else { return .identity }
        return CGAffineTransform(translationX: -sourceSize.width / 2, y: -sourceSize.height / 2)
            .concatenating(contentTransform(for: cropRect))
            .concatenating(CGAffineTransform(
                scaleX: imageRect.width / effective.width, y: imageRect.height / effective.height
            ))
            .concatenating(CGAffineTransform(translationX: imageRect.midX, y: imageRect.midY))
    }

    /// 出力画像の座標系（原点 = クロップ領域の左下、`scale` 倍）で、画像全体が占める矩形
    static func outputImageRect(
        for cropRect: CropRect, effectiveSize: CGSize, scale: CGFloat = 1
    ) -> CGRect {
        CGRect(
            x: -cropRect.x * effectiveSize.width * scale,
            y: -cropRect.y * effectiveSize.height * scale,
            width: effectiveSize.width * scale,
            height: effectiveSize.height * scale
        )
    }

    /// 整数にごく近い値を整数に丸める（それ以外はそのまま）
    static func snappedToPixel(_ value: CGFloat) -> CGFloat {
        let rounded = value.rounded()
        return abs(value - rounded) < pixelSnapTolerance ? rounded : value
    }

    /// 長さ（ピクセル）を、浮動小数点誤差を吸収したうえで切り上げた整数ピクセル数に変換する
    /// - Returns: 有限かつ 0 より大きく `limit` 以下ならピクセル数、それ以外は nil
    static func pixelExtent(_ value: CGFloat, limit: CGFloat) -> Int? {
        guard value.isFinite, value > 0, limit.isFinite, limit >= 1 else { return nil }
        let extent = ceil(snappedToPixel(value))
        guard extent <= limit, let intExtent = Int(exactly: extent) else { return nil }
        return max(intExtent, 1)
    }

    private static func quarterTurnTransform(_ turns: Int) -> CGAffineTransform {
        // 誤差を出さないよう 90° 単位の回転行列を直接組み立てる（いずれも時計回り）
        switch normalizeQuarterTurns(turns) {
        case 1: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0)   // (x, y) → (y, −x)
        case 2: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0)  // (x, y) → (−x, −y)
        case 3: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0)   // (x, y) → (−y, x)
        default: return .identity
        }
    }

    /// パース補正角（度）を縮小率に変換する。CropRect のパース補正は奥行きを持たない cos スケールとして扱う
    private static func perspectiveScale(degrees: CGFloat) -> CGFloat {
        GeometryUtils.isApproximatelyZero(degrees) ? 1 : cos(radians(fromDegrees: degrees))
    }

    private static func radians(fromDegrees degrees: CGFloat) -> CGFloat {
        degrees * .pi / 180
    }

    // MARK: - Quarter Turn / Flip

    /// 表示上でクロップ領域ごと時計回りに 90° × turns 回転した CropRect を返す
    ///
    /// 反転中に quarterTurns を増やすと表示は反時計回りに回るため、反転中は quarterTurns を逆向きに進める。
    /// 奇数回の回転ではパース補正の縦横も入れ替え、表示内容がそのまま回転するようにする。
    static func cropRectAfterQuarterTurn(cropRect: CropRect, turns: Int) -> CropRect {
        let normalizedTurns = normalizeQuarterTurns(turns)
        var x = cropRect.x
        var y = cropRect.y
        var w = cropRect.width
        var h = cropRect.height
        var radii = cropRect.cornerRadii

        for _ in 0..<normalizedTurns {
            let newX = y
            let newY = 1 - x - w
            let newW = h
            let newH = w
            x = newX
            y = newY
            w = newW
            h = newH
            radii = CornerRadii(
                topLeft: radii.bottomLeft,
                topRight: radii.topLeft,
                bottomLeft: radii.bottomRight,
                bottomRight: radii.topRight
            )
        }

        let turnDelta = cropRect.isFlippedInCrop ? -normalizedTurns : normalizedTurns
        let swapsAxes = normalizedTurns % 2 == 1
        return cropRect.with(
            x: x, y: y, width: w, height: h,
            quarterTurns: normalizeQuarterTurns(cropRect.quarterTurns + turnDelta),
            verticalPerspective: swapsAxes ? cropRect.horizontalPerspective : cropRect.verticalPerspective,
            horizontalPerspective: swapsAxes ? cropRect.verticalPerspective : cropRect.horizontalPerspective,
            cornerRadii: radii
        )
    }

    /// 表示を左右反転した CropRect を返す
    ///
    /// 反転は傾き補正より内側で適用されるため、傾き角とクロップ位置・角丸も鏡像にして、
    /// クロップ結果がそのまま左右反転するようにする。
    static func cropRectAfterFlip(_ cropRect: CropRect) -> CropRect {
        let radii = cropRect.cornerRadii
        return cropRect.with(
            x: 1 - cropRect.x - cropRect.width,
            straightenAngle: -cropRect.straightenAngle,
            isFlippedInCrop: !cropRect.isFlippedInCrop,
            cornerRadii: CornerRadii(
                topLeft: radii.topRight, topRight: radii.topLeft,
                bottomLeft: radii.bottomRight, bottomRight: radii.bottomLeft
            )
        )
    }

    // MARK: - Aspect Ratio

    /// アスペクト比制約に基づくクロップ矩形を計算（中央配置）
    static func cropRectForAspectRatio(
        ratio: CGFloat, within bounds: CGSize, centered: Bool = true
    ) -> CropRect {
        guard ratio.isFinite, ratio > 0,
              bounds.width.isFinite, bounds.width > 0,
              bounds.height.isFinite, bounds.height > 0 else { return .full }
        let boundsRatio = bounds.width / bounds.height
        guard boundsRatio.isFinite, boundsRatio > 0 else { return .full }
        let cropW: CGFloat
        let cropH: CGFloat
        if ratio > boundsRatio {
            // 横長：幅を1.0に、高さを調整
            cropW = 1.0
            cropH = boundsRatio / ratio
        } else {
            // 縦長：高さを1.0に、幅を調整
            cropH = 1.0
            cropW = ratio / boundsRatio
        }
        let x = centered ? (1 - cropW) / 2 : 0
        let y = centered ? (1 - cropH) / 2 : 0
        return CropRect(x: x, y: y, width: cropW, height: cropH)
    }

    /// リサイズ時にアスペクト比制約を維持する
    static func constrainCropRect(
        _ rect: CropRect, toAspectRatio ratio: CGFloat, within bounds: CGSize
    ) -> CropRect {
        guard ratio.isFinite, ratio > 0,
              bounds.width.isFinite, bounds.width > 0,
              bounds.height.isFinite, bounds.height > 0 else { return rect }
        let boundsRatio = bounds.width / bounds.height
        let normalizedRatio = ratio / boundsRatio
        guard normalizedRatio.isFinite, normalizedRatio > 0 else { return rect }
        // 回転後も比率が合う枠は、画像外に配置された透明余白も含めて保つ。
        if rect.width > 0, rect.height > 0,
           abs(rect.width - rect.height * normalizedRatio) <= rect.width * 1e-12 {
            return rect
        }

        var h = min(rect.height.isFinite && rect.height > 0 ? rect.height : 1.0, 1.0)
        var w: CGFloat

        // 高さを基準にして幅を調整
        let targetW = h * normalizedRatio
        if targetW <= 1.0 {
            w = targetW
        } else {
            w = 1.0
            h = w / normalizedRatio
        }

        // 回転で幅と高さが入れ替わっても、切り取りの中心を維持する。
        let centerX = rect.x + rect.width / 2
        let centerY = rect.y + rect.height / 2
        let x = min(max((centerX.isFinite ? centerX : 0.5) - w / 2, 0), 1 - w)
        let y = min(max((centerY.isFinite ? centerY : 0.5) - h / 2, 0), 1 - h)

        return rect.with(x: x, y: y, width: w, height: h)
    }

    static func cropSize(for rect: CropRect, effectiveSize: CGSize, zoom: CGFloat = 1) -> CGSize {
        CGSize(width: rect.width / zoom * effectiveSize.width, height: rect.height / zoom * effectiveSize.height)
    }

    /// 表示用に縮小する前のピクセル数で判定する。1 辺の上限だけでは RGBA で約 4 GiB まで確保しうる。
    static func outputDimensions(for size: CGSize, maxDimension: CGFloat? = nil) -> (width: Int, height: Int)? {
        let limit: CGFloat = 32_768
        guard let w = pixelExtent(size.width, limit: limit), let h = pixelExtent(size.height, limit: limit),
              w * h <= AppConstants.maxImagePixelCount else { return nil }
        guard let maxDimension else { return (w, h) }
        guard maxDimension.isFinite, maxDimension >= 1 else { return nil }
        let maxPixels = maxDimension.rounded(.down)
        let scale = GeometryUtils.downscaleFactor(for: size, maxDimension: maxPixels)
        guard scale < 1 else { return (w, h) }
        guard let width = pixelExtent(size.width * scale, limit: maxPixels),
              let height = pixelExtent(size.height * scale, limit: maxPixels) else { return nil }
        return (width, height)
    }

    static func canRender(_ rect: CropRect, sourcePixels: CGSize, zoom: CGFloat = 1) -> Bool {
        let size = effectiveSize(sourcePixels, quarterTurns: rect.quarterTurns)
        return outputDimensions(for: cropSize(for: rect, effectiveSize: size, zoom: zoom)) != nil
    }

    static func zoomRange(for rect: CropRect, maximum: CGFloat, sourcePixels: CGSize) -> ClosedRange<CGFloat> {
        let short = min(rect.width, rect.height)
        let long = max(rect.width, rect.height)
        // 細長い画像では短辺だけを基準にすると、縮小時に長辺が保存可能範囲を超える。
        let lower = min(1, max(short, long / CropRect.maxExtent, AppConstants.normalizedTolerance))
        let upper = max(1, min(maximum, long * maximum, short / AppConstants.normalizedTolerance))
        guard !canRender(rect, sourcePixels: sourcePixels, zoom: lower) else { return lower...upper }
        // 縦横をそれぞれ整数に切り上げるため、面積比の平方根だけでは境界を超えることがある。
        var invalid = lower
        var valid = upper
        for _ in 0..<32 {
            let middle = (invalid + valid) / 2
            if canRender(rect, sourcePixels: sourcePixels, zoom: middle) {
                valid = middle
            } else {
                invalid = middle
            }
        }
        return valid...upper
    }

    // MARK: - View Coordinate Conversion

    /// 正規化されたクロップ座標（0〜1）
    struct NormalizedCrop {
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat
    }

    /// Converts a crop frame in view coordinates to normalized crop coordinates.
    /// Coordinates may exceed the 0–1 range when the image is freely positioned.
    /// - Parameters:
    ///   - cropFrame: The crop rectangle in view coordinate space
    ///   - imageRect: The image rectangle in view coordinate space
    /// - Returns: Normalized (x, y, width, height) — unclamped for free positioning
    static func viewRectToNormalizedCrop(
        cropFrame: CGRect, imageRect: CGRect
    ) -> NormalizedCrop {
        guard imageRect.width.isFinite, imageRect.height.isFinite,
              imageRect.width > 0, imageRect.height > 0 else {
            return NormalizedCrop(x: 0, y: 0, width: 1, height: 1)
        }
        let x = (cropFrame.minX - imageRect.minX) / imageRect.width
        let y = (cropFrame.minY - imageRect.minY) / imageRect.height
        let w = cropFrame.width / imageRect.width
        let h = cropFrame.height / imageRect.height
        return NormalizedCrop(
            x: x, y: y, width: w, height: h
        )
    }

    // MARK: - Normalization / Clamping

    /// quarterTurnsを0〜3に正規化
    static func normalizeQuarterTurns(_ turns: Int) -> Int {
        var result = turns % 4
        if result < 0 { result += 4 }
        return result
    }

    /// straightenAngleを-45〜+45にクランプ（非有限値は 0 にフォールバック）
    static func clampStraightenAngle(_ angle: CGFloat) -> CGFloat {
        guard angle.isFinite else { return 0 }
        return min(max(angle, AppConstants.straightenMinAngle), AppConstants.straightenMaxAngle)
    }

}
