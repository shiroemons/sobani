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
                DatePicker("順番の基準日", selection: $schedule.anchor.date, displayedComponents: .date)
                if schedule.mode == .times {
                    timeRows
                } else {
                    if schedule.mode == .interval {
                        Stepper(value: $schedule.interval, in: 1...10080) {
                            HStack {
                                Text("間隔")
                                TextField("分", value: $schedule.interval, format: .number)
                                    .frame(width: 62).multilineTextAlignment(.trailing)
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
    @State private var expanded = true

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
    var showsOrder = true
    @State private var choosing = false

    private var candidates: [SetPicture] { items.filter { $0.enabled && value.includes($0.id) } }

    var body: some View {
        HStack {
            if showsOrder {
                Picker("選び方", selection: $value.order) {
                    ForEach(PictureSelection.Order.allCases, id: \.self) { Text($0.rawValue) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 260)
            }
            Spacer()
            if let first = candidates.first {
                SetThumbnail(item: first, images: images).frame(width: 34, height: 34)
            }
            Button(action: $choosing.present) {
                HStack {
                    Text(selectionTitle).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.caption).accessibilityHidden(true)
                }.frame(maxWidth: 170)
            }
            .accessibilityLabel("画像を選ぶ、\(selectionTitle)")
            .help("表示する画像を選ぶ")
            .popover(isPresented: $choosing, content: choices)
        }
    }

    private var selectionTitle: String {
        guard let first = candidates.first else { return "候補なし・全画像を使用" }
        if value.order == .fixed { return first.title }
        return value.ids.isEmpty ? "画像を選ぶ（全\(candidates.count)枚）" : "選択した\(candidates.count)枚"
    }

    func choices() -> some View {
        VStack(alignment: .leading) {
            Text(value.order == .fixed ? "表示する1枚" : "候補を選択").font(.headline)
            if value.order != .fixed {
                Button("すべての画像を使う", action: setAction([], $value.ids.update))
                Text("未選択のときは全画像を使います。").font(.caption).foregroundStyle(.secondary)
            }
            List(items) { item in
                Button(action: setAction(item.id, choose)) {
                    HStack {
                        SetThumbnail(item: item, images: images).frame(width: 38, height: 38)
                        Text(item.title).lineLimit(1)
                        Spacer()
                        let selected = value.order == .fixed ? candidates.first?.id == item.id : value.ids.contains(item.id)
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                            .accessibilityLabel(selected ? "選択中" : "未選択")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).disabled(!item.enabled)
            }
            Button("完了", action: setAction(false, $choosing.update)).keyboardShortcut(.defaultAction)
        }.padding(14).frame(width: 318, height: 360)
    }

    func choose(_ id: UUID) {
        value.toggle(id)
        if value.order == .fixed { choosing = false }
    }
}

struct SetTransitionEditor: View {
    @Binding var transition: SetTransition

    var body: some View {
        Picker("演出", selection: $transition.style) {
            ForEach(SetTransition.Style.allCases, id: \.self) { Text($0.rawValue) }
        }
        if transition.style != .instant {
            Slider(value: $transition.duration, in: 0.1...5, step: 0.1) {
                Text("時間")
            }
            Text("\(transition.duration, specifier: "%.1f") 秒").monospacedDigit()
        }
    }
}

struct SetWindowControls: View {
    let window: ImageWindow
    let set: ImageSet
    let options: SetPlayback
    @State private var editing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(set.name, systemImage: "photo.stack.fill").font(.headline)
            HStack {
                Button("前", systemImage: "backward.end", action: window.previousPicture).labelStyle(.iconOnly)
                Button(options.paused == nil ? "一時停止" : "再開", action: window.toggleSetPause)
                Button("次", systemImage: "forward.end", action: window.nextPicture).labelStyle(.iconOnly)
                Spacer()
                Button("個別設定…", action: $editing.present)
            }
            Button("この画像だけ調整…", action: window.editSet)
        }
        .sheet(isPresented: $editing, content: editor)
    }

    func editor() -> WindowScheduleSheet { WindowScheduleSheet(window: window, set: set, options: options) }
}

struct WindowScheduleSheet: View {
    let window: ImageWindow
    let set: ImageSet
    @State private var options: SetPlayback
    @Environment(\.dismiss) private var dismiss

    init(window: ImageWindow, set: ImageSet, options: SetPlayback) {
        self.window = window
        self.set = set
        _options = State(initialValue: options)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("このウィンドウの設定").font(.title2.bold())
            Toggle("画像を別々に選ぶ（同じ画像になる場合があります）", isOn: $options.independentSeed.hasOverride(default: UInt64.random(in: 1...UInt64.max)))
            Toggle("切り替え演出を変更する", isOn: $options.transition.hasOverride(default: set.transition))
            if let transition = Binding($options.transition) { SetTransitionEditor(transition: transition) }
            Toggle("このウィンドウだけ予定を変更する", isOn: $options.customSchedule.hasOverride(default: set.schedule))
            if let plan = Binding($options.customSchedule) {
                SetScheduleView(schedule: plan, items: set.items, images: window.imageManager)
            } else {
                Text("「\(set.name)」のスケジュールと連動しています。").foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("キャンセル", action: dismiss.callAsFunction)
                Button("適用") {
                    window.configureSet(options)
                    dismiss()
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 680, height: options.customSchedule == nil ? nil : 650)
    }
}
