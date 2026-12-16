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
        .navigationTitle(glass == .active ? viewModel.activeTab.label : L("management.title"))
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
            minWidth: AppConstants.managementPanelWidth,
            minHeight: AppConstants.managementPanelHeight
        )
    }

    @ViewBuilder
    private var sidebarContent: some View {
        VStack(spacing: 0) {
            List(
                ManagementPanelViewModel.ManagementTab.topTabs,
                selection: $viewModel.selectedTab
            ) { tab in
                sidebarLabel(for: tab)
                    .listItemTint(.monochrome)
                    .listRowSeparator(.hidden)
                    .tag(tab)
            }
            // サイドバー専用スタイルでは非アクティブ時にラベル全体が薄くなる。
            .listStyle(.inset)
            .scrollContentBackground(.hidden)

            let logs = ManagementPanelViewModel.ManagementTab.logs
            sidebarButton(title: logs.label, symbol: logs.iconName, selected: viewModel.selectedTab == logs) {
                viewModel.selectedTab = .logs
            }
            .padding(.top, 8)
            sidebarButton(title: L("menu.settings"), symbol: "gearshape", selected: false) {
                viewModel.appDelegate?.showSettings()
            }
            .keyboardShortcut(",", modifiers: .command)
            .padding(.bottom, 8)
        }
    }

    private func sidebarLabel(for tab: ManagementPanelViewModel.ManagementTab) -> some View {
        // リストの選択背景はフォーカスで変わるため、文字と線画の前景色はシステムに任せる。
        Label(tab.label, systemImage: tab.iconName)
            .fontWeight(viewModel.selectedTab == tab ? .semibold : .regular)
    }

    private func sidebarButton(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .fontWeight(selected ? .semibold : .regular)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .background(selected ? Color.accentColor.opacity(0.18) : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.activeTab {
        case .images:
            WindowManagementView(viewModel: viewModel)
        case .layouts:
            LayoutPresetsView(viewModel: viewModel)
        case .registeredImages:
            if viewModel.isPanelVisible {
                RegisteredImagesView(viewModel: viewModel)
            }
        case .logs:
            PositionLogView(viewModel: viewModel)
        }
    }
}
