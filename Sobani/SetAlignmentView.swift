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
                    let unavailable = !previewState.isLoading && previewState.samples[item.id] == nil
                    Text(unavailable ? "\(item.title)（読み込み不可）" : item.title)
                        .lineLimit(1).truncationMode(.middle).tag(item.id).disabled(unavailable)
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
            previews(changes).frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                if !changes.isEmpty, changes.count < items.count {
                    Text("読み込めない \(items.count - changes.count) 枚は変更しません。").foregroundStyle(.secondary)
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

    @ViewBuilder
    private func previews(_ changes: [UUID: PictureAdjustment]) -> some View {
        if previewState.isLoading {
            ProgressView("画像を読み込み中…")
        } else if previewState.samples.isEmpty {
            ContentUnavailableView(
                "選択した画像を読み込めません", systemImage: "photo",
                description: Text("登録済み画像管理で元の画像を確認してください。")
            )
        } else if changes.isEmpty {
            ContentUnavailableView(
                "基準の画像を読み込めません", systemImage: "photo",
                description: Text("上の「基準の画像」で別の画像を選んでください。")
            )
        } else {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118))], spacing: 14) {
                    ForEach(items) { item in
                        preview(item, adjustment: changes[item.id])
                    }
                }
            }
        }
    }

    private func preview(_ item: SetPicture, adjustment: PictureAdjustment?) -> some View {
        let image = adjustment.flatMap { value in
            var adjusted = item
            adjusted.adjustment = value
            return SetImageRenderer.render(adjusted, canvas: canvas, images: images, limit: 260)
        }
        return VStack {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(height: 116).background(.secondary.opacity(0.1)).accessibilityHidden(true)
            } else {
                VStack {
                    Image(systemName: "photo").font(.title2).accessibilityHidden(true)
                    Text("読み込み不可").font(.callout)
                }
                .foregroundStyle(.secondary)
                .frame(width: 116, height: 116).background(.secondary.opacity(0.1))
            }
            Text(item.title).font(.caption).lineLimit(1).truncationMode(.middle)
        }
        .help(item.thumbnailHelp)
    }

}

@MainActor @Observable
final class SetAlignmentPreview {
    private(set) var samples: [UUID: PictureAlignment.Sample] = [:]
    private(set) var isLoading = true
    var copying = false

    func prepare(_ items: [SetPicture], images: ImageManager, trim: Bool) async {
        isLoading = true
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
        guard !Task.isCancelled else { return }
        samples = loaded
        isLoading = false
    }
}
