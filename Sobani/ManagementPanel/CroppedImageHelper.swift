import AppKit

@MainActor
enum CroppedImageHelper {
    /// サムネイルの長辺の上限（ピクセル）。管理パネルのプレビュー（最大 300pt）を Retina で表示できる大きさ
    private static let thumbnailMaxPixelSize: CGFloat = 640
    static let compactPixelSize: CGFloat = 96
    private static let cacheCountLimit = 100
    /// キャッシュ全体の上限（バイト）。コストには各サムネイルのビットマップサイズを使う
    private static let cacheTotalCostLimit = 24 * 1024 * 1024

    private struct CacheKey: Hashable {
        let imageName: String
        let file: ImageManager.ImageFile?
        let maxPixelSize: CGFloat
        let cropRect: CropRect
    }

    private struct Entry {
        weak var source: NSImage?
        let image: NSImage
        let cost: Int
        var lastAccess = Date()
    }

    private static var cache: [CacheKey: Entry] = [:]

    struct Preview {
        let displayName: String
        let image: NSImage?
    }

    static func previewPixelSize(forCount count: Int) -> CGFloat {
        // 未選択の画像は RGBA で合計約 12 MiB を目安にし、一覧用の解像度は下回らない。
        let pixelsPerImage = CGFloat(12 * 1024 * 1024 / 4) / CGFloat(max(count, 1))
        return min(thumbnailMaxPixelSize, max(compactPixelSize, pixelsPerImage.squareRoot().rounded(.down)))
    }

    enum PreviewChange {
        case selection(previous: Int?)
        case images(Set<String>)
    }

    /// 画像の代替表示が変わった窓だけ、回転やクロップを含めて復元位置を計算し直す。
    @discardableResult
    static func updatePreviews(
        _ previews: inout [Preview], for preset: LayoutPreset, selectedIndex: Int?,
        change: PreviewChange, in manager: ImageManager = .shared
    ) -> [Int] {
        guard !previews.isEmpty, previews.count == preset.states.count else { return [] }
        let size = previewPixelSize(forCount: previews.count)
        let indices: [Int]
        switch change {
        case .images(let names):
            indices = previews.indices.filter {
                names.contains(preset.state(atFrontIndex: $0).imageName) || names.contains(previews[$0].displayName)
            }
        case .selection(let previousIndex):
            guard size < thumbnailMaxPixelSize else { return [] }
            indices = [previousIndex, selectedIndex].compactMap { $0 }.filter { previews.indices.contains($0) }
        }
        guard !indices.isEmpty else { return [] }
        let updates = Self.previews(
            for: indices.map { preset.state(atFrontIndex: $0) }, maxPixelSize: size,
            selectedIndex: selectedIndex.flatMap { indices.firstIndex(of: $0) }, in: manager
        )
        var changed: [Int] = []
        for (index, preview) in zip(indices, updates) {
            if previews[index].displayName != preview.displayName { changed.append(index) }
            previews[index] = preview
        }
        return changed
    }

    static func previews(
        for states: [WindowState], maxPixelSize: CGFloat? = nil, selectedIndex: Int? = nil, in manager: ImageManager = .shared
    ) -> [Preview] {
        let overviewSize = maxPixelSize ?? previewPixelSize(forCount: states.count)
        // 同じ画像の窓をまとめ、元画像はその画像のクロップを作り終えるまでだけ保持する。
        var results = Array(repeating: Preview(displayName: AppConstants.defaultImageName, image: nil), count: states.count)
        for (name, indices) in Dictionary(grouping: states.indices, by: { states[$0].imageName }) {
            autoreleasepool {
                let file = name == AppConstants.defaultImageName ? nil : manager.registeredFile(named: name)
                let version = file ?? manager.customDefaultURL.flatMap(ImageManager.ImageFile.init)
                let displayName = file?.url.lastPathComponent ?? AppConstants.defaultImageName
                var source: NSImage?
                @MainActor func load() -> NSImage? {
                    if let source { return source }
                    if let file {
                        source = manager.original(for: file)
                    } else {
                        source = manager.defaultImage()
                    }
                    return source
                }
                var fallbacks: [CGFloat: Preview] = [:]
                for index in indices {
                    let size = index == selectedIndex ? thumbnailMaxPixelSize : overviewSize
                    let crop = states[index].forDisplayedImage(named: displayName).cropRect
                    if let crop, !crop.isEffectivelyEqual(to: .full),
                       let image = thumbnail(named: displayName, crop: crop, maxPixelSize: size, file: version, load: load) {
                        results[index] = Preview(displayName: displayName, image: image)
                        continue
                    }
                    // 切り出し済みの画像だけで足りるときは、元画像全体の縮小版を作らない。
                    let preview = fallbacks[size] ?? fullPreview(file: version, displayName: displayName, maxPixelSize: size, in: manager)
                    fallbacks[size] = preview
                    results[index] = preview
                }
            }
        }
        return results
    }

    private static func fullPreview(
        file: ImageManager.ImageFile?, displayName: String, maxPixelSize: CGFloat, in manager: ImageManager
    ) -> Preview {
        if let file, let image = manager.thumbnail(for: file, maxPixelSize: maxPixelSize) {
            return Preview(displayName: displayName, image: image)
        }
        let name = AppConstants.defaultImageName
        let custom = displayName == name ? file : manager.customDefaultURL.flatMap(ImageManager.ImageFile.init)
        let image = thumbnail(named: name, crop: .full, maxPixelSize: maxPixelSize, file: custom) { manager.defaultImage() }
        return Preview(displayName: name, image: image)
    }

    /// クロップ済みサムネイル画像を返す。キャッシュがあればキャッシュを返す。
    /// - Parameters:
    ///   - image: 元画像
    ///   - cropRect: 適用するクロップ設定（nil または identity の場合は元画像をそのまま返す）
    ///   - imageName: キャッシュキーに使用する画像名
    static func croppedImage(
        from image: NSImage,
        cropRect: CropRect?,
        imageName: String
    ) -> NSImage {
        guard let cropRect, !cropRect.isEffectivelyEqual(to: .full) else {
            return image
        }
        return thumbnail(named: imageName, crop: cropRect, maxPixelSize: thumbnailMaxPixelSize, source: image) { image } ?? image
    }

    static func thumbnail(
        named name: String, crop: CropRect, maxPixelSize: CGFloat,
        file: ImageManager.ImageFile? = nil, source: NSImage? = nil, load: () -> NSImage?
    ) -> NSImage? {
        let key = CacheKey(imageName: name, file: file, maxPixelSize: maxPixelSize, cropRect: crop)
        if let cached = cache[key], source == nil || cached.source === source {
            cache[key]?.lastAccess = Date()
            return cached.image
        }

        // 実寸で復元できないクロップは、縮小後に描画できても適用しない。
        guard let image = load(), let cgImage = CropImageSource.extractCGImage(from: image),
              CropGeometry.canRender(crop, sourcePixels: CGSize(width: cgImage.width, height: cgImage.height)),
              let croppedCG = CropImageProcessor.applyFullCrop(
                to: cgImage, cropRect: crop, maxOutputPixelSize: maxPixelSize
              ) else { return nil }

        let result = NSImage(
            cgImage: croppedCG,
            size: NSSize(width: croppedCG.width, height: croppedCG.height)
        )

        let cost = croppedCG.bytesPerRow * croppedCG.height
        cache.removeValue(forKey: key)
        var total = cache.values.reduce(cost) { $0 + $1.cost }
        while total > cacheTotalCostLimit || cache.count >= cacheCountLimit {
            guard let oldest = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess }) else { return result }
            total -= oldest.value.cost
            cache.removeValue(forKey: oldest.key)
        }
        cache[key] = Entry(source: image, image: result, cost: cost)
        return result
    }

    /// 指定した画像名のキャッシュだけを無効にする（同じ名前で画像の内容が変わったとき用）
    static func invalidateCache(forImageNamed imageName: String) {
        for key in cache.keys where key.imageName == imageName {
            cache.removeValue(forKey: key)
        }
    }

    /// キャッシュをすべて破棄する
    static func invalidateCache() {
        cache.removeAll()
    }
}
