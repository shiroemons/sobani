import AppKit

struct MinimapLayout {
    static let minimapFallbackHeight: CGFloat = 150
    private static var padding: CGFloat { AppConstants.managementMinimapPadding }

    /// 描画できない場合（範囲が空・表示領域が余白より小さいなど）のレイアウト。何も描かない
    static let empty = Self(screens: [], scale: 1, offset: .zero, rawTotalBounds: .zero)

    let screens: [CGRect]
    let scale: CGFloat
    let offset: CGPoint
    let rawTotalBounds: CGRect

    /// 描画するものがないか。`calculate` はスクリーンがない・計算できない場合に空のレイアウトを返す
    var isEmpty: Bool { screens.isEmpty }

    /// macOS のスクリーン座標（左下原点）の矩形を、ミニマップ上の矩形（左上原点）に変換する。
    func windowRect(for frame: CGRect, minimumSize: CGFloat = 0) -> CGRect {
        let rect = Self.project(frame, in: rawTotalBounds, scale: scale, offset: offset)
        guard rect.width < minimumSize || rect.height < minimumSize else { return rect }
        // 小さな窓の表示を広げても、画面境界に対する中心位置は変えない。
        let width = max(rect.width, minimumSize)
        let height = max(rect.height, minimumSize)
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    private static func project(_ frame: CGRect, in bounds: CGRect, scale: CGFloat, offset: CGPoint) -> CGRect {
        CGRect(
            x: (frame.minX - bounds.minX) * scale + offset.x,
            y: (bounds.maxY - frame.maxY) * scale + offset.y,
            width: frame.width * scale,
            height: frame.height * scale
        )
    }

    func windowRect(for state: WindowState) -> CGRect {
        windowRect(for: state.frame)
    }

    /// ミニマップ上のドラッグ差分をmacOS座標系の差分に変換
    func macOSDelta(from minimapDelta: CGSize) -> CGPoint {
        guard scale > 0 else { return .zero }
        return CGPoint(
            x: minimapDelta.width / scale,
            y: -(minimapDelta.height / scale)
        )
    }

    /// パネルの再描画でウィンドウの現在値が変わっても、常に開始位置からの移動量を使う。
    struct Drag {
        let windowId: Int
        private let startOrigin: CGPoint
        private let initialLayout: MinimapLayout
        private(set) var origin: CGPoint

        init(window: WindowState, layout: MinimapLayout) {
            windowId = window.windowId
            startOrigin = window.frame.origin
            origin = startOrigin
            initialLayout = layout
        }

        @discardableResult
        mutating func update(translation: CGSize) -> Bool {
            // パネルのリサイズ後も、開始点からの累積移動量は開始時の倍率で変換する。
            let delta = initialLayout.macOSDelta(from: translation)
            let next = CGPoint(x: startOrigin.x + delta.x, y: startOrigin.y + delta.y)
            guard next.x.isFinite, next.y.isFinite, next != origin else { return false }
            origin = next
            return true
        }
    }

    /// スクリーンとウィンドウをすべて含む範囲（画面外のウィンドウも含める）
    static func totalBounds(screenFrames: [CGRect], windowFrames: some Sequence<CGRect>) -> CGRect {
        let screens = screenFrames.reduce(CGRect.null) { $0.union($1) }
        return windowFrames.reduce(screens) { $0.union($1) }
    }

    @MainActor
    static func computeTotalBounds(states: [WindowState], screenFrames: [CGRect]? = nil) -> CGRect {
        totalBounds(
            screenFrames: screenFrames ?? NSScreen.screens.map(\.frame),
            windowFrames: states.lazy.map(\.displayFrame)
        )
    }

    @MainActor
    static func calculate(
        in availableSize: CGSize,
        states: [WindowState] = [],
        precomputedBounds: CGRect? = nil,
        screenFrames: [CGRect]? = nil
    ) -> Self {
        let screenFrames = screenFrames ?? NSScreen.screens.map(\.frame)
        guard !screenFrames.isEmpty else { return .empty }

        // Use caller-supplied bounds to avoid redundant computation when available
        let totalBounds = precomputedBounds
            ?? computeTotalBounds(states: states, screenFrames: screenFrames)

        let usableWidth = availableSize.width - Self.padding * 2
        let usableHeight = availableSize.height - Self.padding * 2
        // 範囲が空だと倍率が無限大・NaN になり、余白より狭いと負の倍率で反転して描かれるため描画しない
        guard !totalBounds.isNull,
              totalBounds.minX.isFinite, totalBounds.maxY.isFinite,
              totalBounds.width.isFinite, totalBounds.height.isFinite,
              totalBounds.width > 0, totalBounds.height > 0,
              usableWidth.isFinite, usableHeight.isFinite,
              usableWidth > 0, usableHeight > 0 else { return .empty }

        let scaleX = usableWidth / totalBounds.width
        let scaleY = usableHeight / totalBounds.height
        let scale = min(scaleX, scaleY)
        guard scale.isFinite, scale > 0 else { return .empty }

        let scaledWidth = totalBounds.width * scale
        let scaledHeight = totalBounds.height * scale
        let offset = CGPoint(x: (availableSize.width - scaledWidth) / 2, y: (availableSize.height - scaledHeight) / 2)
        return Self(
            screens: screenFrames.map { project($0, in: totalBounds, scale: scale, offset: offset) },
            scale: scale,
            offset: offset,
            rawTotalBounds: totalBounds
        )
    }
}
