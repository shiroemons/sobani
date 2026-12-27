import SwiftUI

struct SetCalendarView: View {
    let set: ImageSet
    let images: ImageManager
    @State private var cursor: SetCalendarCursor
    private var date: Date { cursor.date }
    private var playing: Bool { cursor.playing }
    private var weekly: Bool { cursor.weekly }
    private var calendar: Calendar { ScheduleDay.calendar }
    private var day: Date { calendar.startOfDay(for: date) }

    init(set: ImageSet, images: ImageManager, cursor: SetCalendarCursor = SetCalendarCursor()) {
        self.set = set
        self.images = images
        _cursor = State(initialValue: cursor)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                HStack(spacing: 5) {
                    ToolbarIconButton(systemImage: "chevron.left", help: weekly ? "前週" : "前月", action: setAction(-1, cursor.move))
                        .controlSize(.small)
                    Text(date.formatted(.dateTime.year().month(.wide)))
                        .font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8)
                    ToolbarIconButton(systemImage: "chevron.right", help: weekly ? "翌週" : "翌月", action: setAction(1, cursor.move))
                        .controlSize(.small)
                    Spacer(minLength: 0)
                    Picker("表示", selection: $cursor.weekly) {
                        Text("月").tag(false)
                        Text("週").tag(true)
                    }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 78)
                    Button("現在日時", action: cursor.now)
                }
                .modifier(PanelGlassGroup())
                .foregroundStyle(Color(nsColor: .labelColor))
                if weekly { week } else { month }
                Text("各日の画像は、右側で選んだ時刻の予定です。").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                DatePicker("プレビュー日時", selection: cursor.previewDate).labelsHidden()
                if let item = set.selection(at: date) {
                    preview(item)
                    let reason = set.schedule.explanation(at: date)
                    HStack {
                        Text(item.title).font(.headline).lineLimit(1).truncationMode(.middle).help(item.title)
                        Spacer()
                        Text(reason.title).font(.callout).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(reason.title)
                    }
                    if let priority = reason.priority {
                        Label(priority, systemImage: "arrow.up.circle")
                            .font(.callout).lineLimit(2).truncationMode(.middle).help(priority)
                    }
                }
                HStack {
                    ToolbarIconButton(systemImage: "backward.end", help: "前の予定", action: cursor.previous)
                    Button(playing ? "停止" : "1日を早送り", systemImage: playing ? "stop.fill" : "play.fill", action: cursor.toggle)
                        .disabled(cursor.events.isEmpty)
                    ToolbarIconButton(systemImage: "forward.end", help: "次の予定", action: cursor.next)
                }
                .modifier(PanelGlassGroup())
                .foregroundStyle(Color(nsColor: .labelColor))
                Divider()
                Text("この日の予定").font(.headline)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(cursor.events, id: \.self) { time in row(time) }
                    }
                }
            }
            .frame(width: 226)
        }
        .padding(.top, 10)
        .task(id: day) { await cursor.load(set.schedule) }
        .task(id: playing) { if playing { await cursor.play() } }
    }

    @ViewBuilder
    private func preview(_ item: SetPicture) -> some View {
        if let image = SetImageRenderer.render(item, canvas: set.canvas, images: images, limit: 480) {
            Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(item.title)
                .frame(maxWidth: .infinity, maxHeight: 185)
                .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 12))
        } else {
            Label("予定の画像を読み込めません", systemImage: "exclamationmark.triangle")
                .font(.callout).help(item.thumbnailHelp)
        }
    }

    private var week: some View {
        let first = 1 - calendar.component(.weekday, from: date)
        return GeometryReader { proxy in
            // 土曜日を選んで週表示に切り替えたときも、選択行まで一度に見渡せる高さにする。
            let spacing: CGFloat = 4
            let height = min(62, max(32, floor((proxy.size.height - spacing * 6) / 7)))
            ScrollView {
                VStack(spacing: spacing) {
                    ForEach(first..<(first + 7), id: \.self) { offset in
                        if let value = calendar.date(byAdding: .day, value: offset, to: date) {
                            weekRow(value, selected: offset == 0, height: height)
                        }
                    }
                }
            }
        }
    }

    private func weekRow(_ value: Date, selected: Bool, height: CGFloat) -> some View {
        let item = set.selection(at: value)
        return Button(action: setAction(value, cursor.select)) {
            HStack(spacing: 14) {
                Text(value.formatted(.dateTime.month().day().weekday())).frame(width: 106)
                SetThumbnail(item: item, images: images).frame(width: 50, height: min(50, height - 8))
                Text(item?.title ?? "画像なし").lineLimit(1).truncationMode(.middle)
                Spacer()
            }
            .padding(.horizontal, 6)
            .frame(height: height)
            .background(selected ? Color.accentColor.opacity(0.16) : .secondary.opacity(0.07), in: .rect(cornerRadius: 8))
        }.buttonStyle(.plain).help(item?.title ?? "画像なし")
    }

    private var month: some View {
        var first = ScheduleDay(date: date)
        first.day = 1
        let start = first.date
        let blanks = calendar.component(.weekday, from: start) - 1
        let count = first.daysInMonth
        return GeometryReader { proxy in
            let rows = (count + blanks + 6) / 7
            let height = Self.dayCellHeight(in: proxy.size.height, rows: rows)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(["日", "月", "火", "水", "木", "金", "土"], id: \.self) { Text($0).font(.caption) }
                ForEach(0..<(count + blanks), id: \.self) { index in
                    if index < blanks {
                        Color.clear.frame(height: height)
                    } else if let value = calendar.date(byAdding: .day, value: index - blanks, to: start) {
                        dayCell(value, height: height)
                    }
                }
            }
        }
    }

    static func dayCellHeight(in height: CGFloat, rows: Int) -> CGFloat {
        // 6 週の月でも、曜日の見出しと行間を含めて最終週を説明文の上に収める。
        max(32, floor((height - 24) / CGFloat(rows)) - 4)
    }

    private func dayCell(_ value: Date, height: CGFloat) -> some View {
        let time = ScheduleDay.clockTime(ImageSchedule.minute(of: date), on: value)
        let selected = calendar.isDate(date, inSameDayAs: time)
        let item = set.selection(at: time)
        return Button(action: setAction(time, cursor.select)) {
            VStack(spacing: 2) {
                Text("\(calendar.component(.day, from: value))").font(.caption.bold())
                SetThumbnail(item: item, images: images).frame(height: max(16, height - 26)).padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity).frame(height: height)
            .background(selected ? Color.accentColor.opacity(0.18) : .secondary.opacity(0.06), in: .rect(cornerRadius: 8))
            .overlay { if selected { RoundedRectangle(cornerRadius: 8).stroke(Color.accentColor) } }
        }.buttonStyle(.plain).help(item?.title ?? "画像なし")
    }

    static func eventTime(_ time: Date) -> some View {
        Text(time, format: .dateTime.hour(.twoDigits(amPM: .abbreviated)).minute())
            .monospacedDigit().fixedSize()
    }

    private func row(_ time: Date) -> some View {
        let reason = set.schedule.explanation(at: time)
        let item = set.selection(at: time)
        let title = item?.title ?? "画像なし"
        return Button(action: setAction(time, cursor.select)) {
            HStack {
                Self.eventTime(time)
                SetThumbnail(item: item, images: images).frame(width: 30, height: 30)
                VStack(alignment: .leading) {
                    Text(title).lineLimit(1).truncationMode(.middle).help(title)
                    Text(reason.title).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary).help(reason.title)
                }
                if let priority = reason.priority {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .accessibilityLabel(priority).help(priority)
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

}

@MainActor @Observable
final class SetCalendarCursor {
    private(set) var date = Date()
    private(set) var playing = false
    var weekly = false
    private(set) var events: [Date] = []
    private var calendar: Calendar { ScheduleDay.calendar }
    private var day: Date { calendar.startOfDay(for: date) }
    private var schedule = ImageSchedule()

    var previewDate: Binding<Date> {
        Binding(get: { self.date }, set: { self.select($0) })
    }

    func load(_ plan: ImageSchedule) async {
        schedule = plan
        events = []
        let start = day
        let result = await Task.detached(priority: .userInitiated) {
            plan.previewEvents(on: start)
        }.value
        if !Task.isCancelled { events = result }
    }

    func select(_ value: Date) {
        playing = false
        date = value
    }

    func now() { select(Date()) }

    func move(_ delta: Int) {
        playing = false
        if let target = calendar.date(byAdding: weekly ? .weekOfYear : .month, value: delta, to: date) { date = target }
    }

    func next() {
        if let target = schedule.nextChange(after: date) { select(target) }
    }

    func previous() {
        playing = false
        if let last = events.last(where: { $0 < date }) {
            date = last
        } else {
            let previous = day.addingTimeInterval(-1)
            if let time = schedule.previewEvents(on: previous).last { date = time }
        }
    }

    func toggle() {
        if !playing { date = day }
        playing.toggle()
    }

    func play() async {
        for time in events {
            guard playing, !Task.isCancelled else { return }
            date = time
            do {
                try await Task.sleep(for: .milliseconds(650))
            } catch { return }
        }
        playing = false
    }
}
