import SwiftUI

struct WindowManagementView: View {
    let viewModel: ManagementPanelViewModel
    @Environment(\.panelGlass) private var glass
    @State private var isMinimapUnlocked: Bool

    init(viewModel: ManagementPanelViewModel) {
        self.viewModel = viewModel
        _isMinimapUnlocked = State(initialValue: false)
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 4) {
                HStack {
                    Toggle(isOn: $isMinimapUnlocked) {
                        Label(
                            L("minimap_placement_mode"),
                            systemImage: isMinimapUnlocked ? "lock.open" : "lock"
                        )
                    }
                    .toggleStyle(.switch)
                    .accessibilityLabel(L("minimap_placement_mode"))
                    .controlSize(.mini)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.top, 4)

                minimap
            }
            .modifier(PanelSurface())

            Divider().opacity(glass == .active ? 0 : 1)

            HSplitView {
                WindowListView(viewModel: viewModel)
                    .splitPanelFrame(minWidth: 320)

                WindowDetailView(viewModel: viewModel)
                    .splitPanelFrame(minWidth: 320)
            }
        }
    }

    var minimap: PresetMinimapView {
        // 同名でも差し替え前後で画像が異なるため、描画とタップには同じ順序の窓を使う。
        let windows = viewModel.windows
        let selection = viewModel.selectedWindowIds
        return PresetMinimapView(
            states: viewModel.windowStates,
            globalGhostAlpha: viewModel.globalGhostAlpha,
            imageAt: { windows[$0].thumbnail },
            selectedIndices: Set(windows.indices.lazy.filter { selection.contains(windows[$0].windowId) }),
            onWindowTapped: { index in
                guard viewModel.isShowingWindows, windows.indices.contains(index) else { return }
                let id = windows[index].windowId
                guard viewModel.findImageWindow(by: id) != nil else { return }
                viewModel.selectedWindowIds = [id]
            },
            isDragEnabled: isMinimapUnlocked,
            onWindowDragChanged: viewModel.moveWindowDuringDrag,
            onWindowDragEnded: viewModel.finishWindowDrag
        )
    }
}
