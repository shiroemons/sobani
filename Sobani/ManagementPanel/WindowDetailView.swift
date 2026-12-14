import SwiftUI

struct WindowDetailView: View {
    @Bindable var viewModel: ManagementPanelViewModel

    var body: some View {
        let selectedIds = viewModel.selectedWindowIds
        let selectedWindows = viewModel.windows.filter { selectedIds.contains($0.windowId) }

        if selectedWindows.count == 1, let windowInfo = selectedWindows.first {
            singleSelectionView(windowInfo)
        } else if selectedWindows.count > 1 {
            multiSelectionView(selectedWindows)
        } else {
            EmptySelectionView(message: L("management.select_window"))
        }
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
                opacitySection(windowInfo)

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
    private func opacitySection(_ windowInfo: ManagementPanelViewModel.WindowInfo) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("management.opacity"))
                .font(.subheadline.bold())

            OpacitySliderRow(
                value: Binding(
                    get: { windowInfo.opacityLevel },
                    set: { newValue in
                        viewModel.changeOpacity(windowId: windowInfo.windowId, opacity: newValue)
                    }
                ),
                range: AppConstants.opacityMin...AppConstants.opacityMax
            )
        }
    }

    // MARK: - Ghost Mode Section

    @ViewBuilder
    private func ghostModeSection(_ window: ManagementPanelViewModel.WindowInfo) -> some View {
        if window.isGhostMode {
            VStack(alignment: .leading, spacing: 12) {
                Label(L("management.ghost_mode_section"), systemImage: "ghost")
                    .font(.headline)

                Toggle(L("management.ghost_custom_opacity"), isOn: Binding(
                    get: { window.customGhostAlpha != nil },
                    set: { enabled in
                        if enabled {
                            viewModel.setCustomGhostAlpha(
                                windowId: window.windowId,
                                alpha: window.effectiveGhostAlpha
                            )
                        } else {
                            viewModel.clearCustomGhostAlpha(windowId: window.windowId)
                        }
                    }
                ))

                if window.customGhostAlpha != nil {
                    OpacitySliderRow(
                        value: Binding(
                            get: { window.effectiveGhostAlpha },
                            set: { newValue in
                                viewModel.setCustomGhostAlpha(windowId: window.windowId, alpha: newValue)
                            }
                        ),
                        range: AppConstants.ghostModeAlphaMin...AppConstants.ghostModeAlphaMax,
                        leadingSystemImage: "eye.slash"
                    )
                } else {
                    Text(L("management.ghost_using_default")
                        + " (\(FormatUtils.formatOpacity(GhostModeSettings.globalAlpha)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()
        }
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
    private func multiSelectionView(_ selectedWindows: [ManagementPanelViewModel.WindowInfo]) -> some View {
        let averageOpacity: CGFloat = {
            guard !selectedWindows.isEmpty else { return AppConstants.opacityMax }
            let sum = selectedWindows.reduce(CGFloat.zero) { $0 + $1.opacityLevel }
            guard sum.isFinite else { return AppConstants.opacityMax }
            return GeometryUtils.clampedOpacity(sum / CGFloat(selectedWindows.count))
        }()

        VStack(spacing: 16) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)

            Text(String(format: L("management.selected_count"), selectedWindows.count))
                .font(.title3)
                .foregroundStyle(.secondary)

            Divider()
                .padding(.horizontal, 40)

            // Bulk opacity slider
            VStack(alignment: .leading, spacing: 8) {
                Text(L("management.opacity"))
                    .font(.subheadline.bold())

                OpacitySliderRow(
                    value: Binding(
                        get: { averageOpacity },
                        set: { newValue in
                            viewModel.changeBulkOpacity(opacity: newValue)
                        }
                    ),
                    range: AppConstants.opacityMin...AppConstants.opacityMax
                )
            }
            .padding(.horizontal, 40)

            Spacer()
        }
        .padding(.top, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
