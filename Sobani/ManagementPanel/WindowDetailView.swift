import SwiftUI

struct WindowDetailView: View {
    @Bindable var viewModel: ManagementPanelViewModel

    var body: some View {
        let selection = selectedWindows
        if selection.count > 1 {
            multiSelectionView(count: selection.count, opacity: selection.opacity)
        } else if let window = selection.first {
            singleSelectionView(window)
        } else {
            EmptySelectionView(message: L("management.select_window"))
        }
    }

    struct Selection {
        let first: ManagementPanelViewModel.WindowInfo?
        let count: Int
        let opacity: CGFloat
    }

    var selectedWindows: Selection {
        let ids = viewModel.selectedWindowIds
        var first: ManagementPanelViewModel.WindowInfo?
        var count = 0
        var sum: CGFloat = 0
        for window in viewModel.windows where ids.contains(window.windowId) {
            if first == nil { first = window }
            count += 1
            sum += window.opacityLevel
        }
        let opacity = count > 0 && sum.isFinite
            ? GeometryUtils.clampedOpacity(sum / CGFloat(count))
            : AppConstants.opacityMax
        return Selection(first: first, count: count, opacity: opacity)
    }

    // MARK: - Single Selection

    @ViewBuilder
    private func singleSelectionView(
        _ windowInfo: ManagementPanelViewModel.WindowInfo
    ) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Preview
                previewSection(windowInfo)

                Divider()

                // Info card
                infoSection(windowInfo)

                Divider()

                // Actions
                actionsSection(windowInfo)

                Divider()

                // Opacity
                opacitySection(windowInfo.opacityLevel)

                Divider()

                // Ghost Mode
                ghostModeSection(windowInfo)

                // Position & Size
                WindowPositionEditorView(viewModel: viewModel, windowInfo: windowInfo)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Preview

    @ViewBuilder
    private func previewSection(_ window: ManagementPanelViewModel.WindowInfo) -> some View {
        // 変換後の座標では元画像に枠を重ねられないため、窓に表示中の切り出し結果を使う。
        if let originalImage = window.originalImage, let cropRect = window.cropRect, !cropRect.hasImageTransform {
            GroupBox {
                CropOverlayPreviewView(originalImage: originalImage, cropRect: cropRect)
                    .frame(maxWidth: .infinity, maxHeight: AppConstants.managementPreviewMaxHeight)
            }
        } else {
            ImagePreviewBox(image: window.thumbnail)
        }
    }

    // MARK: - Info Section

    @ViewBuilder
    private func infoSection(_ windowInfo: ManagementPanelViewModel.WindowInfo) -> some View {
        DetailInfoLabels(
            name: windowInfo.displayName,
            number: "ID \(windowInfo.windowId)",
            detail: windowInfo.subtitle
        )
    }

    // MARK: - Opacity Section

    @ViewBuilder
    private func opacitySection(_ opacity: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("management.opacity"))
                .font(.subheadline.bold())

            OpacitySliderRow(
                value: opacityBinding(opacity),
                range: AppConstants.opacityMin...AppConstants.opacityMax
            )
        }
    }

    func opacityBinding(_ opacity: CGFloat) -> Binding<CGFloat> {
        let ids = viewModel.selectedWindowIds
        return Binding(get: { opacity }, set: { value in
            // 選択解除後に遅れて届く入力を全ウィンドウに反映しない。
            guard viewModel.isPanelVisible, !ids.isEmpty, ids == viewModel.selectedWindowIds else { return }
            if ids.count == 1, let id = ids.first {
                viewModel.changeOpacity(windowId: id, opacity: value)
            } else {
                viewModel.changeBulkOpacity(opacity: value)
            }
        })
    }

    // MARK: - Ghost Mode Section

    @ViewBuilder
    private func ghostModeSection(_ window: ManagementPanelViewModel.WindowInfo) -> some View {
        if window.isGhostMode {
            VStack(alignment: .leading, spacing: 12) {
                Label(L("management.ghost_mode_section"), systemImage: "ghost")
                    .font(.headline)

                Toggle(
                    L("management.ghost_custom_opacity"),
                    isOn: customGhostEnabled(id: window.windowId, enabled: window.customGhostAlpha != nil)
                )

                if window.customGhostAlpha != nil {
                    OpacitySliderRow(
                        value: customGhostAlpha(id: window.windowId, alpha: window.effectiveGhostAlpha),
                        range: AppConstants.ghostModeAlphaMin...AppConstants.ghostModeAlphaMax,
                        accessibilityTitle: L("management.ghost_alpha"),
                        leadingSystemImage: "eye.slash"
                    )
                } else {
                    Text(L("management.ghost_using_default")
                        + " (\(FormatUtils.formatOpacity(window.effectiveGhostAlpha)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()
        }
    }

    func customGhostEnabled(id: Int, enabled: Bool) -> Binding<Bool> {
        Binding(get: { enabled }, set: { value in
            viewModel.setCustomGhostAlphaEnabled(windowId: id, enabled: value)
        })
    }

    func customGhostAlpha(id: Int, alpha: CGFloat) -> Binding<CGFloat> {
        Binding(get: { alpha }, set: { value in
            viewModel.adjustCustomGhostAlpha(windowId: id, alpha: value)
        })
    }

    // MARK: - Actions Section

    @ViewBuilder
    private func actionsSection(_ window: ManagementPanelViewModel.WindowInfo) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Label(L("management.actions"), systemImage: "square.grid.2x2")
                    .font(.headline)

                HStack(spacing: 8) {
                    actionButton(
                        title: L("floating_menu.crop"),
                        icon: "crop",
                        action: { viewModel.openCropEditor(windowId: window.windowId) }
                    )
                    .disabled(window.isRemovingBackground || window.isEditingCrop)
                    actionButton(
                        title: L("floating_menu.flip"),
                        icon: "arrow.left.and.right.righttriangle.left.righttriangle.right",
                        action: { viewModel.flipWindow(windowId: window.windowId) }
                    )
                    actionButton(
                        title: L("floating_menu.adjust"),
                        icon: "slider.horizontal.3",
                        action: { viewModel.openAdjustPanel(windowId: window.windowId) }
                    )
                    actionButton(
                        title: L("floating_menu.remove_background"),
                        icon: "eraser.fill",
                        action: { viewModel.removeBackground(windowId: window.windowId) }
                    )
                    .disabled(!viewModel.canRemoveBackground(windowId: window.windowId))
                    actionButton(
                        title: L("floating_menu.reset_display"),
                        icon: "arrow.counterclockwise",
                        action: { viewModel.resetDisplay(windowId: window.windowId) }
                    )
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func actionButton(
        title: String, icon: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.title3)
                    .accessibilityHidden(true)
                    .frame(height: 24)
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(.quaternary)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Multi Selection

    @ViewBuilder
    private func multiSelectionView(count: Int, opacity: CGFloat) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 48))
                .accessibilityHidden(true)
                .foregroundStyle(.secondary)

            Text(String(format: L("management.selected_count"), count))
                .font(.title3)
                .foregroundStyle(.secondary)

            Divider()
                .padding(.horizontal, 40)

            opacitySection(opacity)
                .padding(.horizontal, 40)

            Spacer()
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
