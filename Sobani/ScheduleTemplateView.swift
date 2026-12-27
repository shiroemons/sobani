import SwiftUI

struct ScheduleTemplateButton: View {
    let schedule: ImageSchedule
    let items: [SetPicture]
    let preferred: UUID?
    let images: ImageManager
    let playback: SetPlayback?
    let apply: (ImageSchedule) -> Void
    @State private var presenting: Bool

    init(
        schedule: ImageSchedule, items: [SetPicture], preferred: UUID?,
        images: ImageManager, playback: SetPlayback? = nil, apply: @escaping (ImageSchedule) -> Void
    ) {
        self.schedule = schedule
        self.items = items
        self.preferred = preferred
        self.images = images
        self.playback = playback
        self.apply = apply
        _presenting = State(initialValue: false)
    }

    var body: some View {
        Button("テンプレートから設定…", systemImage: "wand.and.stars", action: $presenting.present)
            .disabled(!items.contains(where: \.enabled))
            .sheet(isPresented: $presenting, content: editor)
    }

    func editor() -> ScheduleTemplateView {
        ScheduleTemplateView(
            schedule: schedule, draft: ScheduleTemplateDraft(items: items, preferred: preferred, playback: playback),
            images: images, apply: apply
        )
    }
}

struct ScheduleTemplateView: View {
    let schedule: ImageSchedule
    let images: ImageManager
    let apply: (ImageSchedule) -> Void
    @State private var draft: ScheduleTemplateDraft
    @Environment(\.dismiss) private var dismiss

    init(schedule: ImageSchedule, draft: ScheduleTemplateDraft, images: ImageManager, apply: @escaping (ImageSchedule) -> Void) {
        self.schedule = schedule
        self.images = images
        self.apply = apply
        _draft = State(initialValue: draft)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("切り替えのテンプレート").font(.title2.bold())
                Spacer()
                Label(draft.playback == nil ? "セット共通" : "このウィンドウだけ", systemImage: draft.playback == nil ? "photo.stack" : "macwindow")
                    .font(.callout).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                ForEach(ScheduleTemplateDraft.Kind.allCases, id: \.self) { kind in
                    choice(kind)
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                switch draft.kind {
                case .dayParts: dayParts
                case .daily, .shuffle: everyday
                case .anniversary: anniversary
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 206, alignment: .topLeading)
            .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 12))
            HStack(spacing: 12) {
                Text(draft.kind == .anniversary
                     ? "普段の切り替えはそのままです。"
                     : "普段の切り替えを変更します。曜日・特別日は残ります。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("キャンセル", action: dismiss.callAsFunction).keyboardShortcut(.cancelAction)
                Button(draft.kind == .anniversary ? "記念日を追加" : "適用", action: confirm)
                    .keyboardShortcut(.defaultAction).disabled(!draft.canApply)
            }
        }
        .padding(22).frame(width: 604)
    }

    func confirm() {
        apply(draft.applying(to: schedule))
        dismiss()
    }

    private func choice(_ kind: ScheduleTemplateDraft.Kind) -> some View {
        let selected = draft.kind == kind
        return Button(action: setAction(kind, $draft.kind.update)) {
            VStack(spacing: 7) {
                Image(systemName: kind.icon).font(.title2).accessibilityHidden(true)
                Text(kind.rawValue).fontWeight(.medium)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .foregroundStyle(selected ? Color.accentColor : .primary)
            .background(selected ? Color.accentColor.opacity(0.12) : .secondary.opacity(0.07), in: .rect(cornerRadius: 10))
            .overlay { if selected { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var dayParts: some View {
        if draft.timesAreOrdered {
            Text("毎日、指定した時刻に右の画像に切り替えます。画像名を押すと変更できます。")
        } else {
            Label("朝、昼、夜の順に時刻を遅くしてください。", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        ForEach($draft.slots) { $slot in
            HStack {
                MinutePicker(label: slot.title, minute: $slot.minute)
                picturePicker($slot.selection)
            }
        }
    }

    @ViewBuilder private var everyday: some View {
        let preview = draft.firstPictures
        HStack {
            MinutePicker(label: "毎日", minute: $draft.minute)
            Spacer()
            Text("最初の\(preview.count)枚 / 全\(draft.pictures.count)枚").foregroundStyle(.secondary)
        }
        Text(draft.kind == .daily ? "今日を基準に、登録順で1日1枚ずつ表示します。" : "今日を基準に、全画像が一巡するまで重複せずに表示します。")
        HStack {
            ForEach(preview) { item in
                VStack {
                    SetThumbnail(item: item, images: images).frame(height: 68)
                    Text(item.title).font(.caption).lineLimit(1).truncationMode(.middle)
                }
                .frame(maxWidth: .infinity)
                .help(item.thumbnailHelp)
            }
        }
    }

    @ViewBuilder private var anniversary: some View {
        Text("毎年この日だけ、選んだ1枚を終日表示します。")
        HStack {
            DatePicker("日付", selection: $draft.anniversary.startDay.date, displayedComponents: .date)
                .fixedSize()
            TextField("予定名", text: $draft.anniversary.title, prompt: Text("誕生日など"))
                .textFieldStyle(.roundedBorder)
        }
        HStack {
            Text("表示する画像")
            picturePicker($draft.anniversary.selection)
        }
        Text("月日だけを使います。日付・期間の予定があればそちらを優先し、他の記念日や曜日より先に表示します。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func picturePicker(_ value: Binding<PictureSelection>) -> some View {
        SelectionPicker(value: value, items: draft.pictures, images: images, showsOrder: false)
    }
}

private extension ScheduleTemplateDraft.Kind {
    var icon: String {
        switch self {
        case .dayParts: "sun.horizon"
        case .daily: "calendar"
        case .shuffle: "shuffle"
        case .anniversary: "gift"
        }
    }
}
