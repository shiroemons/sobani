import SwiftUI

struct RegisteredImagesView: View {
    @Bindable var viewModel: ManagementPanelViewModel
    @State private var imageToDelete: RegisteredImageDeletion?

    var body: some View {
        Group {
            if viewModel.registeredImageNames.isEmpty {
                noImagesEmptyState
                    .modifier(PanelSurface())
            } else {
                HSplitView {
                    imageListPanel
                        .splitPanelFrame()

                    detailPanel
                        .splitPanelFrame()
                }
            }
        }
        .confirmationDialog(
            L("registered_images.delete_confirm_title"),
            isPresented: Binding(
                get: { imageToDelete != nil },
                set: { if !$0 { imageToDelete = nil } }
            ),
            titleVisibility: .visible,
            presenting: imageToDelete
        ) { deletion in
            Button(L("registered_images.delete"), role: .destructive) {
                if !deletion.perform(notifying: viewModel.appDelegate) {
                    viewModel.refreshRegisteredImageNames()
                }
            }
            Button(L("management.cancel"), role: .cancel) {
                imageToDelete = nil
            }
        } message: { deletion in
            Text(deletion.message)
        }
    }

    // MARK: - Image List Panel

    @ViewBuilder
    private var imageListPanel: some View {
        VStack(spacing: 0) {
            listToolbar

            imageList
        }
    }

    @ViewBuilder
    private var listToolbar: some View {
        HStack {
            Spacer()

            ToolbarIconButton(systemImage: "plus", help: L("registered_images.add")) {
                viewModel.addImageFromFile(createWindow: false)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var imageList: some View {
        List(selection: $viewModel.selectedRegisteredImageName) {
            ForEach(viewModel.registeredImageNames, id: \.self) { name in
                PanelImagePreview(
                    viewModel: viewModel,
                    name: name,
                    maxPixelSize: CroppedImageHelper.compactPixelSize
                ) {
                    ImageListRow(name: name, thumbnail: $0, windowCount: viewModel.windowCountUsingImage(named: name))
                }
                .tag(name)
                .contextMenu {
                    addWindowButton(name: name)
                    Divider()
                    deleteButton(name: name)
                }
            }
        }
    }

    // MARK: - Detail Panel

    @ViewBuilder
    private var detailPanel: some View {
        if let name = viewModel.selectedRegisteredImageName {
            imageDetailView(name: name)
        } else {
            noSelectionEmptyState
        }
    }

    @ViewBuilder
    private func imageDetailView(name: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Preview
                PanelImagePreview(
                    viewModel: viewModel,
                    name: name,
                    maxPixelSize: AppConstants.managementPreviewMaxHeight
                ) {
                    ImagePreviewBox(image: $0)
                }

                Divider()

                // Info
                infoSection(name: name)

                Divider()

                // Actions
                actionsSection(name: name)
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Info Section

    @ViewBuilder
    private func infoSection(name: String) -> some View {
        let windowCount = viewModel.windowCountUsingImage(named: name)

        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(L("registered_images.file_name"))
                    .font(.subheadline.bold())
            } icon: {
                Image(systemName: "doc")
            }

            Text(name)
                .font(.body)
                .lineLimit(2)
                .truncationMode(.middle)
                .help(name)

            Divider()

            Label {
                Text(L("registered_images.usage_count"))
                    .font(.subheadline.bold())
            } icon: {
                Image(systemName: "photo.on.rectangle")
            }

            HStack(spacing: 6) {
                Text("\(windowCount)")
                    .font(.body.monospaced())

                let inUse = windowCount > 0
                Text(L(inUse ? "registered_images.in_use" : "registered_images.not_in_use"))
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(inUse ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12))
                    .clipShape(Capsule())
            }
        }
    }

    // MARK: - Actions Section

    @ViewBuilder
    private func actionsSection(name: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            addWindowButton(name: name)
            deleteButton(name: name)
        }
        .buttonStyle(.bordered)
    }

    private func addWindowButton(name: String) -> some View {
        Button {
            viewModel.addFromRegisteredImage(name: name)
        } label: {
            Label(L("registered_images.add_as_window"), systemImage: "plus.rectangle")
                .frame(maxWidth: .infinity)
        }
    }

    private func deleteButton(name: String) -> some View {
        Button(role: .destructive) {
            requestDelete(name: name)
        } label: {
            Label(L("registered_images.delete"), systemImage: "trash")
                .frame(maxWidth: .infinity)
        }
    }

    private func requestDelete(name: String) {
        guard let deletion = viewModel.imageDeletion(named: name) else {
            viewModel.refreshRegisteredImageNames()
            AlertFactory.showImageDeletionError(using: viewModel.appDelegate?.presentAlert)
            return
        }
        imageToDelete = deletion
    }

    // MARK: - Empty States

    @ViewBuilder
    private var noImagesEmptyState: some View {
        EmptySelectionView(
            message: L("registered_images.empty"),
            icon: "photo.stack",
            hint: L("registered_images.empty_hint"),
            actionTitle: L("registered_images.add"),
            action: { viewModel.addImageFromFile(createWindow: false) }
        )
    }

    @ViewBuilder
    private var noSelectionEmptyState: some View {
        EmptySelectionView(message: L("registered_images.select_image"), icon: "photo.stack")
    }
}

// MARK: - 画像プレビュー

struct PanelImagePreview<Content: View>: View {
    let viewModel: ManagementPanelViewModel
    let name: String
    let maxPixelSize: CGFloat
    let content: (NSImage?) -> Content
    @State private var source: RegisteredImagePreviewState

    init(
        viewModel: ManagementPanelViewModel, name: String, maxPixelSize: CGFloat,
        content: @escaping (NSImage?) -> Content
    ) {
        self.viewModel = viewModel
        self.name = name
        self.maxPixelSize = maxPixelSize
        self.content = content
        _source = State(initialValue: RegisteredImagePreviewState())
    }

    var body: some View {
        content(source.name == name ? source.preview : nil)
            .onAppear { source.update(name, isVisible: true, load: load) }
            .onDisappear { source.clear() }
            .onChange(of: name) {
                guard source.name != nil else { return }
                source.update(name, isVisible: true, load: load)
            }
            // 一括変更で同名の画像が差し替わると、一覧のファイル名だけでは変更を検出できない。
            .onReceive(viewModel.imageManager.changedImageNames) { names in
                source.refresh(changedNames: names, load: load)
            }
    }

    private func load(_ name: String) -> NSImage? {
        viewModel.imagePreview(name: name, maxPixelSize: maxPixelSize)
    }
}

// MARK: - Image List Row

private struct ImageListRow: View {
    let name: String
    let thumbnail: NSImage?
    let windowCount: Int

    var body: some View {
        HStack(spacing: 8) {
            RoundedThumbnail(image: thumbnail)

            Text(name)
                .font(.body)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(name)

            Spacer()

            if windowCount > 0 {
                Text("\(windowCount)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor.opacity(0.18))
                    .clipShape(Capsule())
            }
        }
        .padding(.vertical, 2)
    }

}
