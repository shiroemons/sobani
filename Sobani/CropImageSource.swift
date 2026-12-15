import Cocoa

enum CropImageSource {
    /// 埋め込み画像が取得できない場合や表示と縦横比が異なる場合は、クロップと同じ色空間・画素形式で再描画する。
    static func extractCGImage(from nsImage: NSImage) -> CGImage? {
        extractCGImage(from: nsImage) { width, height, space in
            CropImageProcessor.makeBitmapContext(width: width, height: height, preferredColorSpace: space)
        }
    }

    static func extractCGImage(
        from nsImage: NSImage, makeContext: (Int, Int, CGColorSpace?) -> CGContext?
    ) -> CGImage? {
        let imageSize = nsImage.size
        let source = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil)
        if let cgImage = source, !needsOrientationNormalization(displaySize: imageSize, cgImage: cgImage) {
            return cgImage
        }

        let representation = nsImage.bestRepresentation(for: .infinite, context: nil, hints: nil)
        let pixelDimension = representation.map { max($0.pixelsWide, $0.pixelsHigh) } ?? 0
        guard let pixelSize = normalizedPixelSize(displaySize: imageSize, pixelDimension: pixelDimension),
              let context = makeContext(pixelSize.width, pixelSize.height, source?.colorSpace) else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        nsImage.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height),
            from: .zero, operation: .copy, fraction: 1.0)
        NSGraphicsContext.restoreGraphicsState()

        return context.makeImage()
    }

    private static func needsOrientationNormalization(
        displaySize: CGSize, cgImage: CGImage
    ) -> Bool {
        guard let imageRatio = GeometryUtils.aspectRatio(of: displaySize),
              cgImage.width > 0, cgImage.height > 0 else { return false }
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
