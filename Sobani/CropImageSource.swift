import Cocoa

enum CropImageSource {
    /// NSImage から CGImage を安全に取得する（EXIF 回転・非正方 DPI も表示向きへ正規化）
    /// cgImage(forProposedRect:) が nil、または向き・縦横比が NSImage.size と一致しない場合は
    /// NSBitmapImageRep に描画して正規化する
    static func extractCGImage(from nsImage: NSImage) -> CGImage? {
        let imageSize = nsImage.size
        // 高速パス: 埋め込みCGImageがNSImageの表示向き・縦横比と一致し、EXIF回転がない場合のみ直接取得
        if let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil),
           !needsOrientationNormalization(nsImage: nsImage, cgImage: cgImage) {
            return cgImage
        }

        // 低速パス: NSBitmapImageRep に描画して向きと DPI を正規化（Retina対応）
        let representation = nsImage.bestRepresentation(for: .infinite, context: nil, hints: nil)
        let pixelDimension = representation.map { max($0.pixelsWide, $0.pixelsHigh) } ?? 0
        guard let pixelSize = normalizedPixelSize(displaySize: imageSize, pixelDimension: pixelDimension) else { return nil }

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize.width, pixelsHigh: pixelSize.height,
            bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0) else {
            return nil
        }

        guard let context = NSGraphicsContext(bitmapImageRep: bitmapRep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        nsImage.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height),
            from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        return bitmapRep.cgImage
    }

    private static func needsOrientationNormalization(
        nsImage: NSImage, cgImage: CGImage
    ) -> Bool {
        let imageSize = nsImage.size
        guard imageSize.width > 0, imageSize.height > 0, cgImage.width > 0, cgImage.height > 0 else {
            return false
        }
        let imageRatio = imageSize.width / imageSize.height
        let pixelRatio = CGFloat(cgImage.width) / CGFloat(cgImage.height)
        return abs(imageRatio - pixelRatio) / max(imageRatio, pixelRatio) > 0.01
    }

    static func normalizedPixelSize(
        displaySize: CGSize, pixelDimension: Int
    ) -> (width: Int, height: Int)? {
        guard displaySize.width.isFinite, displaySize.height.isFinite,
              displaySize.width > 0, displaySize.height > 0 else { return nil }
        let longest = max(displaySize.width, displaySize.height)
        let resolution = min(pixelDimension > 0 ? CGFloat(pixelDimension) : longest, CGFloat(AppConstants.maxImagePixelDimension))
        let width = max(1, (displaySize.width / longest * resolution).rounded())
        let height = max(1, (displaySize.height / longest * resolution).rounded())
        // 非正方 DPI の補正で短辺が大きくなる場合も、登録時の総画素数を超えない。
        let scale = min(1, sqrt(CGFloat(AppConstants.maxImagePixelCount) / (width * height)))
        return (max(1, Int(width * scale)), max(1, Int(height * scale)))
    }
}
