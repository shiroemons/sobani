import SwiftUI

struct WindowManagementView: View {
    @Bindable var viewModel: ManagementPanelViewModel
    @State private var isMinimapUnlocked = false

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
                    .controlSize(.mini)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.top, 4)

                minimap
            }

            Divider()

            HSplitView {
                WindowListView(viewModel: viewModel)
                    .splitPanelFrame()

                WindowDetailView(viewModel: viewModel)
                    .splitPanelFrame()
            }
        }
    }

    var minimap: PresetMinimapView {
        // 同名でも差し替え前後で画像が異なるため、描画とタップには同じ順序の窓を使う。
        let windows = viewModel.windows
        let selection = viewModel.selectedWindowIds
        return PresetMinimapView(
            states: viewModel.windowStates,
            imageAt: { windows[$0].thumbnail },
            selectedIndices: Set(windows.indices.lazy.filter { selection.contains(windows[$0].windowId) }),
            onWindowTapped: { index in
                guard windows.indices.contains(index) else { return }
                let id = windows[index].windowId
                guard viewModel.findImageWindow(by: id) != nil else { return }
                viewModel.selectedWindowIds = [id]
            },
            isDragEnabled: isMinimapUnlocked,
            onWindowDragChanged: { windowId, newOrigin in
                viewModel.moveWindowDuringDrag(windowId: windowId, origin: newOrigin)
            },
            onWindowDragEnded: { windowId, newOrigin in
                viewModel.finishWindowDrag(windowId: windowId, origin: newOrigin)
            }
        )
    }
}
