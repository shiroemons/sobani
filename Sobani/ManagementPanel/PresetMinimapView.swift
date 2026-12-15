import SwiftUI

struct PresetMinimapView: View {
    /// 一覧と同じ前面順。タップと選択は必ずこの配列の位置で対応づける。
    let states: [WindowState]
    let imageAt: (Int) -> NSImage?
    /// 強調表示する `states` のインデックス。windowId は古いプリセットで重複（すべて 0）しうるため位置で指定する
    var selectedIndices: Set<Int> = []
    /// タップされたウィンドウの `states` のインデックス
    var onWindowTapped: ((Int) -> Void)?
    var isDragEnabled: Bool = false
    var onWindowDragChanged: ((Int, CGPoint) -> Void)?
    var onWindowDragEnded: ((Int, CGPoint) -> Void)?

    private static let maxHeight: CGFloat = 400
    /// ミニマップ上でウィンドウを描く最小サイズ（小さすぎるとタップ・ドラッグできない）
    private static let minWindowSize: CGFloat = 8

    @State private var screenFrames: [CGRect] = NSScreen.screens.map(\.frame)
    /// `.null` の間は描画時に `states` から計算する（初回描画で空の範囲を使わないため）
    @State private var totalBounds: CGRect = .null
    @State private var drag: MinimapLayout.Drag?
    @GestureState private var gestureActive = false

    var body: some View {
        minimapCanvas
            .onAppear { updateScreenInfo() }
            .onDisappear { finishDrag() }
            .onChange(of: gestureActive) { _, active in
                if !active { finishDrag() }
            }
            .onChange(of: isDragEnabled) { _, enabled in
                if !enabled { finishDrag() }
            }
            .onChange(of: states) {
                if let drag, states.contains(where: { $0.windowId == drag.windowId }) { return }
                drag = nil
                updateScreenInfo()
            }
            .onReceive(
                NotificationCenter.default.publisher(
                    for: NSApplication.didChangeScreenParametersNotification
                )
            ) { _ in
                updateScreenInfo()
            }
    }

    /// キャンセル時も実窓は移動済みなので、最後の位置を確定して自動復元の対象から外す。
    private func finishDrag() {
        guard let drag else { return }
        self.drag = nil
        if states.contains(where: { $0.windowId == drag.windowId }) {
            onWindowDragEnded?(drag.windowId, drag.origin)
        }
        updateScreenInfo()
    }

    private func updateScreenInfo() {
        screenFrames = NSScreen.screens.map(\.frame)
        totalBounds = MinimapLayout.computeTotalBounds(states: states, screenFrames: screenFrames)
    }

    @ViewBuilder
    private var minimapCanvas: some View {
        let effectiveBounds = totalBounds.isNull
            ? MinimapLayout.computeTotalBounds(states: states, screenFrames: screenFrames)
            : totalBounds
        let contentAspectRatio = effectiveBounds.width > 0 && effectiveBounds.height > 0 && !screenFrames.isEmpty
            ? effectiveBounds.width / effectiveBounds.height
            : 16.0 / 9.0

        // Color.clear properly accepts size constraints from .aspectRatio
        // GeometryReader inside .overlay receives the actual rendered frame size
        Color.clear
            .aspectRatio(contentAspectRatio, contentMode: .fit)
            .frame(minHeight: MinimapLayout.minimapFallbackHeight, maxHeight: Self.maxHeight)
            .clipped()
            .background { WindowDragBlocker(isEnabled: isDragEnabled) }
            .overlay {
                GeometryReader { geometry in
                    let layout = MinimapLayout.calculate(
                        in: geometry.size,
                        precomputedBounds: effectiveBounds,
                        screenFrames: screenFrames
                    )
                    if !layout.isEmpty {
                        minimapContent(layout: layout)
                    }
                }
            }
            .overlay {
                if isDragEnabled {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.orange.opacity(0.08))
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: isDragEnabled)
    }

    @ViewBuilder
    private func minimapContent(layout: MinimapLayout) -> some View {
        ZStack(alignment: .topLeading) {
            // Screens
            ForEach(layout.screens.indices, id: \.self) { index in
                let screenRect = layout.screens[index]
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.secondary.opacity(0.5), lineWidth: 1)
                    .fill(Color.secondary.opacity(0.05))
                    .frame(width: screenRect.width, height: screenRect.height)
                    .offset(x: screenRect.origin.x, y: screenRect.origin.y)
            }

            // Windows（背面から描く）
            ForEach(states.indices.reversed(), id: \.self) { index in
                minimapWindowItem(index: index, layout: layout)
            }
        }
    }

    @ViewBuilder
    private func minimapWindowItem(index: Int, layout: MinimapLayout) -> some View {
        let state = states[index]
        let activeDrag = drag?.windowId == state.windowId ? drag : nil
        // ドラッグ中は開始位置 + ドラッグ量で描く（ドラッグ中に状態が更新されても二重に動かないように）
        let windowRect = layout.windowRect(for: CGRect(origin: activeDrag?.startOrigin ?? state.frame.origin, size: state.frame.size))
        let displayOffset = activeDrag?.offset ?? .zero
        let width = max(windowRect.width, Self.minWindowSize)
        let height = max(windowRect.height, Self.minWindowSize)
        let isSelected = selectedIndices.contains(index)
        let select: () -> Void = { onWindowTapped?(index) }
        minimapWindow(state: state, displayImage: imageAt(index), isSelected: isSelected)
            .frame(width: width, height: height)
            .rotationEffect(.degrees(Double(state.rotationAngle)))
            .offset(
                x: windowRect.midX - width / 2 + displayOffset.width,
                y: windowRect.midY - height / 2 + displayOffset.height
            )
            .gesture(
                DragGesture(
                    minimumDistance: isDragEnabled
                        ? AppConstants.minimapDragMinimumDistance : .infinity,
                    coordinateSpace: .global
                )
                .updating($gestureActive) { _, active, _ in active = true }
                .onChanged { value in
                    // 旧プリセットの ID 0 は一覧表示専用。実窓のドラッグは一意な ID で追跡する。
                    guard isDragEnabled, state.windowId != 0 else { return }
                    var current = drag ?? MinimapLayout.Drag(window: state)
                    guard current.windowId == state.windowId else { return }
                    current.update(translation: value.translation, layout: layout)
                    drag = current
                    onWindowDragChanged?(current.windowId, current.origin)
                }
                .onEnded { value in
                    guard drag?.windowId == state.windowId else { return }
                    drag?.update(translation: value.translation, layout: layout)
                    finishDrag()
                }
            )
            .onTapGesture(perform: select)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(state.imageName)
            .accessibilityValue(LayoutPresetText.frontPosition(at: index))
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityAction(.default, select)
    }

    @ViewBuilder
    private func minimapWindow(state: WindowState, displayImage: NSImage?, isSelected: Bool) -> some View {
        let opacity = GeometryUtils.effectiveOpacity(
            state.opacityLevel, isGhost: state.isGhostMode,
            ghostAlpha: state.customGhostAlpha ?? GhostModeSettings.globalAlpha
        )
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.secondary.opacity(0.1))
            .overlay {
                if let displayImage {
                    Image(nsImage: displayImage)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(x: state.isFlippedHorizontally ? -1 : 1, y: 1)
                        .opacity(Double(opacity))
                        .clipped()
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 2)
                    .stroke(
                        isSelected ? Color.accentColor : Color.accentColor.opacity(0.6),
                        style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: state.isHidden ? [3, 2] : [])
                    )
            )
            .opacity(state.isHidden ? 0.3 : 1)
    }
}

private struct WindowDragBlocker: NSViewRepresentable {
    let isEnabled: Bool

    func makeNSView(context: Context) -> DragBlockingView {
        DragBlockingView()
    }

    func updateNSView(_ nsView: DragBlockingView, context: Context) {
        nsView.isBlockingEnabled = isEnabled
    }
}

private final class DragBlockingView: NSView {
    var isBlockingEnabled = false
    override var mouseDownCanMoveWindow: Bool { !isBlockingEnabled }
}
