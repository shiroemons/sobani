import Cocoa
import Combine
import ImageIO
import os.log
import UniformTypeIdentifiers

// MARK: - Image Manager

/// 画像の登録・読み込み・削除を管理するシングルトン。
///
/// `~/Library/Application Support/Sobani/images/` に画像を格納し、
/// パストラバーサル防止、拡張子・内容のチェック、重複ファイル名のリネームを行う。
@MainActor
final class ImageManager {
    private let logger = Logger(category: "ImageManager")
    static let shared = ImageManager()
    nonisolated static let supportedExtensions = ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic"]

    nonisolated static func isSupportedExtension(_ ext: String) -> Bool {
        supportedExtensions.contains(ext.lowercased())
    }

    private let baseDirectory: URL?
    private let loadBundledImage: () -> NSImage?
    private var cachedImageNames: (directory: ImageFile, names: [String])?
    // 最後の表示先が閉じた時点でフル解像度の画像を解放する。
    private struct SharedImage {
        weak var image: NSImage?
        let file: ImageFile
    }
    private var imageCache: [String: SharedImage] = [:]
    private let thumbnailCache = NSCache<AnyObject, NSImage>()
    private weak var cachedDefaultImage: NSImage?
    private var pendingChanges: Set<String>?

    private let appSupportURL: URL?
    lazy var sets = ImageSetLibrary(directory: appSupportURL)
    private let imagesDirectoryURL: URL?

    /// テストDI用。プロダクションコードでは `shared` を使用すること。
    init(baseDirectory: URL? = nil, loadBundledImage: @escaping () -> NSImage? = { NSImage(named: "default_image") }) {
        self.baseDirectory = baseDirectory
        self.loadBundledImage = loadBundledImage
        thumbnailCache.countLimit = 120
        thumbnailCache.totalCostLimit = 12 * 1024 * 1024
        let appDir = AppSupportDirectory.url(baseDirectory: baseDirectory, logger: logger)
        self.appSupportURL = appDir
        self.imagesDirectoryURL = appDir.flatMap { [logger] directory in
            AppSupportDirectory.ensureSubdirectory("images", in: directory, logger: logger)
        }
    }

    private func modifyImagesDirectory(_ operation: () throws -> Void) rethrows {
        // 外部での変更を今回の差分だけで上書きしない。次の一覧取得時にまとめて読み直す。
        if let directory = cachedImageNames?.directory, ImageFile(url: directory.url) != directory {
            cachedImageNames = nil
        }
        try operation()
        if let url = cachedImageNames?.directory.url, let updated = ImageFile(url: url) {
            cachedImageNames?.directory = updated
        } else {
            cachedImageNames = nil
        }
    }

    private func writeRegisteredImage(_ data: Data, to url: URL) throws {
        try modifyImagesDirectory {
            try data.write(to: url, options: .withoutOverwriting)
        }
        let name = url.lastPathComponent
        if let index = cachedImageNames?.names.firstIndex(where: { $0 >= name }) {
            guard cachedImageNames?.names[index] != name else { return }
            cachedImageNames?.names.insert(name, at: index)
        } else {
            cachedImageNames?.names.append(name)
        }
    }

    private func uniqueDestinationURL(for name: String, in directory: URL) -> URL? {
        let visibleName = name.hasPrefix(".") ? "_" + name.dropFirst() : name
        guard let initialURL = PathSanitizer.safeURL(name: visibleName, in: directory) else { return nil }
        let baseName = initialURL.deletingPathExtension().lastPathComponent
        let ext = initialURL.pathExtension
        let extSuffix = ext.isEmpty ? "" : ".\(ext)"
        let maxFileNameBytes = 255
        var finalURL = initialURL
        var counter = 1
        // リンク先が失われても、そのリンク自体の名前は使用中。
        while (try? FileManager.default.attributesOfItem(atPath: finalURL.path)) != nil {
            let counterSuffix = "_\(counter)\(extSuffix)"
            let maxBaseBytes = max(1, maxFileNameBytes - counterSuffix.utf8.count)
            let trimmedBase = PathSanitizer.truncate(baseName, maxByteCount: maxBaseBytes)
            finalURL = directory.appendingPathComponent("\(trimmedBase)\(counterSuffix)")
            counter += 1
        }
        return finalURL
    }

    /// 登録画像名に対応する `images/` 直下の URL。パストラバーサル対策済み。
    func registeredImageURL(named name: String) -> URL? {
        guard let imagesDir = imagesDirectoryURL else { return nil }
        guard let url = PathSanitizer.safeURL(name: name, in: imagesDir) else { return nil }
        // 大文字小文字を区別しないボリュームでも、一覧とキャッシュは実ファイル名で統一する。
        if let actual = try? url.resourceValues(forKeys: [.nameKey]).name,
           actual != url.lastPathComponent {
            return PathSanitizer.safeURL(name: actual, in: imagesDir)
        }
        return url
    }

    // MARK: - Validation

    /// 画像ファイルとして読み込め、寸法が上限内かを検証する。
    ///
    /// `NSImage(contentsOf:)` と違い画像全体をデコードしないため、巨大な画像や細工されたファイルでも
    /// メモリを使い果たさない。拡張子ではなく内容から形式を判定する。
    nonisolated static func isValidImageFile(at url: URL) -> Bool {
        validatedSource(at: url) != nil
    }

    // ImageIO は画素データが途切れた PNG でも部分画像を返して完了扱いにすることがある。
    // 終端の IEND チャンクは長さ・CRC を含め固定のため、全体を追加で読み込む必要はない。
    nonisolated private static let pngEnd = Data([0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])

    nonisolated private static func hasPNGEnd(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let length = UInt64(pngEnd.count)
        guard let end = try? handle.seekToEnd(), end >= length,
              (try? handle.seek(toOffset: end - length)) != nil else { return false }
        return (try? handle.read(upToCount: pngEnd.count)) == pngEnd
    }

    nonisolated private static func validatedSource(at url: URL) -> (source: CGImageSource, normalizationSize: Int?)? {
        validatedSource(CGImageSourceCreateWithURL(url as CFURL, nil)) { hasPNGEnd(at: url) }
    }

    // 登録後にファイルが差し替わる場合もあるため、原寸・縮小のどちらも読み込み時に検査する。
    nonisolated private static func validatedSource(
        _ source: CGImageSource?, type: UTType = .image, pngEndIsValid: () -> Bool
    ) -> (source: CGImageSource, normalizationSize: Int?)? {
        guard let source,
              let typeIdentifier = CGImageSourceGetType(source) as String?,
              UTType(typeIdentifier)?.conforms(to: type) == true,
              typeIdentifier != UTType.png.identifier || pngEndIsValid(),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              isAcceptableImageSize(width: width, height: height) else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        return (source, orientation == 1 ? nil : max(width, height))
    }

    /// 画像の寸法が登録できる範囲内か。
    nonisolated static func isAcceptableImageSize(width: Int, height: Int) -> Bool {
        width > 0 && height > 0
            && width <= AppConstants.maxImagePixelDimension
            && height <= AppConstants.maxImagePixelDimension
            && width * height <= AppConstants.maxImagePixelCount
    }

    /// `registerImage(_:name:)` の保存名。PNG データを別の拡張子で保存しないよう拡張子を `.png` に揃える。
    nonisolated static func pngFileName(for name: String) -> String? {
        let baseName = PathSanitizer.splitExtension(PathSanitizer.lastPathComponent(of: name)).base
        guard let safeBaseName = PathSanitizer.safeName(from: baseName) else { return nil }
        return safeBaseName + ".png"
    }

    // MARK: - Loading

    /// 登録済み画像名をソート済みリストで返す。結果はキャッシュされる。
    func registeredImageNames() -> [String] {
        guard let imagesDir = imagesDirectoryURL else { return [] }
        let directory = ImageFile(url: imagesDir)
        if let cached = cachedImageNames, cached.directory == directory {
            return cached.names
        }
        cachedImageNames = nil
        let fm = FileManager.default
        let files: [String]
        do {
            files = try fm.contentsOfDirectory(atPath: imagesDir.path)
        } catch {
            logger.error("Failed to list images directory at \(imagesDir.path): \(error.localizedDescription)")
            return []
        }
        let result = files
            .filter { name in
                guard !name.hasPrefix(".") else { return false }
                let ext = URL(fileURLWithPath: name).pathExtension
                guard Self.isSupportedExtension(ext) else { return false }
                var isDir: ObjCBool = false
                let path = imagesDir.appendingPathComponent(name).path
                return fm.fileExists(atPath: path, isDirectory: &isDir) && !isDir.boolValue
            }
            .sorted()
        if let directory { cachedImageNames = (directory, result) }
        return result
    }

    /// 指定名の登録済み画像を読み込む。パストラバーサル対策済み。
    func loadRegisteredImage(named name: String) -> NSImage? {
        guard let url = registeredImageURL(named: name) else { return nil }
        return Self.loadNormalizedImage(at: url)
    }

    func image(named name: String) -> NSImage? {
        if name == AppConstants.defaultImageName {
            return defaultImage()
        }
        return loadRegisteredImageCached(named: name)
    }

    func loadRegisteredImageCached(named name: String) -> NSImage? {
        registeredImage(named: name)?.image
    }

    func registeredImage(named name: String) -> (image: NSImage, displayName: String)? {
        guard let file = registeredFile(named: name), let image = original(for: file) else { return nil }
        return (image, file.url.lastPathComponent)
    }

    func original(for file: ImageFile) -> NSImage? {
        if let entry = imageCache[file.url.lastPathComponent], entry.file == file, let image = entry.image {
            return image
        }
        guard let image = Self.loadNormalizedImage(at: file.url), image.size.width > 0, image.size.height > 0,
              image.size.width.isFinite, image.size.height.isFinite else { return nil }
        remember(image, for: file)
        return image
    }

    private func remember(_ image: NSImage, for file: ImageFile) {
        if imageCache.count >= 32, imageCache.count.isMultiple(of: 16) {
            imageCache = imageCache.filter { $0.value.image != nil }
        }
        imageCache[file.url.lastPathComponent] = SharedImage(image: image, file: file)
    }

}

// MARK: - Registration

extension ImageManager {
    /// 新しいウィンドウと画像の差し替えでは、保存した画像自体を読めた場合だけ表示する。
    func registerAndLoadImage(from url: URL) -> (image: NSImage, displayName: String)? {
        guard let name = registerImage(from: url) else {
            logger.error("Failed to register image: \(url.lastPathComponent)")
            return nil
        }
        guard let loaded = registeredImage(named: name) else {
            logger.error("Failed to load registered image: \(name)")
            return nil
        }
        return loaded
    }

    /// 外部 URL から画像を `images/` にコピーして登録する。重複名は自動リネームされる。
    ///
    /// シンボリックリンクはリンク先の実体をコピーする。内容が画像でない・寸法が上限を超える場合は登録しない。
    @discardableResult
    func registerImage(from url: URL) -> String? {
        guard let imagesDir = imagesDirectoryURL else { return nil }
        guard Self.isSupportedExtension(url.pathExtension) else { return nil }
        guard let name = PathSanitizer.safeName(from: url.lastPathComponent) else { return nil }
        // copyItem はシンボリックリンクをリンクのままコピーするため、実体を解決してから検証・コピーする
        let sourceURL = url.resolvingSymlinksInPath()
        guard Self.isValidImageFile(at: sourceURL) else {
            logger.error("Rejected invalid or oversized image: \(url.lastPathComponent)")
            return nil
        }
        guard let finalURL = uniqueDestinationURL(for: name, in: imagesDir) else { return nil }
        do {
            // Finder のロック属性を引き継ぐと、登録後に削除できなくなる。
            try writeRegisteredImage(Data(contentsOf: sourceURL, options: .mappedIfSafe), to: finalURL)
            let finalName = finalURL.lastPathComponent
            imageChanged(finalName)
            return finalName
        } catch {
            logger.error("Failed to copy image: \(error.localizedDescription)")
            return nil
        }
    }

    /// NSImage を PNG として `images/` に保存して登録する。重複名は自動リネームされる。
    ///
    /// 保存名の拡張子は常に `.png` になる。実際に保存された名前を返すため、呼び出し側はこの戻り値を使うこと。
    @discardableResult
    func registerImage(_ image: NSImage, name: String) -> String? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let pngData = Self.pngData(from: cgImage) else {
            logger.error("Failed to encode image as PNG")
            return nil
        }
        return registerPNGData(pngData, name: name)
    }

    /// PNG にエンコード済みのデータを `images/` に保存して登録する。重複名は自動リネームされる。
    ///
    /// 大きな画像のエンコードをメインスレッドで行わないよう、別のキューでエンコードしたデータを登録するときに使う。
    /// 保存名の拡張子は常に `.png` になる。実際に保存された名前を返すため、呼び出し側はこの戻り値を使うこと。
    @discardableResult
    func registerPNGData(_ pngData: Data, name: String, original: NSImage? = nil) -> String? {
        guard let imagesDir = imagesDirectoryURL else { return nil }
        guard let fileName = Self.pngFileName(for: name) else { return nil }
        return registerData(pngData, fileName: fileName, type: .png, directory: imagesDir, original: original)
    }

    func registerArchivedImage(_ data: Data, name: String) -> String? {
        guard let directory = imagesDirectoryURL, let fileName = PathSanitizer.safeName(from: name),
              Self.isSupportedExtension(String(PathSanitizer.splitExtension(fileName).ext.dropFirst())) else { return nil }
        return registerData(data, fileName: fileName, type: .image, directory: directory, original: nil)
    }

    private func registerData(_ data: Data, fileName: String, type: UTType, directory: URL, original: NSImage?) -> String? {
        let source = Self.validatedSource(CGImageSourceCreateWithData(data as CFData, nil), type: type) {
            data.suffix(Self.pngEnd.count) == Self.pngEnd
        }
        guard source != nil else {
            logger.error("Rejected invalid or oversized image data")
            return nil
        }
        guard let destURL = uniqueDestinationURL(for: fileName, in: directory) else { return nil }
        do {
            try writeRegisteredImage(data, to: destURL)
            if let original, let file = ImageFile(url: destURL) {
                remember(original, for: file)
            }
            imageChanged(destURL.lastPathComponent)
        } catch {
            logger.error("Failed to write image data: \(error.localizedDescription)")
            return nil
        }
        return destURL.lastPathComponent
    }

    /// CGImage を PNG データにエンコードする。ImageIO はスレッドセーフなため、どのキューから呼んでもよい。
    nonisolated static func pngData(from cgImage: CGImage) -> Data? {
        guard isAcceptableImageSize(width: cgImage.width, height: cgImage.height),
              let data = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }

    @discardableResult
    func removeRegisteredImage(named name: String, matching confirmed: ImageFile? = nil) -> Bool {
        guard let url = registeredImageURL(named: name) else { return false }
        let key = url.lastPathComponent
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { return false }
            // 確認中に同名で登録し直された画像は、削除の対象に含めない。
            if let confirmed, ImageFile(url: url) != confirmed { return false }
            try modifyImagesDirectory {
                try FileManager.default.removeItem(at: url)
            }
            cachedImageNames?.names.removeAll { $0 == key }
            imageCache.removeValue(forKey: key)
            imageChanged(key)
            return true
        } catch {
            logger.error("Failed to remove image: \(error.localizedDescription)")
            return false
        }
    }

}

// MARK: - Custom Default

extension ImageManager {
    var customDefaultURL: URL? {
        appSupportURL?.appendingPathComponent("default.png")
    }

    private var existingCustomDefaultURL: URL? {
        guard let url = customDefaultURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    var hasCustomDefault: Bool { existingCustomDefaultURL != nil }

    /// デフォルト画像を返す。カスタムデフォルトが存在すればそれを、なければ内蔵アセットを返す。
    func defaultImage() -> NSImage? {
        if let cached = cachedDefaultImage {
            return cached
        }
        let image = existingCustomDefaultURL.flatMap(Self.loadNormalizedImage(at:)) ?? loadBundledImage()
        cachedDefaultImage = image
        return image
    }

    /// 外部 URL の画像をカスタムデフォルト画像として設定する。
    ///
    /// `registerImage(from:)` と同じく拡張子・内容・寸法を検証し、シンボリックリンクは実体をコピーする。
    /// - Returns: 設定できたか。失敗時は既存のカスタムデフォルトを保持する。
    @discardableResult
    func setCustomDefault(from url: URL) -> Bool {
        guard let destURL = customDefaultURL else { return false }
        guard Self.isSupportedExtension(url.pathExtension) else { return false }
        let sourceURL = url.resolvingSymlinksInPath()
        guard Self.isValidImageFile(at: sourceURL) else {
            logger.error("Rejected invalid or oversized default image: \(url.lastPathComponent)")
            return false
        }
        do {
            try Data(contentsOf: sourceURL, options: .mappedIfSafe).write(to: destURL, options: .atomic)
            invalidateDefaultImage()
            return true
        } catch {
            logger.error("Failed to set custom default: \(error.localizedDescription)")
            return false
        }
    }

    @discardableResult
    func resetCustomDefault() -> Bool {
        guard let url = customDefaultURL else { return false }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType != .typeDirectory else { return false }
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
            // 外部で削除済みでも、以前の画像を表示するキャッシュは破棄する。
        } catch {
            logger.error("Failed to reset custom default: \(error.localizedDescription)")
            return false
        }
        invalidateDefaultImage()
        return true
    }

    private func invalidateDefaultImage() {
        cachedDefaultImage = nil
        imageChanged(AppConstants.defaultImageName)
    }
}

// MARK: - Change Notifications

extension ImageManager {
    var changedImageNames: some Publisher<Set<String>, Never> {
        NotificationCenter.default.publisher(for: AppConstants.registeredImagesDidChange, object: self)
            .compactMap { $0.userInfo?["imageNames"] as? Set<String> }
    }

    func batchingChanges(_ body: () -> Void) {
        if pendingChanges != nil {
            body()
            return
        }
        pendingChanges = []
        body()
        let names = pendingChanges
        pendingChanges = nil
        if let names, !names.isEmpty { postChanges(names) }
    }

    private func imageChanged(_ name: String) {
        if baseDirectory == nil { CroppedImageHelper.invalidateCache(forImageNamed: name) }
        if pendingChanges == nil {
            postChanges([name])
        } else {
            pendingChanges?.insert(name)
        }
    }

    private func postChanges(_ names: Set<String>) {
        NotificationCenter.default.post(
            name: AppConstants.registeredImagesDidChange, object: self, userInfo: ["imageNames": names]
        )
    }
}

// MARK: - Thumbnail Loading

extension ImageManager {
    /// 更新日時を引き継いだファイルの置換も検出し、原画像とプレビューで同じ版を参照する。
    struct ImageFile: Hashable {
        let url: URL
        let modified: Date
        let number: UInt64?
        // 同じファイルへの上書きで更新日時が維持されても、サイズが変われば別の内容として扱う。
        let byteCount: UInt64?

        init?(url: URL) {
            guard let values = try? FileManager.default.attributesOfItem(atPath: url.path),
                  let modified = values[.modificationDate] as? Date else { return nil }
            self.url = url
            self.modified = modified
            self.number = values[.systemFileNumber] as? UInt64
            self.byteCount = values[.size] as? UInt64
        }
    }

    private struct ThumbnailKey: Hashable {
        let file: ImageFile
        let maxPixelSize: Int
    }

    func registeredFile(named name: String) -> ImageFile? {
        registeredImageURL(named: name).flatMap(ImageFile.init)
    }

    func loadRegisteredThumbnailCached(named name: String, maxPixelSize: CGFloat) -> NSImage? {
        guard let file = registeredFile(named: name) else { return nil }
        return thumbnail(for: file, maxPixelSize: maxPixelSize)
    }

    func thumbnail(for file: ImageFile, maxPixelSize: CGFloat) -> NSImage? {
        guard maxPixelSize.isFinite, maxPixelSize > 0 else { return nil }
        let bounded = min(maxPixelSize, CGFloat(AppConstants.maxImagePixelDimension))
        let clampedSize = max(1, Int(bounded.rounded()))
        let cacheKey = ThumbnailKey(file: file, maxPixelSize: clampedSize) as AnyObject
        if let cached = thumbnailCache.object(forKey: cacheKey) { return cached }
        guard let input = Self.validatedSource(at: file.url),
              let thumbnail = Self.makeThumbnailImage(from: input.source, maxPixelSize: clampedSize) else { return nil }
        thumbnailCache.setObject(thumbnail.image, forKey: cacheKey, cost: thumbnail.cost)
        return thumbnail.image
    }

    /// EXIF Orientation（2〜8）を持つ画像は正立化済み CGImage として読み込み、通常画像はそのまま読み込む。
    nonisolated static func loadNormalizedImage(at url: URL) -> NSImage? {
        guard let input = validatedSource(at: url) else { return nil }
        if let maxDimension = input.normalizationSize {
            // 反転や180度回転は縦横比では検出できないため、未補正の画像には戻さない。
            return makeThumbnailImage(from: input.source, maxPixelSize: maxDimension)?.image
        }
        return NSImage(contentsOf: url)
    }

    nonisolated private static func makeThumbnailImage(
        from source: CGImageSource, maxPixelSize: Int
    ) -> (image: NSImage, cost: Int)? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { cgImage in
            let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            return (image, cgImage.bytesPerRow * cgImage.height)
        }
    }
}
