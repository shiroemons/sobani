import SwiftUI

struct PresetMinimapView: View {
    /// 一覧と同じ前面順。タップと選択は必ずこの配列の位置で対応づける。
    let states: [WindowState]
    let globalGhostAlpha: CGFloat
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

    // ドラッグ中も、画面一覧と投影範囲は同じ時点の値を使う。
    private struct ScreenLayout {
        let frames: [CGRect]
        let bounds: CGRect
    }

    @State private var screenLayout: ScreenLayout?
    @State private var drag: MinimapLayout.Drag?
    @GestureState private var gestureWindowID: Int?

    var body: some View {
        minimapCanvas
            .onAppear { updateScreenInfo() }
            .onDisappear { finishDrag() }
            .onChange(of: gestureWindowID) { previous, current in
                // 置き換え前のウィンドウに届いたキャンセルで、新しいドラッグを確定しない。
                if current == nil, drag?.windowId == previous { finishDrag() }
            }
            .onChange(of: isDragEnabled) { _, enabled in
                if !enabled { finishDrag() }
            }
            .onChange(of: states) {
                if let drag, states.contains(where: { $0.windowId == drag.windowId }) { return }
                drag = nil
                updateBounds()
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
        updateBounds()
    }

    private func updateScreenInfo() {
        updateBounds(screenFrames: NSScreen.screens.map(\.frame))
    }

    private func updateBounds(screenFrames: [CGRect]? = nil) {
        guard let frames = screenFrames ?? screenLayout?.frames else { return }
        screenLayout = ScreenLayout(
            frames: frames,
            bounds: MinimapLayout.computeTotalBounds(states: states, screenFrames: frames)
        )
    }

    @ViewBuilder
    private var minimapCanvas: some View {
        let contentAspectRatio = screenLayout.flatMap { layout in
            layout.frames.isEmpty ? nil : GeometryUtils.aspectRatio(of: layout.bounds.size)
        }

        // Color.clear properly accepts size constraints from .aspectRatio
        // GeometryReader inside .overlay receives the actual rendered frame size
        Color.clear
            .aspectRatio(contentAspectRatio ?? 16.0 / 9.0, contentMode: .fit)
            .frame(minHeight: MinimapLayout.minimapFallbackHeight, maxHeight: Self.maxHeight)
            .clipped()
            .background { WindowDragBlocker(isEnabled: isDragEnabled) }
            .overlay {
                GeometryReader { geometry in
                    if let screenLayout {
                        let layout = MinimapLayout.calculate(
                            in: geometry.size,
                            precomputedBounds: screenLayout.bounds,
                            screenFrames: screenLayout.frames
                        )
                        if !layout.isEmpty {
                            minimapContent(layout: layout)
                        }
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
        // 実窓と同じ原点から描画し、一覧の更新が遅れてもドラッグ量を二重に加えない。
        let frame = CGRect(origin: activeDrag?.origin ?? state.frame.origin, size: state.frame.size)
        let rect = layout.windowRect(for: frame, minimumSize: Self.minWindowSize)
        let isSelected = selectedIndices.contains(index)
        // 旧プリセットでは ID 0 が重複するため、タップでの選択だけを有効にする。
        let canDrag = isDragEnabled && state.windowId != 0
        let select: () -> Void = { onWindowTapped?(index) }
        minimapWindow(state: state, displayImage: imageAt(index), isSelected: isSelected)
            .frame(width: rect.width, height: rect.height)
            .rotationEffect(.degrees(Double(state.rotationAngle)))
            .offset(x: rect.origin.x, y: rect.origin.y)
            .gesture(
                DragGesture(
                    minimumDistance: AppConstants.minimapDragMinimumDistance,
                    coordinateSpace: .global
                )
                .updating($gestureWindowID) { _, id, _ in id = state.windowId }
                .onChanged { value in
                    guard canDrag else { return }
                    var current = drag ?? MinimapLayout.Drag(window: state, layout: layout)
                    guard current.windowId == state.windowId, current.update(translation: value.translation) else { return }
                    drag = current
                    onWindowDragChanged?(current.windowId, current.origin)
                }
                .onEnded { value in
                    guard drag?.windowId == state.windowId else { return }
                    drag?.update(translation: value.translation)
                    finishDrag()
                },
                including: canDrag ? .all : .subviews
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
            ghostAlpha: state.customGhostAlpha ?? globalGhostAlpha
        )
        RoundedRectangle(cornerRadius: 2)
            .fill(Color.secondary.opacity(0.1))
            .overlay {
                if let displayImage {
                    Image(nsImage: displayImage)
                        .resizable()
                        .scaledToFit()
                        .accessibilityHidden(true)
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

final class DragBlockingView: NSView {
    var isBlockingEnabled = false
    override var mouseDownCanMoveWindow: Bool { !isBlockingEnabled }
}
