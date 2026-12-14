import Cocoa

// MARK: - Testable Static Methods

extension ImageWindow {
    /// 画像の中心（スクリーン座標）を固定して、回転後の外接矩形を覆うウィンドウと、その中の imageView のフレームを計算する。
    ///
    /// ウィンドウのフレームは整数に丸めるが、imageView は丸めずに中心がアンカーと一致する位置に置く。
    /// 丸めたウィンドウの中心から次の中心を求め直すと、回転や拡大縮小のたびに最大 0.5px ずつ
    /// 位置がずれていくため、中心は常に imageView 側で保持する。
    nonisolated static func anchoredFrames(
        imageCenter: CGPoint, imageSize: NSSize, rotationAngle: CGFloat
    ) -> (windowFrame: NSRect, imageViewFrame: NSRect) {
        let boundingBox = GeometryUtils.rotatedBoundingBox(
            width: imageSize.width, height: imageSize.height, angleDegrees: rotationAngle
        )
        let windowSize = NSSize(width: round(boundingBox.width), height: round(boundingBox.height))
        let windowOrigin = NSPoint(
            x: round(imageCenter.x - windowSize.width / 2),
            y: round(imageCenter.y - windowSize.height / 2)
        )
        let imageViewOrigin = NSPoint(
            x: imageCenter.x - imageSize.width / 2 - windowOrigin.x,
            y: imageCenter.y - imageSize.height / 2 - windowOrigin.y
        )
        return (NSRect(origin: windowOrigin, size: windowSize), NSRect(origin: imageViewOrigin, size: imageSize))
    }

    /// 新規ウィンドウの初期原点（画面中央 + ランダムオフセット）。画面の原点（マルチディスプレイ）も考慮する。
    nonisolated static func spawnOrigin(windowSize: NSSize, screenFrame: NSRect, offset: CGVector) -> NSPoint {
        let centered = GeometryUtils.centeredOrigin(size: windowSize, in: screenFrame)
        return NSPoint(x: centered.x + offset.dx, y: centered.y + offset.dy)
    }

    /// 画像サイズからウィンドウサイズを計算（高さを maxHeight に揃え、極端な横長は幅も上限内に収める）
    nonisolated static func calculateWindowSize(imageSize: NSSize, maxHeight: CGFloat) -> NSSize {
        guard imageSize.width > 0, imageSize.height > 0,
              imageSize.width.isFinite, imageSize.height.isFinite,
              maxHeight > 0, maxHeight.isFinite else {
            let fallback = maxHeight > 0 && maxHeight.isFinite ? maxHeight : AppConstants.defaultWindowHeight
            return NSSize(width: fallback, height: fallback)
        }
        let scale = maxHeight / imageSize.height
        let width = imageSize.width * scale
        if width > AppConstants.maxImageHeight {
            let clampedScale = AppConstants.maxImageHeight / imageSize.width
            return NSSize(
                width: AppConstants.maxImageHeight,
                height: max(1, imageSize.height * clampedScale)
            )
        }
        return NSSize(width: width, height: maxHeight)
    }

    /// baseHeightに基づいてアスペクト比を維持した画像寸法を計算
    nonisolated static func calculateImageDimensions(
        baseHeight: CGFloat, imageSize: NSSize
    ) -> (width: CGFloat, aspectRatio: CGFloat) {
        guard baseHeight > 0, baseHeight.isFinite,
              imageSize.width > 0, imageSize.height > 0,
              imageSize.width.isFinite, imageSize.height.isFinite else {
            let fallbackHeight = baseHeight > 0 && baseHeight.isFinite ? baseHeight : AppConstants.defaultWindowHeight
            return (width: fallbackHeight, aspectRatio: 1)
        }
        let baseWidth = imageSize.width * (baseHeight / imageSize.height)
        return (width: baseWidth, aspectRatio: baseWidth / baseHeight)
    }

    /// 高さを min/max にクランプし、縦横比を保った画像サイズを返す（幅も上限・最小値を超えないよう補正）。
    nonisolated static func clampedImageSize(
        height: CGFloat, aspectRatio: CGFloat,
        minHeight: CGFloat = AppConstants.minImageHeight,
        maxHeight: CGFloat = AppConstants.maxImageHeight
    ) -> NSSize {
        let safeAspect = aspectRatio > 0 && aspectRatio.isFinite ? aspectRatio : 1
        let safeHeight = height.isFinite ? height : minHeight
        var clampedHeight = max(minHeight, min(maxHeight, safeHeight))
        var width = clampedHeight * safeAspect
        if width > maxHeight {
            width = maxHeight
            clampedHeight = max(1, width / safeAspect)
        } else if width < 1 {
            width = 1
        }
        return NSSize(width: width, height: clampedHeight)
    }

    /// 表示面積を保ったまま新しい縦横比に合わせた画像サイズを返す（高さは min/max にクランプ）。
    ///
    /// クロップの確定・リセットで縦横比が変わったときに使う。縦横比が不正なら nil。
    nonisolated static func areaPreservingImageSize(
        currentSize: NSSize, aspectRatio: CGFloat,
        minHeight: CGFloat = AppConstants.minImageHeight,
        maxHeight: CGFloat = AppConstants.maxImageHeight
    ) -> NSSize? {
        guard aspectRatio > 0, aspectRatio.isFinite else { return nil }
        let area = currentSize.width * currentSize.height
        return clampedImageSize(
            height: sqrt(area / aspectRatio), aspectRatio: aspectRatio,
            minHeight: minHeight, maxHeight: maxHeight
        )
    }

    /// 省略可能な値を許容誤差つきで比較する（両方 nil なら等しい、片方だけ nil なら異なる）
    nonisolated static func isApproximatelyEqual(_ lhs: CGFloat?, _ rhs: CGFloat?) -> Bool {
        switch (lhs, rhs) {
        case (nil, nil):
            return true
        case let (lhs?, rhs?):
            return GeometryUtils.isApproximatelyEqual(lhs, rhs)
        default:
            return false
        }
    }

    /// 表示名のローカライズ処理（デフォルト名と一致する場合はローカライズ名を返す）
    nonisolated static func formatLocalizedDisplayName(
        displayName: String, defaultName: String, localizedDefault: String
    ) -> String {
        displayName == defaultName ? localizedDefault : displayName
    }
}
