import SwiftUI
import UniformTypeIdentifiers

@MainActor
func setAction<Value>(_ value: Value, _ perform: @escaping (Value) -> Void) -> () -> Void {
    { perform(value) }
}

@MainActor
func setDialogAction(_ show: @escaping @MainActor () async -> Void) -> () -> Void {
    { Task { await show() } }
}

extension Binding {
    func update(_ value: Value) { wrappedValue = value }
    func present() where Value == Bool { update(true) }
    func hasOverride<Wrapped: Sendable>(default initial: Wrapped) -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { wrappedValue = $0 ? initial : nil })
    }
}

struct ImageSetsView: View {
    @Bindable var model: ManagementPanelViewModel
    private var library: ImageSetLibrary { model.imageManager.sets }

    var body: some View {
        GeometryReader { proxy in
            splitView(height: proxy.size.height)
        }
        .onAppear {
            if library[model.selectedSetID] == nil { select(library.collections.first?.id) }
        }
        .alert("画像セット", isPresented: showingError, actions: EmptyView.init, message: errorMessage)
    }

    private func splitView(height: CGFloat) -> some View {
        HSplitView {
            // 縮小時にスライダーの配置計算が循環しないよう、左右の高さを同じ親の計測値にそろえる。
            sidebar.frame(minWidth: 174, idealWidth: 204, maxWidth: 232).frame(height: height)
            Group {
                if let set = library[model.selectedSetID] {
                    ImageSetDetail(model: model, set: set).id(set.id)
                } else {
                    ContentUnavailableView {
                        Label("画像セットを作成", systemImage: "photo.stack")
                    } description: {
                        Text("お気に入りの画像を1枚ずつ表示します。\n日替わりや朝・昼・夜の予定を作れます。")
                    } actions: {
                        Button("新しいセット", action: create).buttonStyle(.borderedProminent)
                        Button("ファイルから読み込む", action: setDialogAction(load))
                    }
                }
            }
            .frame(minWidth: 630, maxWidth: .infinity)
            .modifier(PanelSurface())
            .frame(height: height)
        }
    }

    func errorMessage() -> Text { Text(verbatim: library.error ?? "") }

    var showingError: Binding<Bool> {
        Binding(get: { library.error != nil }, set: { if !$0 { library.error = nil } })
    }

    var selection: Binding<UUID?> {
        Binding(get: { model.selectedSetID }, set: { select($0) })
    }

    private var sidebar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("マイセット").font(.headline).fixedSize()
                Spacer(minLength: 0)
                ToolbarIconButton(systemImage: "square.and.arrow.down", help: "読み込む", action: setDialogAction(load))
                ToolbarIconButton(systemImage: "plus", help: "新しいセット", action: create)
            }
            .controlSize(.small)
            .modifier(PanelGlassGroup())
            .foregroundStyle(Color(nsColor: .labelColor))
            .padding(.horizontal, 10)
            TextField("セット名で検索", text: $model.setSearch).padding(.horizontal, 10)
            setList
        }
        .padding(.top, 14)
        .modifier(PanelSurface())
    }

    private struct SelectedRow: Equatable {
        let id: UUID
        let index: Int
    }

    private var setList: some View {
        let matches = model.filteredSets
        let index = matches.firstIndex { $0.id == model.selectedSetID }
        let row = index.map { SelectedRow(id: matches[$0].id, index: $0) }
        return ScrollViewReader { reader in
            List(selection: selection) {
                ForEach(matches) { set in
                    HStack(spacing: 10) {
                        SetThumbnail(item: set.active.first, images: model.imageManager)
                            .frame(width: 38, height: 42)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(set.name).fontWeight(.medium).lineLimit(1)
                                .truncationMode(.middle).help(set.name)
                            Text("\(set.active.count) 枚 · \(set.schedule.mode.rawValue)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                    .tag(set.id)
                }
            }
            .scrollContentBackground(.hidden)
            .overlay(alignment: .top) {
                if matches.isEmpty, !model.setSearch.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary).accessibilityHidden(true)
                        Text("セットが見つかりません").font(.callout).multilineTextAlignment(.center)
                        Button("検索をクリア", action: clearSearch).controlSize(.small)
                    }
                    .padding(.top, 20)
                }
            }
            .task(id: row) {
                // 検索解除や新規追加で行が移動するので、一覧が更新されてから表示する。
                await Task.yield()
                if !Task.isCancelled, let row { reader.scrollTo(row.id) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResizeNotification, object: model.presentingWindow)) { _ in
                if model.presentingWindow != nil, let row { reader.scrollTo(row.id) }
            }
        }
    }

    private func select(_ id: UUID?) {
        guard id != model.selectedSetID else { return }
        model.selectedSetID = id
        model.selectedPictures = []
        model.setSection = 0
    }

    func clearSearch() { model.setSearch = "" }

    func create() {
        clearSearch()
        let set = ImageSet(name: library.uniqueName("新しいセット"))
        if library.put(set) { select(set.id) }
    }

    func load() async {
        let panel = NSOpenPanel()
        if let type = UTType(filenameExtension: "sobaniset") { panel.allowedContentTypes = [type] }
        guard let url = await model.runDialog(panel).first else { return }
        do {
            let set = try library.loadArchive(from: url, images: model.imageManager)
            clearSearch()
            select(set.id)
        } catch {
            library.error = "画像セットを読み込めませんでした。\n" + error.localizedDescription
        }
    }
}

extension SetPicture {
    var thumbnailHelp: String {
        [title, title == file ? "" : file, note].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct SetThumbnail: View {
    let item: SetPicture?
    let images: ImageManager

    var body: some View {
        if let item, let file = images.registeredFile(named: item.file),
           let image = images.thumbnail(for: file, maxPixelSize: 144) {
            Image(nsImage: image).resizable().scaledToFit().accessibilityLabel(item.title)
        } else {
            Image(systemName: "photo").foregroundStyle(.secondary).accessibilityLabel("画像なし")
        }
    }
}

struct ImageSetDetail: View {
    @Bindable var model: ManagementPanelViewModel
    @State private var editor: ImageSetEditor
    @State private var deleting = false
    @State private var choosing = false
    @State private var targeted = false
    @State private var options = false
    private var set: ImageSet { editor.set }
    private var draft: Binding<ImageSet> { Bindable(editor).set }
    private var pictures: SetPictureEditor { SetPictureEditor(set: draft, model: model) }

    init(model: ManagementPanelViewModel, set: ImageSet) {
        self.model = model
        _editor = State(initialValue: ImageSetEditor(model: model, set: set))
    }

    var body: some View {
        VStack(spacing: 12) {
            header
            if set.items.isEmpty {
                ContentUnavailableView {
                    Label("ここに画像をドロップ", systemImage: "square.and.arrow.down")
                } description: {
                    Text("最初は毎日0時に順番に切り替わります。\n3枚あれば「朝・昼・夜」も設定できます。")
                } actions: { addButtons }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Picker("編集内容", selection: $model.setSection) {
                        Text("画像（\(set.items.count)）").tag(0)
                        Text("スケジュール").tag(1)
                        Text("カレンダー").tag(2)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 410, alignment: .leading)
                    Spacer()
                    ScheduleTemplateButton(
                        schedule: set.schedule, items: set.items, preferred: pictures.current?.id,
                        images: model.imageManager, apply: editor.applySchedule
                    )
                }
                content
                Divider()
                footer
            }
        }
        .padding(16)
        .contentShape(Rectangle())
        .overlay { if targeted { RoundedRectangle(cornerRadius: 14).stroke(Color.accentColor, lineWidth: 3) } }
        .dropDestination(for: URL.self, action: editor.drop, isTargeted: $targeted.update)
        .sheet(isPresented: $choosing, content: editor.chooser)
        .sheet(item: $model.setWindowRequest, content: editor.windowPicker)
        .confirmationDialog("「\(set.name)」を削除しますか？", isPresented: $deleting) {
            Button("セットを削除", role: .destructive, action: editor.delete)
        } message: {
            Text("登録画像は残ります。このセットを表示中のウィンドウはデフォルト画像に戻ります。")
        }
        .onDisappear { editor.flush() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification), perform: editor.saveBeforeQuit)
    }

    @ViewBuilder private var content: some View {
        switch model.setSection {
        case 1:
            SetScheduleView(schedule: draft.schedule, items: set.items, images: model.imageManager)
        case 2:
            SetCalendarView(set: set, images: model.imageManager)
        default:
            pictures
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                TextField("セット名", text: draft.name)
                    .textFieldStyle(.roundedBorder).font(.title2.bold()).help("\(set.name)\nクリックして名前を変更")
                headerActions
            }
            Text(editor.scopeLabel)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1).help(editor.scopeLabel)
        }
    }

    private var headerActions: some View {
        HStack {
            HStack {
                ToolbarIconButton(systemImage: "arrow.uturn.backward", help: "取り消す", action: editor.undo)
                    .disabled(!editor.canUndo)
                ToolbarIconButton(systemImage: "slider.horizontal.3", help: "表示枠と切り替え演出", action: $options.present)
                    .popover(isPresented: $options, content: editor.canvasSettings)
            }
            .modifier(PanelGlassGroup())
            .foregroundStyle(Color(nsColor: .labelColor))
            Menu {
                Button("複製", action: editor.duplicate)
                Button("画像を含めて書き出す…", action: setDialogAction(editor.export))
                Divider()
                Button("セットを削除…", role: .destructive, action: $deleting.present)
            } label: { Label("セットの操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly) }
            .menuStyle(.borderlessButton).fixedSize()
            if !editor.windows.isEmpty {
                Button("個別設定…", systemImage: "macwindow", action: editor.openWindowSettings)
                    .help("切り替え方をウィンドウごとに設定")
            }
            Button("ウィンドウに追加", action: editor.show)
                .buttonStyle(.borderedProminent).disabled(set.active.isEmpty)
        }
        .fixedSize()
    }

    private var addButtons: some View {
        HStack {
            Button("ファイルを追加…", action: setDialogAction(editor.openFiles))
            Button("登録画像から選ぶ…", action: $choosing.present).disabled(model.registeredImageNames.isEmpty)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            addButtons.fixedSize()
            TimelineView(.everyMinute) { tick in
                if let forecast = SetForecast(set: set, at: tick.date) {
                    SetForecastView(forecast: forecast, images: model.imageManager)
                } else {
                    HStack {
                        Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).accessibilityHidden(true)
                        if model.setSection == 0 {
                            Text("「切り替えに含める」をオンにしてください")
                        } else {
                            Text("すべての画像が除外中です")
                            Button("画像の設定へ", action: showPictures)
                        }
                    }
                    .font(.callout)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    func showPictures() { model.setSection = 0 }
}

struct SetForecastView: View {
    let forecast: SetForecast
    let images: ImageManager
    var currentLabel = "今の予定"

    var body: some View {
        HStack(spacing: 10) {
            entry(forecast.current, label: currentLabel)
            if let next = forecast.next {
                Image(systemName: "arrow.right").foregroundStyle(.secondary).accessibilityHidden(true)
                entry(next, label: "次回 \(next.timeLabel(relativeTo: forecast.current.date))")
            }
            if let rule = forecast.tomorrow {
                Divider().frame(height: 28)
                specialDay(rule)
            }
        }
        .font(.callout)
    }

    var adaptive: some View {
        ViewThatFits(in: .horizontal) {
            self
            stacked
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 8) {
            entry(forecast.current, label: currentLabel)
            if let next = forecast.next {
                entry(next, label: "次回 \(next.timeLabel(relativeTo: forecast.current.date))")
            }
            if let rule = forecast.tomorrow { specialDay(rule) }
        }
        .font(.callout)
    }

    private func specialDay(_ rule: ScheduleException) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("明日の特別日", systemImage: "calendar.badge.clock")
                .font(.caption).foregroundStyle(.secondary).fixedSize()
            Text(rule.displayTitle).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
        }
        .help("明日は「\(rule.displayTitle)」が普段の予定より優先されます。")
    }

    private func entry(_ item: SetForecast.Entry, label: String) -> some View {
        let heading = "\(label) · \(item.reason.title)"
        return HStack(spacing: 6) {
            SetThumbnail(item: item.picture, images: images).frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    Text(heading)
                    Text(label).fixedSize()
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .accessibilityLabel(heading)
                Text(item.picture.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            }
        }
        .accessibilityElement(children: .combine)
        .help([heading, item.picture.title, item.reason.priority].compactMap { $0 }.joined(separator: "\n"))
    }
}

struct SetCanvasSettings: View {
    @Binding var set: ImageSet

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("表示枠と初期サイズ（pt）").font(.headline)
            HStack {
                SetNumberField(title: "幅", value: $set.canvas.width, range: 100...6000)
                SetNumberField(title: "高さ", value: $set.canvas.height, range: 100...6000)
            }
            SetTransitionEditor(transition: $set.transition)
        }
        .padding(18).frame(width: 324)
    }
}

@MainActor @Observable
final class ImageSetEditor {
    private let model: ManagementPanelViewModel
    private var history: [ImageSet] = []
    private let saveDelay = Debouncer(delay: 0.25)
    private var undoing = false
    private var library: ImageSetLibrary { model.imageManager.sets }
    var canUndo: Bool { !history.isEmpty }
    var set: ImageSet {
        didSet {
            guard oldValue != set else { return }
            if !undoing, !saveDelay.isPending {
                history = Array(history.suffix(29)) + [oldValue]
            }
            saveDelay.schedule { [weak self] in self?.persist() }
        }
    }

    init(model: ManagementPanelViewModel, set: ImageSet) {
        self.model = model
        self.set = set
    }

    func undo() {
        flush()
        if let previous = history.popLast() {
            undoing = true
            set = previous
            undoing = false
            flush()
        }
    }

    func flush() { saveDelay.flush() }

    func saveBeforeQuit(_ notification: Notification) { flush() }

    func applySchedule(_ schedule: ImageSchedule) {
        // 直前の画像編集とまとめず、テンプレートだけを一度で取り消せるようにする。
        flush()
        set.schedule = schedule
        flush()
        model.setSection = 1
    }

    var windows: [ManagementPanelViewModel.WindowInfo] { model.windows(using: set.id) }

    var scopeLabel: String {
        let targets = windows
        guard !targets.isEmpty else { return "このセットに自動保存" }
        if model.setSection == 0 { return "画像の調整を\(targets.count)つのウィンドウに反映 · 自動保存" }
        let custom = targets.count { $0.playback?.customSchedule != nil }
        let usage = "\(targets.count - custom) / \(targets.count) ウィンドウが連動"
        return model.setSection == 1 ? "共通の予定 · \(usage) · 自動保存" : "共通の予定をプレビュー · \(usage)"
    }

    func openWindowSettings() {
        flush()
        let targets = windows
        model.setWindowRequest = .init(windowID: targets.count == 1 ? targets.first?.id : nil)
    }

    func windowPicker(_ request: ManagementPanelViewModel.SetWindowRequest) -> SetWindowPicker {
        SetWindowPicker(model: model, set: set, request: request)
    }

    func canvasSettings() -> SetCanvasSettings { SetCanvasSettings(set: Bindable(self).set) }

    func show() {
        flush()
        if persist() { model.appDelegate?.addSetWindow(set) }
    }

    @discardableResult
    private func persist() -> Bool {
        let draft = set
        guard let current = library[draft.id] else { return false }
        var updated = draft
        if updated.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { updated.name = "名称未設定" }
        return current == updated || library.put(updated)
    }

    func duplicate() {
        flush()
        var copy = set
        copy.id = UUID()
        copy.name = library.uniqueName(set.name + " のコピー")
        if library.put(copy) { model.selectedSetID = copy.id }
    }

    func delete() {
        saveDelay.cancel()
        if library.save(library.collections.filter { $0.id != set.id }) {
            model.selectedSetID = library.collections.first?.id
            model.selectedPictures = []
        }
    }

    func export() async {
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = (PathSanitizer.safeName(from: set.name) ?? "画像セット") + ".sobaniset"
        guard let url = await model.runDialog(dialog).first else { return }
        do {
            try library.export(set, to: url, images: model.imageManager)
        } catch {
            library.error = "書き出せませんでした。\n" + error.localizedDescription
        }
    }

    func openFiles() async {
        let panel = ImageFileDialog.makeOpenPanel()
        panel.allowsMultipleSelection = true
        addFiles(await model.runDialog(panel))
    }

    func drop(_ urls: [URL], at point: CGPoint = .zero) -> Bool {
        let files = urls.filter(\.isFileURL)
        guard !files.isEmpty else { return false }
        addFiles(files)
        return true
    }

    func chooser() -> SetImageChooser {
        SetImageChooser(model: model, existing: Set(set.items.map(\.file)), add: append)
    }

    private func addFiles(_ urls: [URL]) {
        var added: [String] = []
        var failures: [String] = []
        model.imageManager.batchingChanges {
            for url in urls {
                if let name = model.imageManager.registerImage(from: url) {
                    added.append(name)
                } else {
                    failures.append(url.lastPathComponent)
                }
            }
        }
        append(added)
        if !failures.isEmpty { library.error = "追加できなかった画像\n" + failures.joined(separator: "\n") }
    }

    func append(_ files: [String]) {
        let items = files.map { SetPicture(file: $0) }
        guard let first = items.first else { return }
        set.items += items
        model.selectedPictures = [first.id]
        model.setSection = 0
    }
}

struct SetImageChooser: View {
    let model: ManagementPanelViewModel
    let existing: Set<String>
    let add: ([String]) -> Void
    @State private var selection: Set<String>
    @State private var query: String
    @Environment(\.dismiss) private var dismiss

    init(model: ManagementPanelViewModel, existing: Set<String>, add: @escaping ([String]) -> Void) {
        self.model = model
        self.existing = existing
        self.add = add
        _selection = State(initialValue: [])
        _query = State(initialValue: "")
    }

    var body: some View {
        let candidates = matches(query)
        VStack(alignment: .leading, spacing: 14) {
            Text("登録画像から追加").font(.title2.bold())
            TextField("画像名で検索", text: $query)
            List(candidates, id: \.self, selection: $selection) { name in
                HStack {
                    SetThumbnail(item: SetPicture(file: name), images: model.imageManager)
                        .frame(width: 42, height: 42)
                    Text(name).lineLimit(2).truncationMode(.middle).help(name)
                }
            }
            .overlay {
                if candidates.isEmpty {
                    if query.isEmpty {
                        ContentUnavailableView(
                            "追加できる画像がありません", systemImage: "photo.stack",
                            description: Text("このセットに追加済みの画像は表示されません。")
                        )
                    } else {
                        ContentUnavailableView.search(text: query)
                    }
                }
            }
            HStack {
                Text("⌘ または ⇧ で複数選択").foregroundStyle(.secondary)
                Spacer()
                Button("キャンセル", action: dismiss.callAsFunction)
                Button("\(selection.count) 枚を追加") {
                    add(model.registeredImageNames.filter(selection.contains))
                    dismiss()
                }.disabled(selection.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 490, height: 510)
    }

    func matches(_ text: String) -> [String] {
        model.registeredImageNames.filter {
            !existing.contains($0) && (text.isEmpty || $0.localizedCaseInsensitiveContains(text))
        }
    }
}
