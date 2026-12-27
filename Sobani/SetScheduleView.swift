import SwiftUI

struct SetScheduleView: View {
    @Binding var schedule: ImageSchedule
    let items: [SetPicture]
    let images: ImageManager

    var body: some View {
        Form {
            Section("普段の切り替え") {
                Picker("切り替え方", selection: $schedule.mode) {
                    ForEach(ImageSchedule.Mode.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                if schedule.usesAnchorDate {
                    DatePicker(schedule.mode == .interval ? "間隔の基準日" : "順番の基準日", selection: $schedule.anchor.date, displayedComponents: .date)
                }
                if schedule.mode == .times {
                    timeRows
                } else {
                    if schedule.mode == .interval {
                        Stepper(value: $schedule.interval, in: 1...10080) {
                            HStack {
                                Text("間隔")
                                TextField("分", value: $schedule.interval, format: .number)
                                    .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 62).multilineTextAlignment(.trailing)
                                Text("分")
                                if schedule.interval.isMultiple(of: 60) { Text("（\(schedule.interval / 60)時間）") }
                            }
                        }
                    }
                    MinutePicker(label: schedule.mode == .daily ? "毎日" : "基準時刻", minute: $schedule.minute)
                    SelectionPicker(value: $schedule.selection, items: items, images: images)
                }
            }
            Section {
                ForEach($schedule.exceptions) { $rule in
                    ExceptionRow(rule: $rule, items: items, images: images, schedule: $schedule)
                }
                .onMove(perform: move)
                HStack {
                    Text("予定を追加")
                    ForEach(ScheduleException.Kind.allCases, id: \.self) { kind in
                        Button(kind.rawValue, systemImage: "plus", action: setAction(kind, add))
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("曜日・特別日")
                    Text("日付・期間 → 毎年 → 曜日 → 普段の順で優先します。同じ種類では上の予定が優先です。")
                        .font(.callout).fontWeight(.regular).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    func add(_ kind: ScheduleException.Kind) { schedule.exceptions.append(ScheduleException(kind: kind)) }
    func move(_ indices: IndexSet, to offset: Int) { schedule.exceptions.move(fromOffsets: indices, toOffset: offset) }
    func removeTime(_ id: UUID) { schedule.removeTime(id) }
    func addTime() { schedule.addTime() }

    @ViewBuilder
    private var timeRows: some View {
        ForEach($schedule.times) { $slot in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    MinutePicker(label: "開始", minute: $slot.minute)
                    TextField("時間帯の名前", text: $slot.title, prompt: Text("朝、昼、夜など"))
                        .labelsHidden().textFieldStyle(.roundedBorder).lineLimit(1)
                    Button("削除", systemImage: "minus.circle", action: setAction(slot.id, removeTime))
                        .labelStyle(.iconOnly).disabled(schedule.times.count <= 1)
                }
                SelectionPicker(value: $slot.selection, items: items, images: images)
            }
        }
        if Set(schedule.times.map(\.minute)).count < schedule.times.count {
            Label("重複した時刻は最後の設定を使います。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        Button("時刻を追加", systemImage: "plus", action: addTime)
    }
}

struct MinutePicker: View {
    let label: String
    @Binding var minute: Int

    var body: some View {
        HStack {
            Text(label)
            DatePicker(label, selection: time, displayedComponents: .hourAndMinute)
            .labelsHidden()
        }
        .fixedSize()
    }

    var time: Binding<Date> {
        Binding(get: { ScheduleDay.clockTime(minute, on: Date(timeIntervalSinceReferenceDate: 0)) },
                set: { minute = ImageSchedule.minute(of: $0) })
    }
}

struct ExceptionRow: View {
    @Binding var rule: ScheduleException
    let items: [SetPicture]
    let images: ImageManager
    @Binding var schedule: ImageSchedule
    @State private var expanded: Bool

    init(
        rule: Binding<ScheduleException>, items: [SetPicture],
        images: ImageManager, schedule: Binding<ImageSchedule>
    ) {
        _rule = rule
        self.items = items
        self.images = images
        _schedule = schedule
        _expanded = State(initialValue: true)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                if rule.kind == .weekly {
                    HStack {
                        ForEach(1...7, id: \.self) { day in
                            Toggle(["日", "月", "火", "水", "木", "金", "土"][day - 1], isOn: weekday(day)).toggleStyle(.button)
                        }
                    }
                    if rule.weekdays.isEmpty { Text("曜日を選択してください").foregroundStyle(.orange) }
                } else {
                    HStack {
                        DatePicker("開始日", selection: $rule.startDay.date, displayedComponents: .date)
                        DatePicker("終了日", selection: $rule.endDay.date, displayedComponents: .date)
                    }
                    if rule.kind == .annual { Text("毎年、月日だけを使います。年をまたぐ期間も指定できます。").font(.caption) }
                }
                timeRange
                SelectionPicker(value: $rule.selection, items: items, images: images)
            }.padding(.vertical, 8)
        } label: {
            HStack {
                Toggle("有効", isOn: $rule.enabled).labelsHidden()
                Text(rule.kind.rawValue).fontWeight(.medium)
                TextField("予定名", text: $rule.title).labelsHidden().textFieldStyle(.roundedBorder)
                Menu {
                    Button("上へ移動", action: setAction(-1, move))
                    Button("下へ移動", action: setAction(1, move))
                } label: {
                    Label("優先順を変更", systemImage: "arrow.up.arrow.down").labelStyle(.iconOnly)
                }.fixedSize()
                Button("予定を削除", systemImage: "trash", role: .destructive, action: remove).labelStyle(.iconOnly)
            }
        }
    }

    func move(_ delta: Int) { schedule.moveException(rule.id, by: delta) }
    func remove() { schedule.removeException(rule.id) }

    func weekday(_ day: Int) -> Binding<Bool> {
        Binding(get: { rule.weekdays.contains(day) }, set: {
            if $0 { rule.weekdays.insert(day) } else { rule.weekdays.remove(day) }
        })
    }

    private var timeRange: some View {
        HStack {
            Toggle("終日", isOn: $rule.allDay)
            if rule.end != 1440 {
                MinutePicker(label: "開始", minute: $rule.start)
                MinutePicker(label: "終了", minute: $rule.end)
                if rule.end <= rule.start {
                    if rule.kind == .weekly || rule.startDay == rule.endDay {
                        Text("翌日に終了").font(.caption)
                    }
                }
            }
        }
    }
}

struct SelectionPicker: View {
    @Binding var value: PictureSelection
    let items: [SetPicture]
    let images: ImageManager
    let showsOrder: Bool
    @State private var choosing: Bool

    init(
        value: Binding<PictureSelection>, items: [SetPicture],
        images: ImageManager, showsOrder: Bool = true
    ) {
        _value = value
        self.items = items
        self.images = images
        self.showsOrder = showsOrder
        _choosing = State(initialValue: false)
    }

    var summary: (picture: SetPicture?, title: String) {
        let candidates = value.candidates(from: items.filter(\.enabled))
        guard let first = candidates.first else { return (nil, "有効な画像なし") }
        if !value.includes(first.id) {
            return (first, value.order == .fixed ? "代わりに \(first.title)" : "代わりに有効な\(candidates.count)枚")
        }
        if value.order == .fixed { return (first, first.title) }
        return (first, value.ids.isEmpty ? "画像を選ぶ（全\(candidates.count)枚）" : "選択した\(candidates.count)枚")
    }

    var body: some View {
        let selection = summary
        HStack {
            if showsOrder {
                Picker("選び方", selection: $value.order) {
                    ForEach(PictureSelection.Order.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 260)
            }
            Spacer()
            if let first = selection.picture {
                SetThumbnail(item: first, images: images).frame(width: 34, height: 34)
                Button(action: $choosing.present) {
                    HStack {
                        Text(selection.title).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true)
                    }.frame(maxWidth: 170)
                }
                .accessibilityLabel("画像を選ぶ、\(selection.title)")
                .help("表示する画像を選ぶ\n\(selection.title)")
                .popover(isPresented: $choosing, content: choices)
            } else {
                Text(selection.title).foregroundStyle(.secondary)
            }
        }
    }

    func choices() -> some View {
        let first = summary.picture
        return VStack(alignment: .leading) {
            Text(value.order == .fixed ? "表示する1枚" : "候補を選択").font(.headline)
            if value.order != .fixed {
                Button("有効な画像をすべて使う", action: setAction([], $value.ids.update))
                Text("未選択のときは有効な全画像を使います。").font(.caption).foregroundStyle(.secondary)
            }
            if let first, !value.includes(first.id) {
                Text("指定した画像は除外中のため、代わりに有効な画像を使っています。")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            List(items) { item in
                Button(action: setAction(item.id, choose)) {
                    HStack {
                        SetThumbnail(item: item, images: images).frame(width: 38, height: 38)
                        Text(item.title).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        let selected = value.order == .fixed ? first?.id == item.id : value.ids.contains(item.id)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            .accessibilityLabel(selected ? "選択中" : "未選択")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help(item.thumbnailHelp).disabled(!item.enabled)
            }
            Button("完了", action: finish).keyboardShortcut(.defaultAction)
        }.padding(14).frame(width: 318, height: 360)
    }

    func choose(_ id: UUID) {
        value.toggle(id)
        if value.order == .fixed { finish() }
    }

    private func finish() { choosing = false }
}

struct SetTransitionEditor: View {
    @Binding var transition: SetTransition

    var body: some View {
        Picker("演出", selection: $transition.style) {
            ForEach(SetTransition.Style.allCases, id: \.self) { Text($0.rawValue) }
        }
        if transition.style != .instant {
            HStack {
                Slider(value: $transition.duration, in: 0.1...5, step: 0.1) {
                    Text("時間").padding(.trailing, 8)
                }
                Text("\(transition.duration, specifier: "%.1f") 秒").monospacedDigit().fixedSize()
            }
        }
    }
}

struct SetWindowPicker: View {
    let model: ManagementPanelViewModel
    let set: ImageSet
    let request: ManagementPanelViewModel.SetWindowRequest
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let windows = model.windows(using: set.id)
        if let target = windows.first(where: { $0.id == request.windowID }),
           let window = model.findImageWindow(by: target.id), let options = window.playback, options.setID == set.id {
            WindowScheduleSheet(window: window, set: set, options: options, panel: model.presentingWindow)
                .id(target.id)
                .onAppear(perform: setAction(window, model.highlightSetWindow))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                Text("個別設定するウィンドウを選択").font(.title2.bold())
                if windows.isEmpty {
                    Text("このセットを使用中のウィンドウはありません。")
                } else {
                    Text("ポインターを合わせると、対象のウィンドウを青い枠で示します。")
                        .foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(windows) { info in
                                if let window = model.findImageWindow(by: info.id) {
                                    row(window: window, info: info)
                                }
                            }
                        }
                    }
                    .frame(height: min(360, CGFloat(windows.count) * 70))
                }
                HStack {
                    Spacer()
                    Button("閉じる", action: dismiss.callAsFunction).keyboardShortcut(.cancelAction)
                }
            }
            .padding(22).frame(width: 474)
        }
    }

    func row(window: ImageWindow, info: ManagementPanelViewModel.WindowInfo) -> SetWindowRow {
        SetWindowRow(model: model, window: window, info: info, select: setAction(info.id, request.select))
    }
}

struct SetWindowRow: View {
    let model: ManagementPanelViewModel
    let window: ImageWindow
    let info: ManagementPanelViewModel.WindowInfo
    let select: () -> Void
    private var hovered: Bool { model.highlightedSetWindow === window }

    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                if let image = info.thumbnail {
                    Image(nsImage: image).resizable().scaledToFit()
                        .frame(width: 44, height: 44).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("ID \(info.id) · \(info.displayName)").fontWeight(.medium).lineLimit(1)
                        .truncationMode(.middle).help(info.displayName)
                    Text(info.isHidden ? "非表示" : info.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(info.playback?.customSchedule == nil ? "共通の予定" : "個別の予定").font(.callout)
                Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(10)
            .background(hovered ? Color.accentColor.opacity(0.14) : .secondary.opacity(0.07), in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover(perform: highlight)
    }

    func highlight(_ active: Bool) {
        if active {
            model.highlightSetWindow(window)
        } else if hovered {
            model.highlightSetWindow(nil)
        }
    }
}

struct SetWindowControls: View {
    let window: ImageWindow
    let set: ImageSet
    let options: SetPlayback
    private weak var panel: NSWindow?
    @State private var editing: Bool

    init(window: ImageWindow, set: ImageSet, options: SetPlayback, panel: NSWindow? = nil) {
        self.window = window
        self.set = set
        self.options = options
        self.panel = panel
        _editing = State(initialValue: false)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(set.name, systemImage: "photo.stack.fill").font(.headline).lineLimit(1)
                    .truncationMode(.middle).help(set.name)
                Spacer()
                Text(options.customSchedule == nil ? "共通の予定" : "個別の予定").foregroundStyle(.secondary).fixedSize()
            }
            TimelineView(.everyMinute) { tick in
                if let forecast = forecast(at: tick.date) {
                    SetForecastView(forecast: forecast, images: window.imageManager, currentLabel: "このウィンドウ").adaptive
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack {
                    playbackButtons
                    Spacer()
                    settingsButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    playbackButtons.controlSize(.small)
                    settingsButton
                }
            }
            Button("この画像だけ調整…", action: window.editSet)
            Text("画像の調整は同じセットを使うすべてのウィンドウに反映されます。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .sheet(isPresented: $editing, onDismiss: window.hideHighlightBorder, content: editor)
    }

    private var playbackButtons: some View {
        HStack(spacing: 6) {
            Button("前の画像", systemImage: "backward.end", action: window.previousPicture).labelStyle(.iconOnly).help("前の画像")
            Button(options.paused == nil ? "一時停止" : "再開", action: window.toggleSetPause)
            Button("次の画像", systemImage: "forward.end", action: window.nextPicture).labelStyle(.iconOnly).help("次の画像")
        }
    }

    private var settingsButton: some View { Button("個別設定…", action: $editing.present) }

    func editor() -> some View {
        WindowScheduleSheet(window: window, set: set, options: options, panel: panel)
            .onAppear(perform: window.showHighlightBorder)
            .onDisappear(perform: window.hideHighlightBorder)
    }

    func forecast(at date: Date) -> SetForecast? {
        window.setForecast(in: set, at: date, settings: options)
    }
}

struct WindowScheduleSheet: View {
    let window: ImageWindow
    let set: ImageSet
    private static let preferredHeight: CGFloat = 650
    private let scheduleHeight: CGFloat
    @State private var options: SetPlayback
    @Environment(\.dismiss) private var dismiss

    init(window: ImageWindow, set: ImageSet, options: SetPlayback, panel: NSWindow? = nil) {
        self.window = window
        self.set = set
        // 表示中の画像と管理パネルが別画面にある場合も、シートを開く側の高さに合わせる。
        scheduleHeight = min(Self.preferredHeight, panel?.contentLayoutRect.height ?? .infinity)
        _options = State(initialValue: options)
    }

    var body: some View {
        let compact = options.customSchedule != nil && scheduleHeight < Self.preferredHeight
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack {
                Text("個別設定 · ウィンドウ ID \(window.windowId)").font(.title2.bold()).fixedSize()
                Spacer()
                Label(set.name, systemImage: "photo.stack")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    .truncationMode(.middle).help(set.name)
            }
            Text("変更はこのウィンドウだけに反映されます。セットの共通設定は変わりません。")
                .foregroundStyle(.secondary)
            Divider()
            Toggle("画像を別々に選ぶ", isOn: $options.independentSeed.hasOverride(default: UInt64.random(in: 1...UInt64.max)))
            Text("順番とシャッフルで別々に選びます。同じ画像になることもあります。「固定」の場合は指定した画像を表示します。")
                .font(.callout).foregroundStyle(.secondary)
            Toggle("切り替え演出を変更する", isOn: $options.transition.hasOverride(default: set.transition))
            if let transition = Binding($options.transition) { SetTransitionEditor(transition: transition) }
            HStack {
                Toggle("このウィンドウだけ予定を変更する", isOn: $options.customSchedule.hasOverride(default: set.schedule))
                Spacer()
                if let plan = Binding($options.customSchedule) {
                    ScheduleTemplateButton(
                        schedule: plan.wrappedValue, items: set.items, preferred: window.displayedPicture?.id,
                        images: window.imageManager, playback: options, apply: plan.update
                    )
                }
            }
            Text(options.customSchedule == nil ? "セットの予定に連動します。" : "共通の予定をコピーして編集します。以降、セットの予定の変更は反映されません。")
                .font(.callout).foregroundStyle(.secondary)
            if let plan = Binding($options.customSchedule) {
                SetScheduleView(schedule: plan, items: set.items, images: window.imageManager)
            }
            Divider()
            TimelineView(.everyMinute) { tick in
                if let forecast = window.setForecast(in: set, at: tick.date, settings: options) {
                    SetForecastView(forecast: forecast, images: window.imageManager, currentLabel: "適用後")
                }
            }
            HStack {
                Button("共通設定に戻す", action: setAction(options.sharedSettings, $options.update))
                    .disabled(options == options.sharedSettings)
                Spacer()
                Button("キャンセル", action: dismiss.callAsFunction).keyboardShortcut(.cancelAction)
                Button("このウィンドウに適用", action: confirm).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, compact ? 16 : 22)
        .frame(width: 680, height: options.customSchedule == nil ? nil : scheduleHeight)
    }

    func confirm() {
        defer { dismiss() }
        guard options.setID == set.id, let updated = window.pendingSetSettings(options),
              updated != window.playback else { return }
        window.configureSet(updated)
    }
}
