import AppKit

@MainActor
enum SetImageRenderer {
    static func source(_ item: SetPicture, images: ImageManager, limit: CGFloat) -> NSImage? {
        guard let file = images.registeredFile(named: item.file) else { return nil }
        let crop = item.adjustment.crop
        if crop.isEffectivelyEqual(to: .full) {
            return images.thumbnail(for: file, maxPixelSize: limit)
        }
        guard let original = images.original(for: file), let pixels = CropImageSource.extractCGImage(from: original),
              let cropped = CropImageProcessor.applyFullCrop(to: pixels, cropRect: crop, maxOutputPixelSize: limit) else { return nil }
        return NSImage(cgImage: cropped, size: .zero)
    }

    static func render(
        _ item: SetPicture, canvas: CGSize, images: ImageManager, limit: CGFloat
    ) -> NSImage? {
        let adjustment = item.adjustment
        let longest = max(canvas.width, canvas.height)
        let factor = min(4096, max(1, limit)) / longest
        let width = max(1, Int((canvas.width * factor).rounded()))
        let height = max(1, Int((canvas.height * factor).rounded()))
        guard let image = source(item, images: images, limit: min(4096, limit * max(1, adjustment.scale))),
              let pixels = CropImageSource.extractCGImage(from: image),
              let context = CropImageProcessor.makeBitmapContext(
                width: width, height: height, preferredColorSpace: pixels.colorSpace
              ) else { return nil }
        let frame = adjustment.frame(for: image.size, in: canvas)
        context.scaleBy(x: CGFloat(width) / canvas.width, y: CGFloat(height) / canvas.height)
        context.translateBy(x: frame.midX, y: canvas.height - frame.midY)
        context.rotate(by: -adjustment.angle * .pi / 180)
        context.scaleBy(x: adjustment.flipped ? -1 : 1, y: 1)
        context.setAlpha(adjustment.opacity)
        context.interpolationQuality = .high
        context.draw(pixels, in: CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height))
        guard let rendered = context.makeImage() else { return nil }
        return NSImage(cgImage: rendered, size: canvas)
    }

    /// 透明余白を除いた範囲を左上原点の画像座標で求める。完全透明なら枠を使う。
    static func visibleBounds(_ image: NSImage) -> CGRect {
        let full = CGRect(origin: .zero, size: image.size)
        guard let pixels = CropImageSource.extractCGImage(from: image) else { return full }
        let width = pixels.width
        let height = pixels.height
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ), let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return full }
        context.draw(pixels, in: CGRect(x: 0, y: 0, width: width, height: height))
        var left = width
        var top = height
        var right = -1
        var bottom = -1
        for row in 0..<height {
            for column in 0..<width where bytes[(row * width + column) * 4 + 3] > 0 {
                left = min(left, column)
                right = max(right, column)
                top = min(top, row)
                bottom = max(bottom, row)
            }
        }
        guard right >= left else { return full }
        let box = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        return box.applying(CGAffineTransform(scaleX: full.width / CGFloat(width), y: full.height / CGFloat(height)))
    }
}

struct PictureAlignment {
    enum SizeRule: String, CaseIterable {
        case height = "高さ"
        case width = "幅"
        case keep = "変更なし"
    }

    enum Vertical: String, CaseIterable {
        case bottom = "下端"
        case top = "上端"
        case middle = "中央"
        case keep = "変更なし"
    }

    var size = SizeRule.height
    var vertical = Vertical.bottom
    var center = true
    var trim = true

    struct Sample {
        let size: CGSize
        let bounds: CGRect

        func rect(_ adjustment: PictureAdjustment, canvas: CGSize) -> CGRect {
            let frame = adjustment.frame(for: size, in: canvas)
            let zoom = frame.width / size.width
            let transform = CGAffineTransform(translationX: frame.midX, y: frame.midY)
                .rotated(by: adjustment.angle * .pi / 180)
                .scaledBy(x: adjustment.flipped ? -zoom : zoom, y: zoom)
                .translatedBy(x: -size.width / 2, y: -size.height / 2)
            return bounds.applying(transform)
        }
    }

    func apply(to adjustment: inout PictureAdjustment, sample: Sample, canvas: CGSize, target: CGRect) {
        let old = sample.rect(adjustment, canvas: canvas)
        switch size {
        case .width: adjustment.scale *= target.width / old.width
        case .height: adjustment.scale *= target.height / old.height
        case .keep: break
        }
        adjustment.scale = min(40, max(0.01, adjustment.scale))
        let new = sample.rect(adjustment, canvas: canvas)
        if center { adjustment.offset.x -= (new.midX - canvas.width / 2) / canvas.width }
        switch vertical {
        case .top: adjustment.offset.y += (target.minY - new.minY) / canvas.height
        case .middle: adjustment.offset.y += (canvas.height / 2 - new.midY) / canvas.height
        case .bottom: adjustment.offset.y += (target.maxY - new.maxY) / canvas.height
        case .keep: break
        }
    }
}
