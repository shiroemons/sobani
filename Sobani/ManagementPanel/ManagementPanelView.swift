import SwiftUI

struct ManagementPanelView: View {
    @Bindable var viewModel: ManagementPanelViewModel
    @State private var columnVisibility: NavigationSplitViewVisibility

    init(viewModel: ManagementPanelViewModel) {
        self.viewModel = viewModel
        _columnVisibility = State(initialValue: .all)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebarContent
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(200)
        } detail: {
            detailContent
        }
        .id(viewModel.languageRefreshId)
        .environment(\.locale, viewModel.currentLocale)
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
                Label {
                    Text(tab.label)
                } icon: {
                    Image(systemName: tab.iconName)
                }
                .tag(tab)
            }

            Divider()

            sidebarButton(for: .logs)
                .padding(.top, 8)
            sidebarButton(for: .settings)
                .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private func sidebarButton(for tab: ManagementPanelViewModel.ManagementTab) -> some View {
        Button {
            viewModel.selectedTab = tab
        } label: {
            Label {
                Text(tab.label)
            } icon: {
                Image(systemName: tab.iconName)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .background(
                viewModel.selectedTab == tab
                    ? Color.accentColor.opacity(0.2)
                    : Color.clear
            )
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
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
        case .settings:
            if viewModel.isPanelVisible {
                SettingsView(viewModel: viewModel)
            }
        }
    }
}
