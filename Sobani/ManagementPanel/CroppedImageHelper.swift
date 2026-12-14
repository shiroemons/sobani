import AppKit

@MainActor
enum CroppedImageHelper {
    /// サムネイルの長辺の上限（ピクセル）。管理パネルのプレビュー（最大 300pt）を Retina で表示できる大きさ
    private static let thumbnailMaxPixelSize: CGFloat = 640
    private static let cacheCountLimit = 100
    /// キャッシュ全体の上限（バイト）。コストには各サムネイルのビットマップサイズを使う
    private static let cacheTotalCostLimit = 24 * 1024 * 1024

    private struct CacheKey: Hashable {
        let imageName: String
        let maxPixelSize: CGFloat
        let cropRect: CropRect
    }

    private struct Entry {
        let image: NSImage
        let cost: Int
        var lastAccess = Date()
    }

    private static var cache: [CacheKey: Entry] = [:]

    struct Preview {
        let displayName: String
        let image: NSImage?
    }

    static func previews(
        for states: [WindowState], maxPixelSize: CGFloat = thumbnailMaxPixelSize, in manager: ImageManager = .shared
    ) -> [Preview] {
        // 同じ画像の窓をまとめ、元画像はその画像のクロップを作り終えるまでだけ保持する。
        var results = Array(repeating: Preview(displayName: AppConstants.defaultImageName, image: nil), count: states.count)
        for (name, indices) in Dictionary(grouping: states.indices, by: { states[$0].imageName }) {
            autoreleasepool {
                let isDefault = name == AppConstants.defaultImageName
                let registered = isDefault ? nil : manager.registeredThumbnail(named: name, maxPixelSize: maxPixelSize)
                let displayName = registered?.displayName ?? AppConstants.defaultImageName
                var source: NSImage?
                @MainActor func load() -> NSImage? {
                    if source == nil { source = manager.image(named: displayName) }
                    return source
                }
                let fallback = registered?.image ?? thumbnail(named: displayName, crop: .full, maxPixelSize: maxPixelSize, load: load)
                for index in indices {
                    let crop = states[index].forDisplayedImage(named: displayName).cropRect
                    var image = fallback
                    if let crop, !crop.isEffectivelyEqual(to: .full) {
                        image = thumbnail(named: displayName, crop: crop, maxPixelSize: maxPixelSize, load: load) ?? fallback
                    }
                    results[index] = Preview(displayName: displayName, image: image)
                }
            }
        }
        return results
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
        return thumbnail(named: imageName, crop: cropRect, maxPixelSize: thumbnailMaxPixelSize) { image } ?? image
    }

    static func thumbnail(
        named name: String, crop: CropRect, maxPixelSize: CGFloat, load: () -> NSImage?
    ) -> NSImage? {
        let key = CacheKey(imageName: name, maxPixelSize: maxPixelSize, cropRect: crop)
        if let cached = cache[key] {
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
        var total = cache.values.reduce(cost) { $0 + $1.cost }
        while total > cacheTotalCostLimit || cache.count >= cacheCountLimit {
            guard let oldest = cache.min(by: { $0.value.lastAccess < $1.value.lastAccess }) else { return result }
            total -= oldest.value.cost
            cache.removeValue(forKey: oldest.key)
        }
        cache[key] = Entry(image: result, cost: cost)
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
