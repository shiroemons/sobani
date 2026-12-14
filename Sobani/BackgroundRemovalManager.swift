import Cocoa
import CoreImage
import os.log
import Vision

// MARK: - Background Removal Error

enum BackgroundRemovalError: LocalizedError, Equatable, CaseIterable, Sendable {
    case cgImageConversionFailed
    case noForegroundDetected
    case maskGenerationFailed
    case filterOutputFailed
    case finalImageConversionFailed

    private var localizationKey: String {
        switch self {
        case .cgImageConversionFailed:
            return "background_removal.error.conversion_failed"
        case .noForegroundDetected:
            return "background_removal.error.no_foreground"
        case .maskGenerationFailed:
            return "background_removal.error.mask_failed"
        case .filterOutputFailed:
            return "background_removal.error.filter_failed"
        case .finalImageConversionFailed:
            return "background_removal.error.final_conversion_failed"
        }
    }

    var errorDescription: String? {
        L(localizationKey)
    }
}

// MARK: - Background Removal Result

struct BackgroundRemovalResult: Sendable {
    let image: NSImage
    /// `image` の PNG データ。元画像の解像度のまま処理するため、登録時にメインスレッドで
    /// エンコードしないよう処理キューでエンコードしておく。
    let pngData: Data
}

// MARK: - Background Removal Manager

final class BackgroundRemovalManager: @unchecked Sendable {
    static let shared = BackgroundRemovalManager()

    private let logger = Logger(category: "BackgroundRemovalManager")

    private let processingQueue = DispatchQueue(
        label: "\(AppConstants.loggerSubsystem).backgroundRemoval",
        qos: .userInitiated
    )

    private let ciContext: CIContext

    /// テストDI用。プロダクションコードでは `shared` を使用すること。
    init(ciContext: CIContext = CIContext()) {
        self.ciContext = ciContext
    }

    @MainActor
    func removeBackground(
        from image: NSImage,
        completion: @Sendable @escaping (Result<BackgroundRemovalResult, BackgroundRemovalError>) -> Void
    ) {
        // NSImage はスレッドセーフでないため、メインスレッドで CGImage とサイズを抽出してから背景キューへ渡す
        guard let cgImage = DraggableImageView.extractCGImage(from: image) else {
            DispatchQueue.main.async { @Sendable in
                completion(.failure(.cgImageConversionFailed))
            }
            return
        }
        let imageSize = image.size
        processingQueue.async { @Sendable [weak self] in
            guard let self else {
                DispatchQueue.main.async { @Sendable in
                    completion(.failure(.maskGenerationFailed))
                }
                return
            }
            do {
                let (outputCGImage, pngData) = try self.performRemoval(from: cgImage)
                DispatchQueue.main.async { @Sendable in
                    let result = BackgroundRemovalResult(
                        image: NSImage(cgImage: outputCGImage, size: imageSize),
                        pngData: pngData
                    )
                    completion(.success(result))
                }
            } catch let error as BackgroundRemovalError {
                self.logger.error("Background removal failed: \(String(describing: error))")
                DispatchQueue.main.async { @Sendable in completion(.failure(error)) }
            } catch {
                self.logger.error("Unexpected error: \(String(describing: error))")
                DispatchQueue.main.async { @Sendable in
                    completion(.failure(.maskGenerationFailed))
                }
            }
        }
    }

    private func performRemoval(from cgImage: CGImage) throws -> (CGImage, Data) {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])

        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw BackgroundRemovalError.noForegroundDetected
        }

        let maskPixelBuffer: CVPixelBuffer
        do {
            maskPixelBuffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
        } catch {
            throw BackgroundRemovalError.maskGenerationFailed
        }

        let maskCIImage = CIImage(cvPixelBuffer: maskPixelBuffer)
        let inputCIImage = CIImage(cgImage: cgImage)

        guard let filter = CIFilter(name: "CIBlendWithMask") else {
            throw BackgroundRemovalError.filterOutputFailed
        }
        filter.setValue(inputCIImage, forKey: kCIInputImageKey)
        filter.setValue(maskCIImage, forKey: kCIInputMaskImageKey)
        filter.setValue(CIImage.empty(), forKey: kCIInputBackgroundImageKey)

        guard let outputCIImage = filter.outputImage else {
            throw BackgroundRemovalError.filterOutputFailed
        }

        guard let outputCGImage = ciContext.createCGImage(
            outputCIImage, from: inputCIImage.extent
        ), let pngData = ImageManager.pngData(from: outputCGImage) else {
            throw BackgroundRemovalError.finalImageConversionFailed
        }

        return (outputCGImage, pngData)
    }
}
