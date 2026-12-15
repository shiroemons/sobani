import Cocoa

struct ScreenInfo: Sendable {
    static let fallbackFrame = NSRect(origin: .zero, size: AppConstants.fallbackScreenSize)

    let frame: NSRect
    let displayID: CGDirectDisplayID
    let isMain: Bool
    /// 再起動をまたいでも変わらないディスプレイ識別子（`displayID` は再起動で変わる）。
    let displayUUID: String?

    init(frame: NSRect, displayID: CGDirectDisplayID?, isMain: Bool, displayUUID: String? = nil) {
        self.frame = frame
        self.displayID = displayID ?? AppConstants.unknownDisplayID
        self.isMain = isMain
        self.displayUUID = displayUUID
    }

    @MainActor
    static func current() -> [Self] {
        let main = NSScreen.main
        return NSScreen.screens.map { screen in
            let id = screen.displayID
            return Self(
                frame: screen.frame,
                displayID: id,
                isMain: screen == main,
                displayUUID: id.flatMap(NSScreen.displayUUID(for:))
            )
        }
    }

    static func mainFrame(from screens: [Self]) -> NSRect {
        frameOrFallback((screens.first(where: { $0.isMain }) ?? screens.first)?.frame)
    }

    static func frameOrFallback(_ frame: NSRect?) -> NSRect {
        frame ?? fallbackFrame
    }
}

enum GeometryUtils {
    nonisolated static func aspectRatio(of size: CGSize) -> CGFloat? {
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio = size.width / size.height
        return ratio > 0 && ratio.isFinite ? ratio : nil
    }

    static func clampedOpacity(_ value: CGFloat) -> CGFloat {
        min(max(value, AppConstants.opacityMin), AppConstants.opacityMax)
    }

    static func clampedGhostAlpha(_ value: CGFloat) -> CGFloat {
        min(max(value, AppConstants.ghostModeAlphaMin), AppConstants.ghostModeAlphaMax)
    }

    static func effectiveOpacity(_ opacity: CGFloat, isGhost: Bool, ghostAlpha: @autoclosure () -> CGFloat) -> CGFloat {
        isGhost ? opacity * ghostAlpha() : opacity
    }

    /// 回転後のバウンディングボックスサイズを計算
    static func rotatedBoundingBox(width: CGFloat, height: CGFloat, angleDegrees: CGFloat) -> NSSize {
        let radians = normalizeAngle(angleDegrees) * .pi / 180
        let bbWidth = abs(width * cos(radians)) + abs(height * sin(radians))
        let bbHeight = abs(width * sin(radians)) + abs(height * cos(radians))
        return NSSize(width: bbWidth, height: bbHeight)
    }

    /// 角度を 0..<360 の範囲に正規化
    static func normalizeAngle(_ angle: CGFloat) -> CGFloat {
        guard angle.isFinite else { return 0 }
        var result = angle.truncatingRemainder(dividingBy: 360)
        if result < 0 { result += 360 }
        return result == 0 || result == 360 ? 0 : result
    }

    /// 値が実質的にゼロかどうかを判定
    static func isApproximatelyZero(_ value: CGFloat) -> Bool {
        abs(value) < AppConstants.floatingPointTolerance
    }

    /// 2つの値が実質的に等しいかどうかを判定
    static func isApproximatelyEqual(_ lhs: CGFloat, _ rhs: CGFloat) -> Bool {
        abs(lhs - rhs) < AppConstants.floatingPointTolerance
    }

    /// `size` の矩形を `container` の中央に置いたときの原点（container の原点オフセットも考慮する）
    static func centeredOrigin(size: NSSize, in container: NSRect) -> NSPoint {
        NSPoint(
            x: container.midX - size.width / 2,
            y: container.midY - size.height / 2
        )
    }

    /// 長辺を `maxDimension` 以下に収めるための縮小率（すでに収まっていれば 1、拡大はしない）
    static func downscaleFactor(for size: CGSize, maxDimension: CGFloat) -> CGFloat {
        let longestSide = max(size.width, size.height)
        guard longestSide > maxDimension, maxDimension > 0 else { return 1 }
        return maxDimension / longestSide
    }
}

extension NSWindow {
    var visibleScreenFrame: NSRect {
        ScreenInfo.frameOrFallback(NSScreen.orMain(screen)?.visibleFrame)
    }
}

extension NSScreen {
    static func orMain(_ candidate: NSScreen?) -> NSScreen? {
        candidate ?? main
    }

    static var mainFrameOrFallback: NSRect {
        ScreenInfo.frameOrFallback(main?.frame)
    }
}
