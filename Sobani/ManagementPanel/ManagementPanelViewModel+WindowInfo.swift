import AppKit

// MARK: - Window Info

extension ManagementPanelViewModel {

    /// 管理パネルに表示するウィンドウ情報。位置・サイズは画像（imageView）基準。
    struct WindowInfo: Identifiable, Equatable {
        let windowId: Int
        var id: Int { windowId }
        let displayName: String
        let subtitle: String
        var listSubtitle: String { "ID \(id) · \(subtitle)" }
        let isHidden: Bool
        let isGhostMode: Bool
        let opacityLevel: CGFloat
        let thumbnail: NSImage?
        let originalImage: NSImage?
        let cropRect: CropRect?
        let customGhostAlpha: CGFloat?
        let effectiveGhostAlpha: CGFloat
        let isEditingCrop: Bool
        let isRemovingBackground: Bool
        let originX: CGFloat
        let originY: CGFloat
        let width: CGFloat
        let height: CGFloat
        let imageName: String
        let isFlippedHorizontally: Bool
        let rotationAngle: CGFloat
        var playback: SetPlayback?

        static func == (lhs: Self, rhs: Self) -> Bool {
            matches(lhs, rhs, geometryMatches: ==)
        }

        /// 許容誤差による比較には推移律が成り立たないため、再描画の判定にだけ使う。
        func matchesForDisplay(_ other: Self) -> Bool {
            Self.matches(self, other, geometryMatches: GeometryUtils.isApproximatelyEqual)
        }

        private static func matches(
            _ lhs: Self, _ rhs: Self, geometryMatches: (CGFloat, CGFloat) -> Bool
        ) -> Bool {
            lhs.windowId == rhs.windowId
                && lhs.isHidden == rhs.isHidden
                && lhs.isGhostMode == rhs.isGhostMode
                && lhs.opacityLevel == rhs.opacityLevel
                && lhs.displayName == rhs.displayName
                && lhs.playback == rhs.playback
                && lhs.subtitle == rhs.subtitle
                // 画像の差し替え（背景除去・画像変更など）を検出するため、画像は同一性で比較する
                && lhs.thumbnail === rhs.thumbnail
                && lhs.originalImage === rhs.originalImage
                && lhs.customGhostAlpha == rhs.customGhostAlpha
                && lhs.effectiveGhostAlpha == rhs.effectiveGhostAlpha
                && lhs.cropRect == rhs.cropRect
                && lhs.isEditingCrop == rhs.isEditingCrop
                && lhs.isRemovingBackground == rhs.isRemovingBackground
                && geometryMatches(lhs.originX, rhs.originX)
                && geometryMatches(lhs.originY, rhs.originY)
                && geometryMatches(lhs.width, rhs.width)
                && geometryMatches(lhs.height, rhs.height)
                && lhs.imageName == rhs.imageName
                && lhs.isFlippedHorizontally == rhs.isFlippedHorizontally
                && geometryMatches(lhs.rotationAngle, rhs.rotationAngle)
        }

        func toWindowState() -> WindowState {
            WindowState(
                imageName: imageName,
                originX: originX,
                originY: originY,
                width: width,
                height: height,
                isFlippedHorizontally: isFlippedHorizontally,
                rotationAngle: rotationAngle,
                opacityLevel: opacityLevel,
                windowId: windowId,
                cropRect: cropRect,
                isGhostMode: isGhostMode,
                customGhostAlpha: customGhostAlpha,
                isHidden: isHidden,
                playback: playback
            )
        }
    }
}
