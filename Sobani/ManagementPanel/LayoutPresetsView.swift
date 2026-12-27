import SwiftUI

private struct PresetThumbnail: View {
    let state: WindowState
    let imageManager: ImageManager
    @State private var preview: CroppedImageHelper.Preview?

    var body: some View {
        RoundedThumbnail(image: preview?.image, size: RoundedThumbnail.compactSize, iconFont: .caption2)
            .onAppear { refresh() }
            .onChange(of: state) { refresh() }
            .onDisappear { preview = nil }
            .onReceive(imageManager.changedImageNames) { names in
                var changes = CroppedImageHelper.ImageChanges(names, in: imageManager)
                guard let preview, changes.affects(preview, savedName: state.imageName) else { return }
                refresh()
            }
    }

    private func refresh() {
        preview = CroppedImageHelper.previews(for: [state], maxPixelSize: CroppedImageHelper.compactPixelSize, in: imageManager).first
    }
}

struct LayoutPresetsView: View {
    let viewModel: ManagementPanelViewModel
    @Environment(\.panelGlass) private var glass
    private var browser: LayoutPresetBrowser { viewModel.presetBrowser }
    /// 表示中の名前入力シート。リネーム対象はここに保持する（一覧・詳細のどちらからでも同じシートを開く）
    @State private var activeNameSheet: NameSheet?
    @State private var presetToDelete: LayoutPreset?

    private var isShowingDeleteConfirmation: Binding<Bool> {
        Binding(
            get: { presetToDelete != nil },
            set: { presented in
                if !presented { presetToDelete = nil }
            }
        )
    }

    enum NameSheet: Identifiable {
        case save
        case create
        case rename(LayoutPreset)

        var id: String {
            switch self {
            case .save: return "save"
            case .create: return "create"
            case .rename(let preset): return "rename-\(preset.id)"
            }
        }

        var title: String {
            switch self {
            case .save: return L("layout.save_title")
            case .create: return L("layout.create_title")
            case .rename: return L("layout.rename_title")
            }
        }

        /// 重複判定から除外する名前（リネーム時の自分自身。大文字小文字だけの変更を重複扱いしない）
        var excludedName: String? {
            if case .rename(let preset) = self { return preset.name }
            return nil
        }

        @MainActor
        func apply(name: String, to model: ManagementPanelViewModel) {
            switch self {
            case .save:
                guard let states = model.captureCurrentWindowStates(), model.savePreset(name: name, states: states) else {
                    model.appDelegate?.showLayoutError()
                    return
                }
            case .create:
                model.createNewLayout(name: name)
            case .rename(let preset):
                if name != preset.name, !model.renamePreset(preset, to: name) {
                    model.appDelegate?.showLayoutError()
                }
            }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if viewModel.isPanelVisible {
                if let preset = browser.selected {
                    presetDetailScreen(preset: preset)
                } else {
                    presetListScreen
                }
            }

            // Toast banner
            if viewModel.isPanelVisible, let toast = browser.toast {
                HStack(spacing: 12) {
                    switch toast {
                    case .deleted(let preset):
                        Text(String(format: L("layout.deleted_message"), preset.name))
                            .lineLimit(1)
                        Button(L("layout.undo")) {
                            if !viewModel.restoreDeletedPreset(preset) { viewModel.appDelegate?.showLayoutError() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    case .success(let message):
                        Image(systemName: "checkmark.circle")
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                        Text(message)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                .shadow(radius: 4)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: browser.toast)
        .confirmationDialog(
            L("layout.delete_confirm_title"),
            isPresented: isShowingDeleteConfirmation,
            presenting: presetToDelete
        ) { preset in
            Button(L("layout.delete_button"), role: .destructive) {
                if !viewModel.deletePreset(preset) { viewModel.appDelegate?.showLayoutError() }
            }
            Button(L("management.cancel"), role: .cancel) { presetToDelete = nil }
        } message: { preset in
            Text(String(format: L("layout.delete_confirm_message"), preset.name))
        }
        .sheet(item: $activeNameSheet) { sheet in
            PresetNameSheetView(
                title: sheet.title,
                initialName: sheet.excludedName ?? "",
                isNameTaken: { viewModel.presetManager.presetExists(named: $0, excluding: sheet.excludedName) },
                onApply: { name in sheet.apply(name: name, to: viewModel) }
            )
        }
        .onAppear { refreshPresets() }
        .onChange(of: viewModel.isPanelVisible) { _, visible in
            if !visible { clearPresentations() }
        }
        .onDisappear {
            clearPresentations()
            browser.releasePreviews()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            guard viewModel.isPanelVisible, browser.selected != nil else { return }
            browser.updateScreens(ScreenInfo.current())
        }
        // この画面・メニューなど、すべての経路からの保存・更新・削除・リネーム・復元をここで反映する
        .onReceive(NotificationCenter.default.publisher(for: AppConstants.layoutPresetsDidChange, object: viewModel.presetManager)) { _ in
            refreshPresets()
        }
        .onReceive(viewModel.imageManager.changedImageNames) { names in
            guard viewModel.isPanelVisible else { return }
            browser.refresh(.images(names))
        }
    }

    // MARK: - List Screen

    @ViewBuilder
    private var presetListScreen: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack(spacing: 8) {
                ToolbarIconButton(
                    systemImage: "square.and.arrow.down",
                    help: L("layout.save_current")
                ) {
                    activeNameSheet = .save
                }
                .disabled(viewModel.windows.isEmpty)

                ToolbarIconButton(systemImage: "plus.square", help: L("layout.create_new")) {
                    activeNameSheet = .create
                }

                Spacer()
            }
            .modifier(PanelGlassGroup())
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            // List
            if browser.presets.isEmpty {
                EmptySelectionView(
                    message: L("management.select_preset"),
                    icon: "rectangle.3.group"
                )
            } else {
                List {
                    ForEach(browser.presets, id: \.name) { preset in
                        presetRow(for: preset)
                    }
                }
            }
        }
        .modifier(PanelSurface())
    }

    // MARK: - Preset Row

    @ViewBuilder
    private func presetRow(for preset: LayoutPreset) -> some View {
        let select = { browser.openPreset(preset) }
        let actions = makePresetActionButtons(for: preset)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(preset.name)
                    .font(.body)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(preset.name)
                HStack(spacing: 4) {
                    Text(LayoutPresetText.itemsCount(preset.states.count))
                    Text("・")
                    Text(preset.createdAt, style: .date)
                }
                .font(.caption)
                .foregroundStyle(PanelPalette.supportingText)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 4) {
                    ForEach(preset.states.indices.reversed(), id: \.self) { index in
                        PresetThumbnail(state: preset.states[index], imageManager: viewModel.imageManager)
                    }
                }
            }
            .frame(maxWidth: .infinity)

            actions

            Image(systemName: "chevron.right")
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(preset.name)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, select)
        .hoverRowHighlight()
        .contextMenu { actions.menuItems }
    }

    // MARK: - Shared Components

    func makePresetActionButtons(for preset: LayoutPreset) -> PresetActionButtonsView {
        PresetActionButtonsView(
            canApply: !preset.states.isEmpty,
            canUpdate: !viewModel.windows.isEmpty,
            onApply: {
                if !preset.states.isEmpty, !viewModel.applyLayout(preset) { viewModel.appDelegate?.showLayoutError() }
            },
            onUpdate: { viewModel.updateLayout(preset) },
            onRename: { activeNameSheet = .rename(preset) },
            onDelete: { presetToDelete = preset }
        )
    }
}

// MARK: - Detail Screen

extension LayoutPresetsView {
    func windowSelection(in preset: LayoutPreset) -> Binding<Int?> {
        Binding(get: { browser.selectedIndex }, set: { index in
            // 再読み込み前の行番号で別の窓を選択しない。
            guard browser.selected == preset else { return }
            browser.selectWindow(index)
        })
    }

    @ViewBuilder
    private func presetDetailScreen(preset: LayoutPreset) -> some View {
        let states = browser.states
        let previews = browser.previews
        let selection = windowSelection(in: preset)
        VStack(spacing: 0) {
            // Navigation bar
            HStack {
                Button {
                    browser.select(nil)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                        Text(preset.name)
                            .font(.headline)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(preset.name)
                    }
                }
                .buttonStyle(.plain)

                Spacer()

                makePresetActionButtons(for: preset)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider().opacity(glass == .active ? 0 : 1)

            // Minimap
            PresetMinimapView(
                states: states,
                globalGhostAlpha: viewModel.globalGhostAlpha,
                imageAt: { previews[$0].image },
                // 古いプリセットは windowId がすべて 0 のため、ID ではなく位置で選択する
                selectedIndices: browser.selectedIndex.map { [$0] } ?? [],
                onWindowTapped: { selection.wrappedValue = $0 }
            )
            .modifier(PanelSurface())

            Divider().opacity(glass == .active ? 0 : 1)

            // Window list | Window detail (read-only)
            HSplitView {
                presetWindowList(states: states, previews: previews, selection: selection)
                    .splitPanelFrame()
                PresetDetailView(
                    previews: previews,
                    states: states,
                    selectedIndex: browser.selectedIndex
                )
                .splitPanelFrame()
            }
        }
    }

    @ViewBuilder
    private func presetWindowList(
        states: [WindowState], previews: [CroppedImageHelper.Preview], selection: Binding<Int?>
    ) -> some View {
        List(selection: selection) {
            ForEach(states.indices, id: \.self) { index in
                let state = states[index]
                HStack(spacing: 8) {
                    RoundedThumbnail(image: previews[index].image, iconFont: .caption2)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.imageName)
                            .font(.body)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(state.imageName)
                        Text(
                            "\(FormatUtils.formatDimensions(width: state.width, height: state.height))"
                            + " · (\(FormatUtils.integerString(state.originX)), \(FormatUtils.integerString(state.originY)))"
                        )
                            .font(.caption)
                            .foregroundStyle(PanelPalette.supportingText)
                    }

                    Spacer()
                }
                .padding(.vertical, 4)
                .tag(index)
            }
        }
    }
}

// MARK: - Actions

extension LayoutPresetsView {
    private func refreshPresets() {
        guard viewModel.isPanelVisible else { return }
        browser.reload(viewModel.presetManager.loadPresets())
    }

    private func clearPresentations() {
        activeNameSheet = nil
        presetToDelete = nil
        if case .success = browser.toast { browser.dismissToast() }
    }
}

// MARK: - PresetNameSheetView

struct PresetNameSheetView: View {
    let title: String
    /// 正規化済みの名前が既存プリセットと重複するか
    let isNameTaken: (String) -> Bool
    /// 確定時に正規化済みの名前で呼ばれる
    let onApply: (String) -> Void
    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        initialName: String = "",
        isNameTaken: @escaping (String) -> Bool,
        onApply: @escaping (String) -> Void
    ) {
        self.title = title
        self.isNameTaken = isNameTaken
        self.onApply = onApply
        _name = State(initialValue: initialName)
    }

    private var validation: PresetNameValidation {
        PresetNameValidation.validate(name, isNameTaken: isNameTaken)
    }

    var body: some View {
        let displayedValidation = validation
        VStack(spacing: 16) {
            Text(title)
                .font(.headline)
            TextField(
                L("layout.name_placeholder"),
                text: $name,
                prompt: Text(L("layout.name_placeholder")).foregroundStyle(PanelPalette.supportingText)
            )
            .textFieldStyle(.roundedBorder)
            .frame(width: AppConstants.layoutDialogFieldWidth)
            if displayedValidation == .duplicate {
                Label(L("layout.name_exists"), systemImage: "exclamationmark.triangle")
                    .font(.caption)
            }
            HStack {
                Button(L("management.cancel")) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(L("management.apply")) {
                    // 入力直後の Return では、直前の描画時点の名前が残っていることがある。
                    guard let validName = validation.validName else { return }
                    onApply(validName)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(displayedValidation.validName == nil)
            }
            .modifier(PanelGlassButton())
        }
        .padding(20)
        .modifier(PanelPresentation())
    }
}

// MARK: - LayoutPresetText

enum LayoutPresetText {
    private static let itemsCountKey = "layout.items_count"

    static func frontPosition(at index: Int) -> String {
        String(format: L("layout.front_position"), index + 1)
    }

    /// プリセットのウィンドウ数の表示（例: "1 item" / "3 items" / "3件"）。
    ///
    /// 複数形は書式化するときのロケールで選ばれるため、システムではなく表示言語のロケールを渡す
    /// （アプリ内で言語を切り替えたときに、システムの言語の規則で "1 items" にならないように）。
    static func itemsCount(_ count: Int, bundle: Bundle? = sharedLocalizationBundle) -> String {
        let format = bundle.map { NSLocalizedString(itemsCountKey, bundle: $0, comment: "") } ?? L(itemsCountKey)
        let languageCode = bundle?.bundleURL.deletingPathExtension().lastPathComponent
        let locale = languageCode.map { Locale(identifier: $0) } ?? .current
        return String(format: format, locale: locale, count)
    }
}

// MARK: - PresetNameValidation

/// プリセット名の入力検証結果。名前は `LayoutPresetManager.normalizedName` で正規化してから判定する。
enum PresetNameValidation: Equatable {
    /// 空（空白のみを含む）
    case empty
    /// 既存のプリセットと重複する（保存すると上書きしてしまう）
    case duplicate
    /// 使用可能。正規化済みの名前を持つ
    case valid(String)

    var validName: String? {
        if case .valid(let name) = self { return name }
        return nil
    }

    static func validate(_ input: String, isNameTaken: (String) -> Bool) -> Self {
        guard let name = LayoutPresetManager.normalizedName(input) else { return .empty }
        return isNameTaken(name) ? .duplicate : .valid(name)
    }
}

// MARK: - PresetActionButtonsView

struct PresetActionButtonsView: View {
    let canApply: Bool
    let canUpdate: Bool
    let onApply: () -> Void
    let onUpdate: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    @ViewBuilder
    var menuItems: some View {
        Button(action: onApply) { Label(L("layout.apply"), systemImage: "play") }
            .disabled(!canApply)
        Button(action: onUpdate) { Label(L("layout.update"), systemImage: "arrow.triangle.2.circlepath") }
            .disabled(!canUpdate)
        Button(action: onRename) { Label(L("layout.rename"), systemImage: "pencil") }
        Divider()
        Button(role: .destructive, action: onDelete) { Label(L("layout.delete"), systemImage: "trash") }
    }

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                Button(action: onApply) {
                    Image(systemName: "play")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.tint)
                .disabled(!canApply)
                .accessibilityLabel(L("layout.apply"))
                .help(L("layout.apply"))

                Button(action: onUpdate) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .disabled(!canUpdate)
                .accessibilityLabel(L("layout.update"))
                .help(L("layout.update"))
            }

            HStack(spacing: 8) {
                Button(action: onRename) {
                    Image(systemName: "pencil")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("layout.rename"))
                .help(L("layout.rename"))

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("layout.delete"))
                .help(L("layout.delete"))
            }
        }
    }
}
