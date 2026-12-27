import SwiftUI

struct SetAlignmentView: View {
    let items: [SetPicture]
    let canvas: CGSize
    let images: ImageManager
    let apply: ([UUID: PictureAdjustment]) -> Void
    @State private var reference: UUID
    @State private var alignment = PictureAlignment()
    @State private var previewState: SetAlignmentPreview
    @Environment(\.dismiss) private var dismiss

    init(
        items: [SetPicture], reference: UUID, canvas: CGSize, images: ImageManager, preview: SetAlignmentPreview = SetAlignmentPreview(),
        apply: @escaping ([UUID: PictureAdjustment]) -> Void
    ) {
        self.items = items
        self.canvas = canvas
        self.images = images
        self.apply = apply
        _reference = State(initialValue: reference)
        _previewState = State(initialValue: preview)
    }

    private var edits: [UUID: PictureAdjustment] {
        let samples = previewState.samples
        guard let base = items.first(where: { $0.id == reference }), let sample = samples[reference] else { return [:] }
        let target = sample.rect(base.adjustment, canvas: canvas)
        var changes: [UUID: PictureAdjustment] = [:]
        for item in items {
            guard let source = samples[item.id] else { continue }
            var value = item.adjustment
            alignment.apply(to: &value, sample: source, canvas: canvas, target: target)
            changes[item.id] = previewState.copying ? base.adjustment : value
        }
        return changes
    }

    var body: some View {
        let changes = edits
        VStack(alignment: .leading, spacing: 14) {
            Text("選択した \(items.count) 枚を一括調整").font(.title2.bold())
            Picker("基準の画像", selection: $reference) {
                ForEach(items) { item in
                    Text(item.title).lineLimit(1).truncationMode(.middle).tag(item.id)
                }
            }
            Picker("操作", selection: $previewState.copying) {
                Text("自動整列").tag(false)
                Text("調整をコピー").tag(true)
            }.pickerStyle(.segmented)
            if previewState.copying {
                Text("位置・倍率・回転・反転・切り取り・不透明度を基準の画像に合わせます。")
            } else {
                Picker("そろえる大きさ", selection: $alignment.size) {
                    ForEach(PictureAlignment.SizeRule.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                Picker("縦の位置", selection: $alignment.vertical) {
                    ForEach(PictureAlignment.Vertical.allCases, id: \.self) { Text($0.rawValue) }
                }.pickerStyle(.segmented)
                HStack {
                    Toggle("水平方向の中央に配置", isOn: $alignment.center)
                    Toggle("透明な余白を無視", isOn: $alignment.trim)
                }
            }
            Divider()
            Text("適用後のプレビュー").font(.headline)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118))], spacing: 14) {
                    ForEach(items) { item in
                        if let adjustment = changes[item.id] {
                            preview(item, adjustment: adjustment)
                        }
                    }
                }
            }
            HStack {
                if changes.count < items.count {
                    Text("\(changes.count) / \(items.count) 枚を読み込み済み").foregroundStyle(.secondary)
                }
                Spacer()
                Button("キャンセル", action: dismiss.callAsFunction)
                Button("適用") {
                    apply(changes)
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(changes.isEmpty)
            }
        }
        .padding(22).frame(width: 620, height: 560)
        .task(id: alignment.trim) { await previewState.prepare(items, images: images, trim: alignment.trim) }
    }

    private func preview(_ item: SetPicture, adjustment: PictureAdjustment) -> some View {
        var adjusted = item
        adjusted.adjustment = adjustment
        let image = SetImageRenderer.render(adjusted, canvas: canvas, images: images, limit: 260)
        return VStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(height: 116).background(.secondary.opacity(0.1)).accessibilityHidden(true)
            }
            Text(item.title).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .help(item.thumbnailHelp)
    }

}

@MainActor @Observable
final class SetAlignmentPreview {
    private(set) var samples: [UUID: PictureAlignment.Sample] = [:]
    var copying = false

    func prepare(_ items: [SetPicture], images: ImageManager, trim: Bool) async {
        samples = [:]
        var loaded: [UUID: PictureAlignment.Sample] = [:]
        for item in items {
            guard !Task.isCancelled else { return }
            autoreleasepool {
                guard let image = SetImageRenderer.source(item, images: images, limit: 512) else { return }
                let rect = trim ? SetImageRenderer.visibleBounds(image) : CGRect(origin: .zero, size: image.size)
                loaded[item.id] = PictureAlignment.Sample(size: image.size, bounds: rect)
            }
            await Task.yield()
        }
        if !Task.isCancelled { samples = loaded }
    }
}
