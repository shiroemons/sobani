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
        let image: NSImage
        let cost: Int
        var lastAccess = Date()
    }

    private static var cache: [CacheKey: Entry] = [:]
    private static var cacheCost = 0

    struct Preview {
        let displayName: String
        let image: NSImage?
    }

    @MainActor
    struct ImageChanges {
        private let names: Set<String>
        private let manager: ImageManager
        private var affectedFallbacks: [String: Bool] = [:]

        init(_ names: Set<String>, in manager: ImageManager) {
            self.names = names
            self.manager = manager
        }

        mutating func affects(_ preview: Preview, savedName: String) -> Bool {
            if names.contains(savedName) || names.contains(preview.displayName) { return true }
            // 代替表示中に表記違いで再登録されたかは、保存先の大文字・小文字の扱いに従う。
            guard preview.displayName == AppConstants.defaultImageName, savedName != preview.displayName else { return false }
            if let cached = affectedFallbacks[savedName] { return cached }
            let actual = manager.registeredImageURL(named: savedName)?.lastPathComponent
            let changed = actual.map(names.contains) ?? false
            affectedFallbacks[savedName] = changed
            return changed
        }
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
            var changes = ImageChanges(names, in: manager)
            indices = previews.indices.filter {
                changes.affects(previews[$0], savedName: preset.state(atFrontIndex: $0).imageName)
            }
        case .selection(let previousIndex):
            guard size < thumbnailMaxPixelSize else { return [] }
            indices = [previousIndex, selectedIndex].compactMap { $0 }.filter { previews.indices.contains($0) }
        }
        guard !indices.isEmpty else { return [] }
        let updates = Self.previews(
            for: indices.lazy.map { preset.state(atFrontIndex: $0) }, maxPixelSize: size,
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
        for states: some RandomAccessCollection<WindowState>, maxPixelSize: CGFloat? = nil,
        selectedIndex: Int? = nil, in manager: ImageManager = .shared
    ) -> [Preview] {
        func state(at offset: Int) -> WindowState {
            states[states.index(states.startIndex, offsetBy: offset)]
        }

        let overviewSize = maxPixelSize ?? previewPixelSize(forCount: states.count)
        // 同じ画像の窓をまとめ、元画像はその画像のクロップを作り終えるまでだけ保持する。
        var results = Array(repeating: Preview(displayName: AppConstants.defaultImageName, image: nil), count: states.count)
        for (name, indices) in Dictionary(grouping: results.indices, by: { state(at: $0).imageName }) {
            autoreleasepool {
                let file = name == AppConstants.defaultImageName ? nil : manager.registeredFile(named: name)
                let version = file ?? manager.customDefaultURL.flatMap(ImageManager.ImageFile.init)
                let displayName = file?.url.lastPathComponent ?? AppConstants.defaultImageName
                // 向きや DPI の正規化はキャッシュにない切り出しが必要なときに一度だけ行う。
                lazy var pixels: CGImage? = {
                    let image = if let file { manager.original(for: file) } else { manager.defaultImage() }
                    return image.flatMap(CropImageSource.extractCGImage)
                }()
                var fallbacks: [CGFloat: Preview] = [:]
                for index in indices {
                    let size = index == selectedIndex ? thumbnailMaxPixelSize : overviewSize
                    if let playback = state(at: index).playback, let set = manager.sets[playback.setID],
                       let picture = set.selection(at: Date(), playback: playback),
                       let image = SetImageRenderer.render(picture, canvas: set.canvas, images: manager, limit: size) {
                        results[index] = Preview(displayName: set.name, image: image)
                        continue
                    }
                    let crop = state(at: index).forDisplayedImage(named: displayName).cropRect
                    if let crop, !crop.isEffectivelyEqual(to: .full),
                       let image = thumbnail(named: displayName, crop: crop, maxPixelSize: size, file: version, load: { pixels }) {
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

    static func defaultThumbnail(maxPixelSize: CGFloat, in manager: ImageManager = .shared) -> NSImage? {
        defaultThumbnail(
            file: manager.customDefaultURL.flatMap(ImageManager.ImageFile.init),
            maxPixelSize: maxPixelSize, in: manager
        )
    }

    private static func defaultThumbnail(file: ImageManager.ImageFile?, maxPixelSize: CGFloat, in manager: ImageManager) -> NSImage? {
        if let file, let image = manager.thumbnail(for: file, maxPixelSize: maxPixelSize) { return image }
        return thumbnail(named: AppConstants.defaultImageName, crop: .full, maxPixelSize: maxPixelSize, file: file) {
            manager.defaultImage().flatMap(CropImageSource.extractCGImage)
        }
    }

    private static func fullPreview(
        file: ImageManager.ImageFile?, displayName: String, maxPixelSize: CGFloat, in manager: ImageManager
    ) -> Preview {
        let name = AppConstants.defaultImageName
        if displayName != name, let file, let image = manager.thumbnail(for: file, maxPixelSize: maxPixelSize) {
            return Preview(displayName: displayName, image: image)
        }
        let custom = displayName == name ? file : manager.customDefaultURL.flatMap(ImageManager.ImageFile.init)
        let image = defaultThumbnail(file: custom, maxPixelSize: maxPixelSize, in: manager)
        return Preview(displayName: name, image: image)
    }

    static func thumbnail(
        named name: String, crop: CropRect, maxPixelSize: CGFloat,
        file: ImageManager.ImageFile? = nil, load: () -> CGImage?
    ) -> NSImage? {
        let key = CacheKey(imageName: name, file: file, maxPixelSize: maxPixelSize, cropRect: crop)
        if let cached = cache[key] {
            cache[key]?.lastAccess = Date()
            return cached.image
        }

        guard let cgImage = load(),
              let croppedCG = CropImageProcessor.applyFullCrop(
                to: cgImage, cropRect: crop, maxOutputPixelSize: maxPixelSize
              ) else { return nil }

        let result = NSImage(
            cgImage: croppedCG,
            size: NSSize(width: croppedCG.width, height: croppedCG.height)
        )

        let cost = croppedCG.bytesPerRow * croppedCG.height
        // 単体で上限を超える画像のために、小さなプレビューを全件追い出さない。
        guard cost <= cacheTotalCostLimit else { return result }
        while cacheCost + cost > cacheTotalCostLimit || cache.count >= cacheCountLimit,
              let oldest = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess }) {
            removeEntry(for: oldest.key)
        }
        let previous = cache.updateValue(Entry(image: result, cost: cost), forKey: key)
        cacheCost += cost - (previous?.cost ?? 0)
        return result
    }

    private static func removeEntry(for key: CacheKey) {
        if let entry = cache.removeValue(forKey: key) { cacheCost -= entry.cost }
    }

    /// 指定した画像名のキャッシュだけを無効にする（同じ名前で画像の内容が変わったとき用）
    static func invalidateCache(forImageNamed imageName: String) {
        for key in cache.keys where key.imageName == imageName {
            removeEntry(for: key)
        }
    }

    /// キャッシュをすべて破棄する
    static func invalidateCache() {
        cache.removeAll()
        cacheCost = 0
    }
}
