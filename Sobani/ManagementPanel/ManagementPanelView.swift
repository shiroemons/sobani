import SwiftUI

struct ManagementPanelView: View {
    @Bindable var viewModel: ManagementPanelViewModel
    @State private var columnVisibility: NavigationSplitViewVisibility
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @AppStorage private var glassEnabled: Bool

    init(viewModel: ManagementPanelViewModel) {
        self.viewModel = viewModel
        _columnVisibility = State(initialValue: .all)
        _glassEnabled = viewModel.preferences.panelGlassStorage
    }

    var body: some View {
        let glass = PanelGlass(enabled: glassEnabled, reduceTransparency: reduceTransparency)
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarContent
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(200)
        } detail: {
            detailContent
        }
        .navigationTitle(viewModel.activeTab.label)
        // サイドバーを折りたたんでも、管理パネル内で設定に切り替えられるようにする。
        .background {
            Button(L("management.settings")) { viewModel.selectedTab = .settings }
                .keyboardShortcut(",", modifiers: .command)
                .hidden()
        }
        .background { PanelBackground(glass: glass) }
        .id(viewModel.languageRefreshId)
        .environment(\.locale, viewModel.currentLocale)
        .environment(\.panelGlass, glass)
        .navigationSplitViewStyle(.balanced)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
                } label: {
                    Image(systemName: "sidebar.left")
                        .accessibilityLabel(L("management.toggle_sidebar"))
                }
            }
        }
        .frame(
            minWidth: AppConstants.managementPanelMinimumContentSize.width, idealWidth: AppConstants.managementPanelWidth,
            minHeight: AppConstants.managementPanelMinimumContentSize.height, idealHeight: AppConstants.managementPanelHeight
        )
    }

    private var sidebarContent: some View {
        List(selection: $viewModel.selectedTab) {
            ForEach(ManagementPanelViewModel.ManagementTab.allCases) { tab in
                Label(tab.label, systemImage: tab.iconName)
                    .fontWeight(viewModel.selectedTab == tab ? .semibold : .regular)
                    .listRowSeparator(.hidden)
                    .tag(tab)
            }
        }
        // 非アクティブ時もラベルの濃さを保ち、選択色と前景色はシステムに任せる。
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.activeTab {
        case .images:
            WindowManagementView(viewModel: viewModel)
        case .layouts:
            LayoutPresetsView(viewModel: viewModel)
        case .sets:
            if viewModel.isPanelVisible { ImageSetsView(model: viewModel) }
        case .registeredImages:
            if viewModel.isPanelVisible {
                RegisteredImagesView(viewModel: viewModel)
            }
        case .logs:
            PositionLogView(viewModel: viewModel)
        case .defaultImage:
            if viewModel.isPanelVisible {
                defaultImagePanel
            }
        case .settings:
            if viewModel.isPanelVisible {
                SettingsView(viewModel: viewModel.settingsModel)
            }
        }
    }

    private var defaultImagePanel: some View {
        VStack(spacing: 16) {
            PanelImagePreview(
                viewModel: viewModel,
                name: AppConstants.defaultImageName,
                maxPixelSize: AppConstants.managementPanelHeight * 2
            ) { image in
                ImagePreviewBox(image: image, maxHeight: .infinity)
            }

            Text(L("management.default_image_hint"))
                .font(.callout)
                .foregroundStyle(PanelPalette.supportingText)
                .multilineTextAlignment(.center)

            Button(L("image.default_change")) {
                Task { await viewModel.changeDefaultImage() }
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
        .modifier(PanelSurface())
    }
}
