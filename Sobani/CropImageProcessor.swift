import Cocoa
import os.log

/// クロップ確定時の画像処理ロジック
///
/// 90° 回転・反転・パース補正・傾き補正・切り出し・形状マスクを、`CropGeometry.imageTransform`
/// （エディタのキャンバスと共通の変換）による 1 回の描画でまとめて適用する。
/// 中間ビットマップを作らず、再サンプリングも 1 回で済む。
enum CropImageProcessor {

    private static let logger = Logger(category: "CropImageProcessor")

    private static let bitsPerComponent = 8
    typealias BitmapAllocator = (_ width: Int, _ height: Int, _ colorSpace: CGColorSpace) -> CGContext?

    /// CropRectの全変換を適用して切り出した画像を返す
    /// - Parameters:
    ///   - image: 元画像のCGImage
    ///   - cropRect: 適用するCropRect
    ///   - maxOutputPixelSize: 指定すると出力の長辺がこの値以下になるよう縮小して描画する（サムネイル用）
    ///   - allocateBitmap: 描画が必要な場合に出力用のバッファを確保する
    /// - Returns: 処理済みのCGImage、または失敗時nil
    static func applyFullCrop(
        to image: CGImage, cropRect: CropRect, maxOutputPixelSize: CGFloat? = nil,
        allocateBitmap: BitmapAllocator = allocateContext
    ) -> CGImage? {
        guard cropRect.x.isFinite, cropRect.y.isFinite,
              cropRect.width.isFinite, cropRect.height.isFinite,
              cropRect.straightenAngle.isFinite,
              cropRect.verticalPerspective.isFinite,
              cropRect.horizontalPerspective.isFinite else {
            logger.error("Invalid non-finite values in CropRect")
            return nil
        }

        let sourceSize = CGSize(width: image.width, height: image.height)
        let effectiveSize = CropGeometry.effectiveSize(sourceSize, quarterTurns: cropRect.quarterTurns)
        let cropSize = CropGeometry.cropSize(for: cropRect, effectiveSize: effectiveSize)
        guard let (outputWidth, outputHeight) = CropGeometry.outputDimensions(
            for: cropSize, maxDimension: maxOutputPixelSize
        ) else {
            logger.error("Invalid crop output size: \(cropSize.width)x\(cropSize.height)")
            return nil
        }

        // 変換なし・矩形・等倍で画像内に収まる場合は再サンプリングせずに切り出す
        // サムネイルでは部分画像が元の大きなバッファを保持しないよう必ず独立して描画する。
        if maxOutputPixelSize == nil, cropRect.shape == .rectangle, !cropRect.hasImageTransform,
           let cropped = croppedWithoutResampling(image, cropRect: cropRect) {
            return cropped
        }

        guard let context = makeBitmapContext(
            width: outputWidth, height: outputHeight, preferredColorSpace: image.colorSpace, allocateBitmap: allocateBitmap
        ) else {
            logger.error("CGContext creation failed for \(outputWidth)x\(outputHeight)")
            return nil
        }

        // 画像外・形状外は透明のまま残す
        let outputRect = CGRect(x: 0, y: 0, width: outputWidth, height: outputHeight)
        context.clear(outputRect)
        context.interpolationQuality = .high
        // 論理的な枠全体を整数画素へ写し、短辺が 1px でも長辺の両端を残す。
        context.scaleBy(x: CGFloat(outputWidth) / cropSize.width, y: CGFloat(outputHeight) / cropSize.height)
        if cropRect.shape != .rectangle {
            context.addPath(
                CropGeometry.shapePath(cropRect.shape, in: CGRect(origin: .zero, size: cropSize), radii: cropRect.cornerRadii)
            )
            context.clip()
        }

        let imageRect = CropGeometry.outputImageRect(for: cropRect, effectiveSize: effectiveSize)
        context.concatenate(
            CropGeometry.imageTransform(for: cropRect, sourceSize: sourceSize, imageRect: imageRect)
        )
        context.draw(image, in: CGRect(origin: .zero, size: sourceSize))
        return context.makeImage()
    }

    /// 8bit・premultiplied RGBA のビットマップコンテキストを生成する
    /// 色空間は RGB なら元画像のもの（広色域を保つ）、それ以外や生成に失敗した場合は sRGB を使う
    static func makeBitmapContext(
        width: Int, height: Int, preferredColorSpace: CGColorSpace? = nil,
        allocateBitmap: BitmapAllocator = allocateContext
    ) -> CGContext? {
        if let preferredColorSpace, preferredColorSpace.model == .rgb,
           let context = allocateBitmap(width, height, preferredColorSpace) {
            return context
        }
        // メモリ不足のときに同じ色空間・同じサイズの確保を繰り返さない。
        guard let fallback = CGColorSpace(name: CGColorSpace.sRGB), fallback != preferredColorSpace else { return nil }
        return allocateBitmap(width, height, fallback)
    }

    private static func allocateContext(width: Int, height: Int, colorSpace: CGColorSpace) -> CGContext? {
        CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: bitsPerComponent, bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    // MARK: - Private

    /// 変換を伴わない切り出し。クロップ領域が画像内に完全に収まる場合のみ結果を返す
    private static func croppedWithoutResampling(_ image: CGImage, cropRect: CropRect) -> CGImage? {
        let imageWidth = CGFloat(image.width)
        let imageHeight = CGFloat(image.height)
        let cropX = CropGeometry.snappedToPixel(cropRect.x * imageWidth)
        let cropY = CropGeometry.snappedToPixel(cropRect.y * imageHeight)
        let cropW = CropGeometry.snappedToPixel(cropRect.width * imageWidth)
        let cropH = CropGeometry.snappedToPixel(cropRect.height * imageHeight)
        // CoreGraphics は小数境界を外側へ広げるため、無補間の経路は整数画素だけに使う。
        guard cropX.rounded() == cropX, cropY.rounded() == cropY,
              cropW.rounded() == cropW, cropH.rounded() == cropH,
              cropX >= 0, cropY >= 0,
              CropGeometry.snappedToPixel(cropX + cropW) <= imageWidth,
              CropGeometry.snappedToPixel(cropY + cropH) <= imageHeight else {
            return nil
        }
        // Y軸反転（CropRectはbottom-up、CGImageはtop-down）
        return image.cropping(to: CGRect(
            x: cropX, y: imageHeight - cropY - cropH, width: cropW, height: cropH
        ))
    }
}
