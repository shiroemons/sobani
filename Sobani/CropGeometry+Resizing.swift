import CoreGraphics

extension CropGeometry {
    // MARK: - Constrained Resize

    /// ハンドルの種類（リサイズ方向）
    enum ResizeHandle: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        case top, bottom, left, right

        var isCorner: Bool {
            switch self {
            case .topLeft, .topRight, .bottomLeft, .bottomRight: return true
            default: return false
            }
        }

        /// ハンドルの反対側を固定したまま、ドラッグ量を枠の幅・高さの変化量に変換する。
        func sizeDelta(for drag: CGVector) -> CGSize {
            let width: CGFloat
            switch self {
            case .topLeft, .left, .bottomLeft: width = -drag.dx
            case .topRight, .right, .bottomRight: width = drag.dx
            case .top, .bottom: width = 0
            }
            let height: CGFloat
            switch self {
            case .bottomLeft, .bottom, .bottomRight: height = -drag.dy
            case .topLeft, .top, .topRight: height = drag.dy
            case .left, .right: height = 0
            }
            return CGSize(width: width, height: height)
        }
    }

    /// アスペクト比制約付きリサイズの結果
    struct ConstrainedResizeResult {
        let width: CGFloat
        let height: CGFloat
        let originX: CGFloat
        let originY: CGFloat
    }

    /// リサイズ入力パラメータ
    struct ConstrainedResizeInput {
        let start: CropRect
        let newWidth: CGFloat
        let newHeight: CGFloat
        let handle: ResizeHandle
        /// 正規化座標での幅 / 高さ
        let normalizedRatio: CGFloat
        let minSize: CGFloat
        /// クロップ領域を収める範囲（正規化座標）。開始時の矩形がはみ出している分は常に許容する
        let bounds: CGRect

        init(
            start: CropRect, newWidth: CGFloat, newHeight: CGFloat,
            handle: ResizeHandle, normalizedRatio: CGFloat, minSize: CGFloat,
            bounds: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        ) {
            self.start = start
            self.newWidth = newWidth
            self.newHeight = newHeight
            self.handle = handle
            self.normalizedRatio = normalizedRatio
            self.minSize = minSize
            self.bounds = bounds
        }
    }

    /// アスペクト比制約付きリサイズ計算
    ///
    /// ドラッグ中のハンドルの反対側（辺ハンドルなら反対の辺と中心線）を固定したまま、
    /// 比率を保って拡大縮小する。範囲に収まらない場合も固定側は動かさず、全体を同じ倍率で縮める。
    static func constrainedResize(input: ConstrainedResizeInput) -> ConstrainedResizeResult {
        let start = input.start
        guard input.normalizedRatio.isFinite, input.normalizedRatio > 0,
              input.newWidth.isFinite, input.newHeight.isFinite,
              input.minSize.isFinite else {
            return ConstrainedResizeResult(
                width: start.width, height: start.height, originX: start.x, originY: start.y
            )
        }
        var size = proportionalSize(input: input)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else {
            return ConstrainedResizeResult(
                width: start.width, height: start.height, originX: start.x, originY: start.y
            )
        }

        // 最小サイズ（比率を保ったまま拡大）
        let growScale = max(1, input.minSize / size.width, input.minSize / size.height)
        // 固定側から使える範囲に収める（比率を保ったまま縮小）
        let available = availableSize(start: start, handle: input.handle, bounds: input.bounds)
        let grown = CGSize(width: size.width * growScale, height: size.height * growScale)
        let fitScale = min(1, available.width / grown.width, available.height / grown.height)
        size = CGSize(width: grown.width * fitScale, height: grown.height * fitScale)

        let origin = anchorOrigin(start: start, handle: input.handle, size: size)
        return ConstrainedResizeResult(
            width: size.width, height: size.height, originX: origin.x, originY: origin.y
        )
    }

    // MARK: - Constrained Resize Helpers

    /// ハンドルに応じて比率を保ったサイズを求める（角ハンドルは面積の小さい方を採用）
    private static func proportionalSize(input: ConstrainedResizeInput) -> CGSize {
        let ratio = input.normalizedRatio
        let floorSize = max(input.minSize, AppConstants.normalizedTolerance)
        let newWidth = max(input.newWidth, floorSize)
        let newHeight = max(input.newHeight, floorSize)
        let widthBased = CGSize(width: newWidth, height: newWidth / ratio)
        let heightBased = CGSize(width: newHeight * ratio, height: newHeight)

        switch input.handle {
        case .top, .bottom:
            return heightBased
        case .left, .right:
            return widthBased
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            let widthBasedArea = widthBased.width * widthBased.height
            let heightBasedArea = heightBased.width * heightBased.height
            return widthBasedArea <= heightBasedArea ? widthBased : heightBased
        }
    }

    /// 固定側（反対の辺、または辺ハンドルの中心線）から確保できる最大サイズ
    private static func availableSize(
        start: CropRect, handle: ResizeHandle, bounds: CGRect
    ) -> CGSize {
        let lowerX = min(bounds.minX, start.x)
        let upperX = max(bounds.maxX, start.x + start.width)
        let lowerY = min(bounds.minY, start.y)
        let upperY = max(bounds.maxY, start.y + start.height)

        let width: CGFloat
        switch handle {
        case .topLeft, .left, .bottomLeft:
            width = start.x + start.width - lowerX   // 右端固定
        case .topRight, .right, .bottomRight:
            width = upperX - start.x                 // 左端固定
        case .top, .bottom:
            let centerX = start.x + start.width / 2  // 横方向は中心固定
            width = 2 * min(centerX - lowerX, upperX - centerX)
        }

        let height: CGFloat
        switch handle {
        case .bottomLeft, .bottom, .bottomRight:
            height = start.y + start.height - lowerY  // 上端固定
        case .topLeft, .top, .topRight:
            height = upperY - start.y                 // 下端固定
        case .left, .right:
            let centerY = start.y + start.height / 2  // 縦方向は中心固定
            height = 2 * min(centerY - lowerY, upperY - centerY)
        }
        return CGSize(width: max(width, 0), height: max(height, 0))
    }

    private static func anchorOrigin(
        start: CropRect, handle: ResizeHandle, size: CGSize
    ) -> CGPoint {
        let originX: CGFloat
        switch handle {
        case .topRight, .right, .bottomRight:
            originX = start.x
        case .topLeft, .left, .bottomLeft:
            originX = start.x + start.width - size.width
        case .top, .bottom:
            originX = start.x + start.width / 2 - size.width / 2
        }

        let originY: CGFloat
        switch handle {
        case .topLeft, .top, .topRight:
            originY = start.y
        case .bottomLeft, .bottom, .bottomRight:
            originY = start.y + start.height - size.height
        case .left, .right:
            originY = start.y + start.height / 2 - size.height / 2
        }
        return CGPoint(x: originX, y: originY)
    }

    // MARK: - Free Resize

    /// フリーリサイズ後のクロップ枠（ビュー座標）を計算する
    /// - Parameters:
    ///   - start: ドラッグ開始時のクロップ枠
    ///   - handle: ドラッグ中のハンドル
    ///   - delta: ドラッグ開始点からの移動量
    ///   - minSize: クロップ枠の最小サイズ（`limit` より優先）
    ///   - limit: 動かした辺が越えてはいけない範囲（キャンバス）
    static func freeResizedFrame(
        start: CGRect, handle: ResizeHandle, delta: CGVector, minSize: CGSize, limit: CGRect
    ) -> CGRect {
        var minX = start.minX
        var minY = start.minY
        var maxX = start.maxX
        var maxY = start.maxY

        switch handle {
        case .topLeft, .left, .bottomLeft:
            minX = min(max(start.minX + delta.dx, limit.minX), maxX - minSize.width)
        case .topRight, .right, .bottomRight:
            maxX = max(min(start.maxX + delta.dx, limit.maxX), minX + minSize.width)
        case .top, .bottom:
            break
        }

        switch handle {
        case .bottomLeft, .bottom, .bottomRight:
            minY = min(max(start.minY + delta.dy, limit.minY), maxY - minSize.height)
        case .topLeft, .top, .topRight:
            maxY = max(min(start.maxY + delta.dy, limit.maxY), minY + minSize.height)
        case .left, .right:
            break
        }

        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}
