import Foundation

/// ウィンドウスナップ判定のユーティリティ
enum SnapUtils {
    struct SnapResult: Sendable {
        let deltaX: CGFloat
        let deltaY: CGFloat
    }

    private struct AxisSnap {
        let lower: CGFloat
        let upper: CGFloat
        let center: CGFloat
        var distance: CGFloat
        var delta: CGFloat = 0

        mutating func compare(lower targetLower: CGFloat, upper targetUpper: CGFloat, center targetCenter: CGFloat) {
            consider(targetLower - lower)
            consider(targetUpper - lower)
            consider(targetLower - upper)
            consider(targetUpper - upper)
            consider(targetCenter - center)
        }

        private mutating func consider(_ candidate: CGFloat) {
            let gap = abs(candidate)
            guard gap < distance else { return }
            distance = gap
            delta = candidate
        }
    }

    /// ドラッグ中のウィンドウフレームに対して、他ウィンドウおよび画面端へのスナップ補正を計算
    nonisolated static func calculateSnap(
        draggingFrame: NSRect,
        otherFrames: [NSRect],
        screenVisibleFrame: NSRect,
        threshold: CGFloat = AppConstants.snapThreshold
    ) -> SnapResult {
        var x = AxisSnap(lower: draggingFrame.minX, upper: draggingFrame.maxX, center: draggingFrame.midX, distance: threshold)
        var y = AxisSnap(lower: draggingFrame.minY, upper: draggingFrame.maxY, center: draggingFrame.midY, distance: threshold)
        func compare(_ target: NSRect) {
            x.compare(lower: target.minX, upper: target.maxX, center: target.midX)
            y.compare(lower: target.minY, upper: target.maxY, center: target.midY)
        }
        // 同距離なら先に見つけた窓を画面端より優先する。
        for frame in otherFrames { compare(frame) }
        compare(screenVisibleFrame)
        return SnapResult(deltaX: x.delta, deltaY: y.delta)
    }
}
