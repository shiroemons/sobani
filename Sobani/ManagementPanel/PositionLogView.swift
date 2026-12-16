import Observation
import SwiftUI
import UniformTypeIdentifiers

struct PositionLogView: View {
    let viewModel: ManagementPanelViewModel
    @Environment(\.panelGlass) private var glass
    @State private var browser: PositionLogBrowser
    @State private var showClearConfirmation = false
    @State private var showLogInfoFromFooter = false

    init(viewModel: ManagementPanelViewModel, browser: PositionLogBrowser? = nil) {
        self.viewModel = viewModel
        _browser = State(initialValue: browser ?? PositionLogBrowser(logger: viewModel.positionLogger))
    }

    var body: some View {
        let visibleEntries = browser.visibleEntries
        VStack(spacing: 0) {
            if #available(macOS 26, *), glass == .active {
                HStack(spacing: 0) {
                    filterBar
                    toolbar
                }
                .glassEffect()
                .padding(8)
            } else {
                toolbar
                Divider()
                filterBar
                Divider()
            }
            VStack(spacing: 0) {
                logContent(visibleEntries)
                if !visibleEntries.isEmpty {
                    Divider()
                    logFooter
                }
            }
            .modifier(PanelSurface())
            if let entry = browser.selectedEntry {
                if glass != .active {
                    Divider()
                }
                PositionLogDetailView(entry: entry)
                    .modifier(PanelSurface())
            }
        }
        .onChange(of: viewModel.isPanelVisible, initial: true) { _, isVisible in
            browser.setVisible(isVisible)
            if !isVisible {
                showClearConfirmation = false
                showLogInfoFromFooter = false
            }
        }
        .alert(
            browser.failure?.title ?? "",
            isPresented: Binding(
                get: { browser.failure != nil },
                set: { if !$0 { browser.failure = nil } }
            ),
            presenting: browser.failure
        ) { _ in
            Button(L("common.ok")) { browser.failure = nil }
        } message: { failure in
            Text(failure.message)
        }
    }

    // MARK: - Toolbar

    @ViewBuilder
    private var toolbar: some View {
        HStack(spacing: 8) {
            if browser.entryCount > 0 {
                Text(String(format: L("log.entry.count"), browser.entryCount))
                    .font(.caption)
                    .foregroundStyle(PanelPalette.supportingText)
            }

            if glass != .active {
                Spacer()
            }
            logActions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            if glass != .active {
                Rectangle().fill(.bar)
            }
        }
    }

    private var logActions: some View {
        HStack(spacing: 8) {
            Button {
                browser.reload()
            } label: {
                Label(L("log.reload"), systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .help(L("log.reload"))

            Button(role: .destructive) {
                showClearConfirmation = true
            } label: {
                Label(L("log.clear"), systemImage: "trash")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(.borderless)
            .disabled(browser.entryCount == 0)
            .help(L("log.clear"))
            .confirmationDialog(
                L("log.clear.confirm"),
                isPresented: $showClearConfirmation,
                titleVisibility: .visible
            ) {
                Button(L("log.clear"), role: .destructive) {
                    browser.clearAll()
                }
            }

            Menu {
                ForEach(PositionLogger.ExportFormat.allCases, id: \.self) { format in
                    Button(format.rawValue.uppercased()) { export(format) }
                }
            } label: {
                Label(L("log.export"), systemImage: "square.and.arrow.up")
                    .labelStyle(.iconOnly)
            }
            .disabled(browser.entryCount == 0)
            .help(L("log.export"))
        }
    }

    // MARK: - Filter Bar

    @ViewBuilder
    private var filterBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .accessibilityHidden(true)
                .foregroundStyle(.secondary)
                .font(.system(size: 13))
            TextField(
                L("log.filter"),
                text: $browser.filterText,
                prompt: Text(L("log.filter")).foregroundStyle(PanelPalette.supportingText)
            )
            .textFieldStyle(.plain)
            if !browser.filterText.isEmpty {
                Button {
                    browser.filterText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("log.filter.clear"))
            }
            Picker(L("log.column.event"), selection: $browser.selectedEventFilter) {
                Text(L("log.filter.all")).tag(nil as String?)
                ForEach(browser.eventNames, id: \.self) { name in
                    Text(name).tag(name as String?)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 160)
            Toggle(L("log.toggle"), isOn: $browser.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityLabel(L("log.toggle"))
                .help(L("log.toggle"))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    // MARK: - Log Content

    @ViewBuilder
    private func logContent(_ visibleEntries: [PositionLogger.LogEntry]) -> some View {
        if browser.entryCount == 0 {
            PositionLogEmptyStateView(isEnabled: browser.isEnabled) {
                browser.isEnabled = true
            }
        } else if visibleEntries.isEmpty {
            // イベント候補は記録にあるものだけなので、該当なしは検索語で絞り込んだときに起こる。
            ContentUnavailableView.search(text: browser.filterText)
                .frame(maxHeight: .infinity)
        } else {
            logTable(visibleEntries)
        }
    }

    // MARK: - Footer

    @ViewBuilder
    private var logFooter: some View {
        HStack(spacing: 4) {
            Image(systemName: "info.circle")
                .font(.system(size: 11))
                .accessibilityHidden(true)
            Text(L("log.footer.description"))
                .font(.caption)
            Spacer()
            Button {
                showLogInfoFromFooter.toggle()
            } label: {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("log.info.purpose.title"))
            .popover(isPresented: $showLogInfoFromFooter) {
                logInfoPopoverContent
            }
        }
        .foregroundStyle(PanelPalette.supportingText)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: - Log Info Popover

    @ViewBuilder
    private var logInfoPopoverContent: some View {
        PositionLogInfoView()
            .padding(16)
            .frame(width: 400)
            .modifier(PanelPresentation())
    }

    // MARK: - Table

    @ViewBuilder
    private func logTable(_ visibleEntries: [PositionLogger.LogEntry]) -> some View {
        Table(visibleEntries, selection: $browser.selectedEntryId, sortOrder: $browser.sortOrder) {
            TableColumn(L("log.column.time"), value: \.timestamp) { entry in
                Text(entry.listTime)
                    .font(.system(.body, design: .monospaced))
            }
            .width(min: 100, ideal: 140, max: 180)

            TableColumn(L("log.column.event"), value: \.event) { (entry: PositionLogger.LogEntry) in
                ColorBadge(event: entry.event)
            }
            .width(min: 140, ideal: 180, max: 220)

            TableColumn(L("log.column.window")) { entry in
                let ids = entry.windowLabels
                Text(ids ?? "—")
                    .font(.system(.body, design: .monospaced, weight: ids == nil ? .semibold : .regular))
            }
            .width(min: 60, ideal: 80, max: 100)

            TableColumn(L("log.column.details")) { entry in
                Text(entry.summary)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(PanelPalette.supportingText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .alternatingRowBackgrounds(glass == .active ? .disabled : .automatic)
    }

    // MARK: - Helpers

    private func export(_ format: PositionLogger.ExportFormat) {
        Task {
            await browser.export(format) { panel in
                await viewModel.runDialog(panel).first
            }
        }
    }

}

@MainActor
extension PositionLogger.LogEntry {
    private static let timeFormatter = makeFormatter("HH:mm:ss")
    private static let dateTimeFormatter = makeFormatter("MM/dd HH:mm:ss")
    private static let detailFormatter = makeFormatter("yyyy-MM-dd HH:mm:ss.SSS")

    private static func makeFormatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }

    var listTime: String {
        let formatter = Calendar.current.isDateInToday(timestamp) ? Self.timeFormatter : Self.dateTimeFormatter
        return formatter.string(from: timestamp)
    }

    var detailTime: String { Self.detailFormatter.string(from: timestamp) }
}

@MainActor @Observable
final class PositionLogBrowser {
    struct Failure {
        let title: String
        let message: String
    }

    var failure: Failure?
    private let logger: PositionLogger
    var isEnabled: Bool {
        didSet { logger.isEnabled = isEnabled }
    }
    var filterText = "" {
        didSet { if filterText != oldValue { applyFilter() } }
    }
    var selectedEventFilter: String? {
        didSet { if selectedEventFilter != oldValue { applyFilter() } }
    }
    var selectedEntryId: UUID?
    var sortOrder = [KeyPathComparator<PositionLogger.LogEntry>(\.timestamp, order: .forward)] {
        didSet {
            guard sortOrder != oldValue else { return }
            entries.sort(using: sortOrder)
            applyFilter()
        }
    }
    private var entries: [PositionLogger.LogEntry] = []
    private var filteredEntries: [PositionLogger.LogEntry]?
    private(set) var eventNames: [String] = []
    var entryCount: Int { entries.count }

    init(logger: PositionLogger) {
        self.logger = logger
        isEnabled = logger.isEnabled
    }

    var visibleEntries: [PositionLogger.LogEntry] { filteredEntries ?? entries }

    // 行選択やポップオーバーの開閉で全件を検索し直さない。
    private func applyFilter() {
        let event = selectedEventFilter
        let query = filterText.lowercased()
        filteredEntries = event == nil && query.isEmpty
            ? nil : entries.filter { $0.matches(event: event, query: query) }
    }

    var selectedEntry: PositionLogger.LogEntry? {
        guard let id = selectedEntryId else { return nil }
        return visibleEntries.first { $0.id == id }
    }

    func clearAll() {
        do {
            try logger.clearAll()
            replaceEntries(with: [])
        } catch {
            failure = Failure(title: L("log.clear.failed"), message: error.localizedDescription)
        }
    }

    func export(_ format: PositionLogger.ExportFormat, chooseDestination: (NSSavePanel) async -> URL?) async {
        let panel = NSSavePanel()
        if let type = UTType(filenameExtension: format.rawValue, conformingTo: .data) {
            panel.allowedContentTypes = [type]
        }
        panel.nameFieldStringValue = "position_log.\(format.rawValue)"
        panel.canCreateDirectories = true
        guard let destination = await chooseDestination(panel) else { return }
        do {
            try logger.export(format, to: destination)
        } catch {
            failure = Failure(title: L("log.export.failed"), message: error.localizedDescription)
        }
    }

    func reload() {
        replaceEntries(with: logger.loadEntries().sorted(using: sortOrder))
    }

    private func replaceEntries(with updated: [PositionLogger.LogEntry]) {
        entries = updated
        eventNames = Set(entries.lazy.map(\.event)).sorted()
        if let selectedEntryId, !entries.contains(where: { $0.id == selectedEntryId }) {
            self.selectedEntryId = nil
        }
        if let selectedEventFilter, !eventNames.contains(selectedEventFilter) {
            self.selectedEventFilter = nil
        } else {
            applyFilter()
        }
    }

    func setVisible(_ isVisible: Bool) {
        if isVisible {
            reload()
        } else {
            // 管理パネルは閉じても再利用されるため、ログのスナップショットだけ解放する。
            entries = []
            filteredEntries = nil
            failure = nil
            // 非表示中も Picker の選択値には対応する項目が必要。
            eventNames = selectedEventFilter.map { [$0] } ?? []
        }
    }
}
