import SwiftUI

// MARK: - PositionLogDetailView

struct PositionLogDetailView: View {
    let entry: PositionLogger.LogEntry
    @Environment(\.panelGlass) private var glass

    private static let minimapHeight: CGFloat = 100
    /// ミニマップ上でウィンドウを描く最小サイズ（極小のウィンドウも見えるように）
    private static let minWindowMarkerSize: CGFloat = 2

    var body: some View {
        let context = entry.orderedContext
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                detailHeader(summary: entry.summary(orderedContext: context))
                minimapView

                if let screens = entry.screens, !screens.isEmpty {
                    GroupBox {
                        ScreensTable(screens: screens)
                    } label: {
                        Label(L("log.detail.screens"), systemImage: "display")
                            .font(.subheadline.bold())
                    }
                }

                if let windows = entry.windows, !windows.isEmpty {
                    GroupBox {
                        WindowsTable(windows: windows, windowDescription: windowDescription)
                    } label: {
                        Label(L("log.detail.windows"), systemImage: "macwindow")
                            .font(.subheadline.bold())
                    }
                }

                if !context.isEmpty {
                    GroupBox {
                        ContextGrid(context: context)
                    } label: {
                        Label(L("log.detail.context"), systemImage: "list.bullet.rectangle")
                            .font(.subheadline.bold())
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 200, idealHeight: 300)
    }

    // MARK: - Private

    @ViewBuilder
    private func detailHeader(summary: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.event)
                    .font(.system(.headline, design: .monospaced))
                Spacer()
                Text(entry.detailTime)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(PanelPalette.supportingText)
            }
            Text(summary)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(PanelPalette.supportingText)
                .textSelection(.enabled)
        }
    }

    @MainActor @ViewBuilder
    private var minimapView: some View {
        let screenFrames = (entry.screens ?? []).map { screen in
            CGRect(x: screen.originX, y: screen.originY, width: screen.width, height: screen.height)
        }
        if !screenFrames.isEmpty {
            let windows = entry.windows ?? []
            // 画面外の窓も診断できるよう、表示範囲には窓の外接矩形も含める。
            let bounds = MinimapLayout.totalBounds(screenFrames: screenFrames, windowFrames: windows.lazy.map(\.frame))
            GeometryReader { geo in
                let layout = MinimapLayout.calculate(
                    in: geo.size, precomputedBounds: bounds, screenFrames: screenFrames
                )
                if !layout.isEmpty {
                    minimapContent(layout: layout, windows: windows)
                }
            }
            .frame(height: Self.minimapHeight)
            .background(.background.opacity(glass == .active ? 0.25 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(.separator, lineWidth: 0.5)
            )
        }
    }

    private func minimapContent(layout: MinimapLayout, windows: [PositionLogger.WindowSnapshot]) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(layout.screens.indices, id: \.self) { index in
                let rect = layout.screens[index]
                RoundedRectangle(cornerRadius: 2)
                    .fill(.quaternary)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.origin.x, y: rect.origin.y)
            }
            // windowId は古いログで重複しうるため位置を ID にする
            ForEach(windows.indices, id: \.self) { index in
                let rect = layout.windowRect(for: windows[index].frame, minimumSize: Self.minWindowMarkerSize)
                RoundedRectangle(cornerRadius: 1)
                    .fill(.blue.opacity(0.3))
                    .overlay(
                        RoundedRectangle(cornerRadius: 1)
                            .stroke(.blue.opacity(0.6), lineWidth: 1)
                    )
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.origin.x, y: rect.origin.y)
            }
        }
    }

    private func windowDescription(for win: PositionLogger.WindowSnapshot) -> String {
        let fmt = { FormatUtils.integerString($0, rule: .towardZero) }
        var desc = win.windowLabel
            + " frame={\(fmt(win.originX)),\(fmt(win.originY))"
            + " \(fmt(win.width))×\(fmt(win.height))}"
            + " image=\(fmt(win.imageWidth))×\(fmt(win.imageHeight))"
        if let displayID = win.displayID {
            desc += " display=\(displayID)"
        }
        return desc
    }

}

// MARK: - ScreensTable

struct ScreensTable: View {
    let screens: [PositionLogger.ScreenSnapshot]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 4) {
            GridRow {
                Text(L("log.detail.column.display_id"))
                    .frame(width: 90, alignment: .leading)
                Text(L("log.detail.column.origin"))
                    .frame(width: 110, alignment: .leading)
                Text(L("log.detail.column.size"))
                    .frame(width: 110, alignment: .leading)
                Text(L("log.detail.column.main"))
                    .frame(width: 40, alignment: .leading)
            }
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(PanelPalette.supportingText)

            Divider()
                .gridCellUnsizedAxes(.horizontal)

            // displayID は取得できないと 0 になり重複しうるため位置を ID にする
            ForEach(screens.indices, id: \.self) { index in
                let screen = screens[index]
                GridRow {
                    Text("\(screen.displayID)")
                        .frame(width: 90, alignment: .leading)
                    let originX = FormatUtils.integerString(screen.originX, rule: .towardZero)
                    let originY = FormatUtils.integerString(screen.originY, rule: .towardZero)
                    let width = FormatUtils.integerString(screen.width, rule: .towardZero)
                    let height = FormatUtils.integerString(screen.height, rule: .towardZero)
                    Text("\(originX), \(originY)")
                        .frame(width: 110, alignment: .leading)
                    Text("\(width) × \(height)")
                        .frame(width: 110, alignment: .leading)
                    Text(screen.isMain ? "●" : "")
                        .frame(width: 40, alignment: .leading)
                }
                .font(.system(.caption, design: .monospaced))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - WindowsTable

struct WindowsTable: View {
    let windows: [PositionLogger.WindowSnapshot]
    let windowDescription: (PositionLogger.WindowSnapshot) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(windows.indices, id: \.self) { index in
                Text(windowDescription(windows[index]))
                    .font(.system(.caption, design: .monospaced))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - ContextGrid

struct ContextGrid: View {
    let context: [(key: String, value: String)]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 3) {
            ForEach(context, id: \.key) { key, value in
                GridRow {
                    Text(key)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(PanelPalette.supportingText)
                    Text(value)
                        .font(.system(.caption, design: .monospaced))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - ColorBadge

struct ColorBadge: View {
    let event: String

    var body: some View {
        let color = badgeColor
        Text(event)
            .font(.system(.caption, design: .monospaced))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.15))
            .foregroundStyle(.primary)
            .clipShape(Capsule())
    }

    var badgeColor: Color {
        if event.hasPrefix("states") { return .blue }
        if event.hasPrefix("restore") || event.hasPrefix("wake") { return .orange }
        if event.hasPrefix("sleep") { return .purple }
        if event.hasPrefix("screen") { return .green }
        if event.hasPrefix("pending") { return .yellow }
        if event.hasPrefix("snapshot") { return .gray }
        return .secondary
    }
}
