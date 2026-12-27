import SwiftUI

struct WindowListView: View {
    @Bindable var viewModel: ManagementPanelViewModel
    @State private var showingImagePicker: Bool
    @State private var pendingDeletion: ManagementPanelViewModel.WindowDeletion?

    init(viewModel: ManagementPanelViewModel) {
        self.viewModel = viewModel
        _showingImagePicker = State(initialValue: false)
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar

            // 最後のウィンドウを閉じるとアプリが終了するため通常は表示されない（復元中など一時的に空になった場合の表示）
            if viewModel.windows.isEmpty {
                emptyState
            } else {
                windowList
            }

            statusBar
        }
        .confirmationDialog(
            pendingDeletion?.title ?? "",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { deletion in
            Button(L("management.context.close"), role: .destructive) {
                viewModel.deleteWindows(windowIds: deletion.windowIds)
            }
            Button(L("management.cancel"), role: .cancel) { pendingDeletion = nil }
        } message: { _ in
            Text(L("quit.confirm_message"))
        }
        .onChange(of: viewModel.isPanelVisible) { _, visible in
            // 管理パネルは再利用されるため、閉じた時点の選択や確認を次回に持ち越さない。
            if !visible {
                showingImagePicker = false
                pendingDeletion = nil
            }
        }
    }

    // MARK: - Toolbar

    @ViewBuilder
    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(L("management.all_label"))
                    .font(.caption)
                    .foregroundStyle(PanelPalette.supportingText)

                ToolbarIconButton(systemImage: AppConstants.visibleWindowSymbol, help: L("management.show_all"), action: viewModel.showAllWindows)

                ToolbarIconButton(systemImage: AppConstants.hiddenWindowSymbol, help: L("management.hide_all"), action: viewModel.hideAllWindows)

                ToolbarIconButton(systemImage: AppConstants.ghostModeSymbol, help: L("management.ghost_all"), action: viewModel.ghostAllWindows)

                ToolbarIconButton(systemImage: AppConstants.normalModeSymbol, help: L("management.unghost_all"), action: viewModel.unghostAllWindows)
            }

            Spacer()

            ToolbarIconButton(systemImage: "plus", help: L("management.add_image")) {
                showingImagePicker.toggle()
            }
            .popover(isPresented: $showingImagePicker, arrowEdge: .bottom) {
                RegisteredImagePicker(viewModel: viewModel, isPresented: $showingImagePicker)
            }
        }
        .modifier(PanelGlassGroup())
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Window List

    @ViewBuilder
    private var windowList: some View {
        let rows = viewModel.windows
        List(selection: $viewModel.selectedWindowIds) {
            ForEach(rows) { windowInfo in
                WindowListRow(
                    windowInfo: windowInfo,
                    viewModel: viewModel,
                    onRequestDelete: { pendingDeletion = viewModel.requestDeletion(of: [windowInfo.windowId]) }
                )
                .tag(windowInfo.windowId)
            }
            .onMove(perform: viewModel.moveHandler(for: rows))
        }
        .onDeleteCommand {
            pendingDeletion = viewModel.requestDeletion(of: viewModel.selectedWindowIds)
        }
    }

    // MARK: - Empty State

    @ViewBuilder
    private var emptyState: some View {
        EmptySelectionView(
            message: L("management.no_windows"),
            icon: "photo.on.rectangle.angled",
            actionTitle: L("management.add_image"),
            action: { viewModel.addImageFromFile() }
        )
    }

    // MARK: - Status Bar

    @ViewBuilder
    private var statusBar: some View {
        let visibleCount = viewModel.visibleWindowCount
        let totalCount = viewModel.windows.count
        HStack {
            Text(String(format: L("management.status_format"), visibleCount, totalCount))
                .font(.caption)
                .foregroundStyle(PanelPalette.supportingText)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }
}

// MARK: - Registered Image Picker

struct RegisteredImagePreviewState {
    private(set) var name: String?
    private(set) var preview: NSImage?

    mutating func update(_ image: String, isVisible: Bool, load: (String) -> NSImage?) {
        if isVisible {
            guard name != image else { return }
            name = image
            preview = load(image)
        } else if name == image {
            clear()
        }
    }

    mutating func refresh(changedNames: Set<String>, load: (String) -> NSImage?) {
        guard let name, changedNames.contains(name) else { return }
        preview = load(name)
    }

    mutating func clear() {
        name = nil
        preview = nil
    }
}

struct RegisteredImagePicker: View {
    let viewModel: ManagementPanelViewModel
    @Binding var isPresented: Bool
    @State private var hover: RegisteredImagePreviewState

    init(viewModel: ManagementPanelViewModel, isPresented: Binding<Bool>) {
        self.viewModel = viewModel
        _isPresented = isPresented
        _hover = State(initialValue: RegisteredImagePreviewState())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                isPresented = false
                viewModel.addImageFromFile()
            } label: {
                Label(L("management.add_new_image"), systemImage: "doc.badge.plus")
            }
            .modifier(PanelGlassButton())
            .buttonStyle(.plain)
            .padding(8)
            if !viewModel.imageManager.sets.collections.isEmpty {
                Menu("画像セット", content: setChoices)
                .padding(.horizontal, 8)
            }
            Divider()
            Text(L("management.registered_images"))
                .font(.caption)
                .foregroundStyle(PanelPalette.supportingText)
                .padding(.horizontal, 8)
                .padding(.top, 8)
                .padding(.bottom, 4)
            if viewModel.registeredImageNames.isEmpty {
                Text(L("management.no_registered_images"))
                    .foregroundStyle(PanelPalette.supportingText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding()
            } else {
                HStack(spacing: 0) {
                    imageList
                    Divider()
                    ImagePickerPreview(hover: hover)
                        .frame(width: AppConstants.managementImagePickerPreviewWidth)
                        .frame(maxHeight: .infinity)
                }
            }
        }
        .frame(
            width: AppConstants.managementImagePickerPopoverWidth,
            height: AppConstants.managementImagePickerPopoverHeight
        )
        .modifier(PanelPresentation())
        // パネル非表示による閉じ方も親の WindowListView が制御するため、破棄はここに集約する。
        .onDisappear { hover.clear() }
        .onReceive(viewModel.imageManager.changedImageNames) { names in
            hover.refresh(changedNames: names, load: viewModel.registeredImagePreview)
        }
    }

    func setChoices() -> some View {
        ForEach(viewModel.imageManager.sets.collections) { set in
            Button(set.name, action: setAction(set, addSet))
                .disabled(set.active.isEmpty)
        }
    }

    func addSet(_ set: ImageSet) {
        isPresented = false
        viewModel.appDelegate?.addSetWindow(set)
    }

    private var imageList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(viewModel.registeredImageNames, id: \.self) { name in
                    Button {
                        isPresented = false
                        viewModel.addFromRegisteredImage(name: name)
                    } label: {
                        Text(name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(hover.name == name ? Color.accentColor.opacity(0.15) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(name)
                    .onRowHover { hover.update(name, isVisible: $0, load: viewModel.registeredImagePreview) }
                }
            }
            .padding(4)
        }
        .frame(width: AppConstants.managementImagePickerListWidth)
    }
}

struct ImagePickerPreview: View {
    let hover: RegisteredImagePreviewState

    var body: some View {
        if let image = hover.preview, let name = hover.name {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .accessibilityLabel(name)
                .frame(maxWidth: 150, maxHeight: 150)
        } else {
            Image(systemName: "photo")
                .font(.system(size: 36))
                .accessibilityHidden(true)
                .foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Window List Row

struct WindowListRow: View {
    let windowInfo: ManagementPanelViewModel.WindowInfo
    let viewModel: ManagementPanelViewModel
    let onRequestDelete: () -> Void

    func toggleVisibility() {
        viewModel.toggleHidden(windowId: windowInfo.windowId)
    }

    func toggleGhostMode() {
        viewModel.toggleGhostMode(windowId: windowInfo.windowId)
    }

    private var windowDescription: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(windowInfo.displayName)
                .font(.body)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(windowInfo.displayName)
            Text(windowInfo.listSubtitle)
                .font(.caption)
                .foregroundStyle(PanelPalette.supportingText)
                .lineLimit(1)
                .help(windowInfo.listSubtitle)
        }
    }

    var body: some View {
        // 現在の状態を示すアイコン（インラインボタン用）
        let visibilityStateIcon = windowInfo.isHidden
            ? AppConstants.hiddenWindowSymbol : AppConstants.visibleWindowSymbol
        let ghostStateIcon = windowInfo.isGhostMode
            ? AppConstants.ghostModeSymbol : AppConstants.normalModeSymbol

        // 次のアクションを示すアイコン（コンテキストメニュー用）- 状態の反転
        let visibilityActionIcon = windowInfo.isHidden
            ? AppConstants.visibleWindowSymbol : AppConstants.hiddenWindowSymbol
        let ghostActionIcon = windowInfo.isGhostMode
            ? AppConstants.normalModeSymbol : AppConstants.ghostModeSymbol

        // ラベル
        let visibilityLabel = windowInfo.isHidden
            ? L("management.context.show") : L("management.context.hide")
        let ghostLabel = windowInfo.isGhostMode
            ? L("management.context.ghost_off") : L("management.context.ghost_on")

        HStack(spacing: 8) {
            // Drag handle
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .font(.caption)

            // Thumbnail
            RoundedThumbnail(image: windowInfo.thumbnail)
                .opacity(windowInfo.isHidden ? 0.5 : 1)

            windowDescription

            Spacer()

            // Visibility toggle
            Button(action: toggleVisibility) {
                Image(systemName: visibilityStateIcon)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(windowInfo.isHidden ? .secondary : .primary)
            .accessibilityLabel(visibilityLabel)

            // Ghost toggle
            Button(action: toggleGhostMode) {
                Image(systemName: ghostStateIcon)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(windowInfo.isGhostMode ? Color.accentColor : Color.secondary)
            .accessibilityLabel(ghostLabel)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button(action: toggleVisibility) {
                Label(visibilityLabel, systemImage: visibilityActionIcon)
            }

            Button(action: toggleGhostMode) {
                Label(ghostLabel, systemImage: ghostActionIcon)
            }

            Divider()

            Button {
                viewModel.duplicateWindow(windowId: windowInfo.windowId)
            } label: {
                Label(L("management.context.duplicate"), systemImage: "doc.on.doc")
            }

            Button {
                viewModel.centerWindow(windowId: windowInfo.windowId)
            } label: {
                Label(L("management.context.center"), systemImage: "arrow.up.left.and.arrow.down.right")
            }

            Divider()

            Button(action: onRequestDelete) {
                Label(L("management.context.close"), systemImage: AppConstants.closeSymbol)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            [
                windowInfo.displayName,
                windowInfo.listSubtitle,
                windowInfo.isHidden ? L("status.hidden") : L("status.showing"),
                windowInfo.isGhostMode ? L("ghost.toggle") : nil
            ]
            .compactMap { $0 }
            .joined(separator: ", ")
        )
    }

}
