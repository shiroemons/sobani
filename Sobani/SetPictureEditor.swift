import SwiftUI

struct SetPictureEditor: View {
    @Binding var set: ImageSet
    @Bindable var model: ManagementPanelViewModel
    @State private var aligning: Bool
    @State private var removing: Bool

    init(set: Binding<ImageSet>, model: ManagementPanelViewModel) {
        _set = set
        self.model = model
        _aligning = State(initialValue: false)
        _removing = State(initialValue: false)
    }

    private var selected: [SetPicture] {
        let selected = set.items.filter { model.selectedPictures.contains($0.id) }
        return selected.isEmpty ? Array(set.items.prefix(1)) : selected
    }

    var current: SetPicture? { selected.first { $0.id == model.primaryPicture } ?? selected.first }

    var body: some View {
        VStack(spacing: 12) {
            if let item = current {
                SetInspector(item: binding(item), canvas: set.canvas, model: model).id(item.id)
            }
            HStack {
                Text(selected.count > 1 ? "\(selected.count) 枚を選択" : "⌘ で複数選択 · ドラッグで並び替え")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("すべて選択", action: selectAll)
                Button("一括調整…", action: $aligning.present).disabled(selected.count < 2)
                Menu("操作") {
                    Button("切り替えに含める", action: setAction(true, include))
                    Button("一時的に除外", action: setAction(false, include))
                    Button("枠に収める", action: fit)
                    Button("調整をリセット", action: reset)
                    Divider()
                    Button("セットから外す…", role: .destructive, action: $removing.present)
                }.fixedSize()
            }
            filmstrip
        }
        .sheet(isPresented: $aligning, content: alignmentEditor)
        .confirmationDialog("選択した画像をセットから外しますか？", isPresented: $removing) {
            Button("セットから外す", role: .destructive, action: removeSelection)
        } message: { Text("登録済み画像には残ります。") }
    }

    func selectAll() { model.selectedPictures = Set(set.items.map(\.id)) }
    func include(_ enabled: Bool) { change { $0.enabled = enabled } }
    func reset() { change { $0.adjustment = PictureAdjustment() } }

    func alignmentEditor() -> SetAlignmentView? { alignmentEditor(preview: SetAlignmentPreview()) }

    func alignmentEditor(preview: SetAlignmentPreview) -> SetAlignmentView? {
        guard let current else { return nil }
        return SetAlignmentView(items: selected, reference: current.id, canvas: set.canvas, images: model.imageManager, preview: preview) { edited in
            change { picture in
                if let value = edited[picture.id] { picture.adjustment = value }
            }
        }
    }

    func fit() {
        change {
            $0.adjustment.offset = .zero
            $0.adjustment.scale = 1
            $0.adjustment.angle = 0
        }
    }

    func removeSelection() {
        set.remove(Set(selected.map(\.id)))
        model.selectedPictures = []
    }

    func binding(_ item: SetPicture) -> Binding<SetPicture> {
        Binding(get: { set.items.first { $0.id == item.id } ?? item }, set: { updated in
            guard let index = set.items.firstIndex(where: { $0.id == item.id }) else { return }
            set.items[index] = updated
        })
    }

    func change(_ action: (inout SetPicture) -> Void) {
        let ids = Set(selected.map(\.id))
        var items = set.items
        for index in items.indices where ids.contains(items[index].id) { action(&items[index]) }
        set.items = items
    }

    func move(_ source: String?, to item: SetPicture) -> Bool {
        guard let from = set.items.firstIndex(where: { $0.id.uuidString == source }),
              let target = set.items.firstIndex(of: item) else { return false }
        set.items.move(fromOffsets: [from], toOffset: target > from ? target + 1 : target)
        return true
    }

    func select(_ item: SetPicture, extending: Bool) {
        if extending {
            if model.selectedPictures.isEmpty, let first = current { model.selectedPictures.insert(first.id) }
            if !model.selectedPictures.insert(item.id).inserted { model.selectedPictures.remove(item.id) }
        } else {
            model.selectedPictures = [item.id]
        }
        model.primaryPicture = item.id
    }

    func dragProvider(for item: SetPicture) -> () -> NSItemProvider {
        { NSItemProvider(object: item.id.uuidString as NSItemProviderWriting) }
    }

    func drop(on item: SetPicture) -> ([String], CGPoint) -> Bool {
        { values, _ in move(values.first, to: item) }
    }

    private struct ThumbnailTarget: Equatable {
        let id: UUID?
        let width: CGFloat
    }

    private var filmstrip: some View {
        GeometryReader { geometry in
            let target = ThumbnailTarget(id: current?.id, width: geometry.size.width)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 8) {
                        ForEach(set.items) { item in
                            thumbnail(item).id(item.id)
                                .onDrag(dragProvider(for: item))
                                .dropDestination(for: String.self, action: drop(on: item))
                        }
                    }.padding(3)
                }
                .task(id: target) {
                    // サイドバーの幅を確定するレイアウト中にスクロールすると、選択画像が枠外に残る。
                    await Task.yield()
                    if !Task.isCancelled, let id = target.id { reader.scrollTo(id) }
                }
            }
        }
        .frame(height: 100)
    }

    func pick(_ item: SetPicture) { select(item, extending: NSEvent.modifierFlags.contains(.command)) }

    private func thumbnail(_ item: SetPicture) -> some View {
        let picked = model.selectedPictures.contains(item.id) || current?.id == item.id
        return Button(action: setAction(item, pick)) {
            VStack(spacing: 5) {
                SetThumbnail(item: item, images: model.imageManager).frame(width: 72, height: 58)
                Text(item.title).font(.caption).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 4)
            }
            .frame(width: 88, height: 90)
            .opacity(item.enabled ? 1 : 0.4)
            .background(picked ? Color.accentColor.opacity(0.16) : .secondary.opacity(0.07), in: .rect(cornerRadius: 10))
            .overlay { if picked { RoundedRectangle(cornerRadius: 10).stroke(Color.accentColor, lineWidth: 2) } }
            .overlay(alignment: .topTrailing) {
                if !item.enabled { Image(systemName: "eye.slash").accessibilityLabel("除外中").padding(4) }
            }
        }
        .buttonStyle(.plain).help(item.thumbnailHelp)
    }
}

struct SetInspector: View {
    private struct Source: Equatable {
        let file: String
        let crop: CropRect
    }

    @Binding var item: SetPicture
    let canvas: CGSize
    let model: ManagementPanelViewModel
    @State private var image: NSImage?
    @State private var tools: SetPictureTools

    init(item: Binding<SetPicture>, canvas: CGSize, model: ManagementPanelViewModel, tools: SetPictureTools? = nil) {
        _item = item
        self.model = model
        self.canvas = canvas
        _tools = State(initialValue: tools ?? SetPictureTools(item: item, model: model))
    }

    var body: some View {
        HStack(spacing: 18) {
            VStack {
                if let image {
                    PictureCanvas(image: image, canvas: canvas, adjustment: $item.adjustment)
                    Text("表示枠 \(Int(canvas.width)) × \(Int(canvas.height)) pt   ·   ドラッグで移動、四隅か倍率で拡大・縮小")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ContentUnavailableView(
                        "画像を読み込めません", systemImage: "photo",
                        description: Text("登録済み画像管理で元の画像を確認してください。")
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("編集中").font(.caption).foregroundStyle(.secondary).fixedSize()
                        Text(item.file).font(.headline).lineLimit(1).truncationMode(.middle).help(item.file)
                    }
                    TextField("表示名", text: $item.name).help(item.title)
                    TextField("メモ", text: $item.note, axis: .vertical).lineLimit(1...3)
                    Toggle("切り替えに含める", isOn: $item.enabled)
                    Divider()
                    if let image {
                        PictureFields(adjustment: $item.adjustment, canvas: canvas, size: image.size)
                    }
                    HStack {
                        Button("切り取り…", action: tools.editCrop)
                        Button("背景を除去", action: tools.removeBackground).disabled(tools.removal != nil)
                        if tools.removal != nil { ProgressView().controlSize(.small) }
                    }
                    .disabled(image == nil)
                    Button("この画像の調整をリセット", action: setAction(PictureAdjustment(), $item.adjustment.update))
                }.padding(4)
            }.frame(width: 232)
        }
        .onChange(of: Source(file: item.file, crop: item.adjustment.crop), initial: true) { load() }
        .onDisappear(perform: tools.close)
    }

    private func load() {
        image = SetImageRenderer.source(item, images: model.imageManager, limit: 1200)
    }

}

@MainActor @Observable
final class SetPictureTools: CropEditorPanelDelegate {
    private let model: ManagementPanelViewModel
    private let picture: Binding<SetPicture>
    private(set) var editor: CropEditorPanelController?
    private(set) var removal: BackgroundRemovalManager.Request?

    init(item: Binding<SetPicture>, model: ManagementPanelViewModel) {
        self.picture = item
        self.model = model
    }

    func editCrop() {
        let item = picture.wrappedValue
        guard let window = model.presentingWindow, let source = model.imageManager.registeredImage(named: item.file) else { return }
        editor?.close()
        let panel = CropEditorPanelController(cropRect: item.adjustment.crop)
        editor = panel
        panel.delegate = self
        panel.show(image: source.image, near: window)
    }

    func removeBackground() {
        let file = picture.wrappedValue.file
        guard let source = model.imageManager.registeredImage(named: file) else { return }
        removal = model.backgroundRemovalManager.removeBackground(from: source.image) { [weak self] result in
            self?.accept(result, file: file)
        }
    }

    func accept(_ result: Result<BackgroundRemovalResult, BackgroundRemovalError>, file: String) {
        removal = nil
        guard picture.wrappedValue.file == file else { return }
        switch result {
        case .success(let output):
            let name = PathSanitizer.splitExtension(file).base + "_nobg.png"
            if let saved = model.imageManager.registerPNGData(output.pngData, name: name, original: output.image) {
                picture.wrappedValue.file = saved
            } else {
                model.imageManager.sets.error = L("background_removal.error.save_failed")
            }
        case .failure(.cancelled): break
        case .failure(let error): model.imageManager.sets.error = error.localizedDescription
        }
    }

    func close() {
        editor?.close()
        editor = nil
        removal?.cancel()
    }

    func cropEditorDidConfirm(_ editor: CropEditorPanelController, cropRect: CropRect) -> Bool {
        guard editor === self.editor else { return false }
        picture.wrappedValue.adjustment.crop = cropRect
        self.editor = nil
        return true
    }

    func cropEditorDidCancel(_ editor: CropEditorPanelController) { self.editor = nil }
}

struct PictureDrag {
    private var original: PictureAdjustment?

    // 拡大中も操作の起点を固定し、回転や移動で四隅の判定がずれないようにする。
    mutating func update(_ value: inout PictureAdjustment, from point: CGPoint, by translation: CGSize, image: CGSize, canvas: CGSize) {
        let start = original ?? value
        let frame = start.frame(for: image, in: canvas)
        let local = CGPoint(x: point.x - frame.midX, y: point.y - frame.midY)
            .applying(CGAffineTransform(rotationAngle: -start.angle * .pi / 180))
        if abs(abs(local.x) - frame.width / 2) <= 12, abs(abs(local.y) - frame.height / 2) <= 12 {
            let corner = CGPoint(x: local.x < 0 ? -1 : 1, y: local.y < 0 ? -1 : 1)
            resize(&value, by: translation, from: corner, size: PictureAdjustment().frame(for: image, in: canvas).size)
        } else {
            move(&value, by: translation, in: canvas)
        }
    }

    mutating func move(_ value: inout PictureAdjustment, by translation: CGSize, in size: CGSize) {
        let start = original ?? value
        original = start
        let x = start.offset.x + translation.width / size.width
        let y = start.offset.y + translation.height / size.height
        value.offset = CGPoint(x: min(1, max(-1, x)), y: min(1, max(-1, y)))
    }

    mutating func resize(_ value: inout PictureAdjustment, by translation: CGSize, from corner: CGPoint, size: CGSize) {
        let start = original ?? value
        original = start
        let delta = CGPoint(x: translation.width, y: translation.height)
            .applying(CGAffineTransform(rotationAngle: -start.angle * .pi / 180))
        let width = size.width * start.scale
        let height = size.height * start.scale
        let projected = delta.x * corner.x * width + delta.y * corner.y * height
        let factor = 1 + 2 * projected / (width * width + height * height)
        value.scale = min(40, max(0.01, start.scale * factor))
    }
}

private struct PictureGesture: NSViewRepresentable {
    let image: CGSize
    let canvas: CGSize
    @Binding var adjustment: PictureAdjustment

    func makeNSView(context: Context) -> PictureDragView { PictureDragView() }

    func updateNSView(_ view: PictureDragView, context: Context) {
        view.onDrag = { drag, point, translation in
            drag.update(&adjustment, from: point, by: translation, image: image, canvas: canvas)
        }
    }
}

final class PictureDragView: NSView {
    static let inset: CGFloat = 12
    var onDrag: ((inout PictureDrag, CGPoint, CGSize) -> Void)?
    private var drag = PictureDrag()
    private var start = CGPoint.zero
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        drag = PictureDrag()
        start = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let current = convert(event.locationInWindow, from: nil)
        let origin = CGPoint(x: start.x - Self.inset, y: start.y - Self.inset)
        onDrag?(&drag, origin, CGSize(width: current.x - start.x, height: current.y - start.y))
    }
}

struct PictureCanvas: View {
    let image: NSImage
    let canvas: CGSize
    @Binding var adjustment: PictureAdjustment

    var body: some View {
        GeometryReader { proxy in
            let zoom = max(0.001, min((proxy.size.width - 28) / canvas.width, (proxy.size.height - 28) / canvas.height))
            let size = CGSize(width: canvas.width * zoom, height: canvas.height * zoom)
            preview(in: size)
                .overlay {
                    PictureGesture(image: image.size, canvas: size, adjustment: $adjustment)
                        .frame(width: size.width + 2 * PictureDragView.inset, height: size.height + 2 * PictureDragView.inset)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("画像の位置とサイズのプレビュー")
    }

    func preview(in size: CGSize) -> some View {
        let frame = adjustment.frame(for: image.size, in: size)
        let picture = Image(nsImage: image)
            .resizable().accessibilityHidden(true)
            .scaleEffect(x: adjustment.flipped ? -1 : 1)
            .opacity(adjustment.opacity)
            .overlay { Rectangle().stroke(Color.accentColor, lineWidth: 1) }
        let handles = Color.clear
            .overlay(alignment: .topLeading) { handle.offset(x: -6, y: -6) }
            .overlay(alignment: .bottomLeading) { handle.offset(x: -6, y: 6) }
            .overlay(alignment: .topTrailing) { handle.offset(x: 6, y: -6) }
            .overlay(alignment: .bottomTrailing) { handle.offset(x: 6, y: 6) }

        // 実際のウィンドウと同じ範囲で画像を切り、四隅の操作用の余白にはハンドルだけを描く。
        return Rectangle().fill(.secondary.opacity(0.08))
            .frame(width: size.width, height: size.height)
            .overlay { position(picture, in: frame) }
            .clipped()
            .overlay { Rectangle().stroke(.secondary, style: StrokeStyle(dash: [4])) }
            .overlay { position(handles, in: frame) }
            .padding(PictureDragView.inset).clipped()
            .allowsHitTesting(false)
    }

    private func position(_ content: some View, in frame: CGRect) -> some View {
        content.frame(width: frame.width, height: frame.height)
            .rotationEffect(.degrees(adjustment.angle))
            .position(x: frame.midX, y: frame.midY)
    }

    private var handle: some View {
        Circle().fill(.white).overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
            .frame(width: 13, height: 13)
    }
}

struct SetNumberField: View {
    let title: String
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>
    @State private var input: String
    @FocusState private var focused: Bool

    init(title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) {
        self.title = title
        _value = value
        self.range = range
        _input = State(initialValue: "")
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .foregroundStyle(.secondary)
                .frame(minWidth: 26, alignment: .trailing)
            TextField(title, text: $input)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onChange(of: value, initial: true) { input = FormatUtils.integerString(value) }
                .onSubmit(submit)
                .onChange(of: focused) { if !focused { submit() } }
        }
    }

    func submit() { input = commit(input) }

    func commit(_ input: String) -> String {
        if let number = FormatUtils.parseFiniteNumber(input), input != FormatUtils.integerString(value) {
            value = min(range.upperBound, max(range.lowerBound, number))
        }
        return FormatUtils.integerString(value)
    }
}

struct PictureFields: View {
    @Binding var adjustment: PictureAdjustment
    let canvas: CGSize
    let size: CGSize

    var body: some View {
        let frame = adjustment.frame(for: size, in: canvas)
        VStack(alignment: .leading, spacing: 7) {
            Text("位置とサイズ").font(.headline)
            HStack {
                SetNumberField(title: "X", value: factor($adjustment.offset.x, canvas.width), range: -canvas.width...canvas.width)
                SetNumberField(title: "Y", value: factor($adjustment.offset.y, canvas.height), range: -canvas.height...canvas.height)
            }
            HStack {
                SetNumberField(title: "幅", value: factor($adjustment.scale, frame.width / adjustment.scale), range: 1...24000)
                SetNumberField(title: "高さ", value: factor($adjustment.scale, frame.height / adjustment.scale), range: 1...24000)
            }
            HStack {
                Slider(value: $adjustment.scale, in: 0.01...4).accessibilityLabel("拡大率")
                adjustmentField("倍率", unit: "%", value: factor($adjustment.scale, 100), range: 1...4000)
            }
            HStack {
                SetRotationDial(angle: $adjustment.angle).frame(width: 64, height: 64)
                    .frame(maxWidth: .infinity)
                adjustmentField("回転", unit: "°", value: $adjustment.angle, range: -360...360)
            }
            Toggle("左右反転", isOn: $adjustment.flipped)
            Slider(value: $adjustment.opacity, in: 0.01...1) { Text("不透明度") }
        }
    }

    private func adjustmentField(
        _ title: String, unit: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>
    ) -> some View {
        HStack(spacing: 4) {
            SetNumberField(title: title, value: value, range: range)
            Text(unit).foregroundStyle(.secondary).frame(width: 12, alignment: .leading)
        }
    }

    func factor(_ binding: Binding<CGFloat>, _ multiplier: CGFloat) -> Binding<CGFloat> {
        Binding(get: { binding.wrappedValue * multiplier }, set: { value in
            binding.wrappedValue = value / multiplier
            adjustment.scale = min(40, max(0.01, adjustment.scale))
        })
    }
}

private struct SetRotationDial: NSViewRepresentable {
    @Binding var angle: CGFloat

    func makeNSView(context: Context) -> RotationDialView {
        let dial = RotationDialView()
        dial.onAngleChanged = { angle = $0 }
        return dial
    }

    func updateNSView(_ nsView: RotationDialView, context: Context) { nsView.angle = angle }
}
