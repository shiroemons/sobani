import Cocoa
import CoreImage
import CoreImage.CIFilterBuiltins
import os.log
import Vision

// MARK: - Background Removal Error

enum BackgroundRemovalError: LocalizedError, Equatable, CaseIterable, Sendable {
    case cgImageConversionFailed
    case noForegroundDetected
    case maskGenerationFailed
    case filterOutputFailed
    case finalImageConversionFailed
    case cancelled

    var errorDescription: String? {
        switch self {
        case .cgImageConversionFailed:
            return L("background_removal.error.conversion_failed")
        case .noForegroundDetected:
            return L("background_removal.error.no_foreground")
        case .maskGenerationFailed:
            return L("background_removal.error.mask_failed")
        case .filterOutputFailed:
            return L("background_removal.error.filter_failed")
        case .finalImageConversionFailed:
            return L("background_removal.error.final_conversion_failed")
        case .cancelled:
            return CocoaError(.userCancelled).localizedDescription
        }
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

protocol ForegroundMaskObservation {
    var allInstances: IndexSet { get }
    func generateScaledMaskForImage(forInstances instances: IndexSet, from requestHandler: VNImageRequestHandler) throws -> CVPixelBuffer
}

extension VNInstanceMaskObservation: ForegroundMaskObservation {}

final class BackgroundRemovalManager: @unchecked Sendable {
    @MainActor final class Request {
        private var source: NSImage?
        fileprivate let progress = Progress(totalUnitCount: 1)

        fileprivate init(_ image: NSImage) { source = image }

        func cancel() {
            progress.cancel()
            source = nil
        }

        fileprivate func takeInput() -> (CGImage, CGSize)? {
            defer { source = nil }
            guard let source, let cgImage = CropImageSource.extractCGImage(from: source) else { return nil }
            return (cgImage, source.size)
        }
    }

    static let shared = BackgroundRemovalManager()

    private let logger = Logger(category: "BackgroundRemovalManager")

    private let processingQueue = DispatchQueue(
        label: "\(AppConstants.loggerSubsystem).backgroundRemoval",
        qos: .userInitiated, autoreleaseFrequency: .workItem
    )

    private let ciContext: CIContext
    private let generateMask: @Sendable (CGImage, Progress) throws -> CIImage

    init(
        ciContext: CIContext = CIContext(options: [.cacheIntermediates: false]),
        generateMask: @escaping @Sendable (CGImage, Progress) throws -> CIImage = BackgroundRemovalManager.generateForegroundMask
    ) {
        self.ciContext = ciContext
        self.generateMask = generateMask
    }

    @MainActor @discardableResult
    func removeBackground(
        from image: NSImage,
        completion: @MainActor @Sendable @escaping (Result<BackgroundRemovalResult, BackgroundRemovalError>) -> Void
    ) -> Request {
        let request = Request(image)
        let progress = request.progress
        processingQueue.async { [self] in
            // 直列キューで順番が来た画像だけを展開する。AppKit の画像参照はメインスレッドで取り出す。
            let input = DispatchQueue.main.sync { autoreleasepool { request.takeInput() } }
            do {
                guard !progress.isCancelled else { throw BackgroundRemovalError.cancelled }
                guard let (source, size) = input else { throw BackgroundRemovalError.cgImageConversionFailed }
                let (output, pngData) = try performRemoval(from: source, progress: progress)
                DispatchQueue.main.async {
                    guard !progress.isCancelled else { return completion(.failure(.cancelled)) }
                    completion(.success(BackgroundRemovalResult(image: NSImage(cgImage: output, size: size), pngData: pngData)))
                }
            } catch let error as BackgroundRemovalError {
                if error != .cancelled { logger.error("Background removal failed: \(String(describing: error))") }
                DispatchQueue.main.async { completion(.failure(progress.isCancelled ? .cancelled : error)) }
            } catch {
                logger.error("Unexpected error: \(String(describing: error))")
                DispatchQueue.main.async { completion(.failure(progress.isCancelled ? .cancelled : .maskGenerationFailed)) }
            }
        }
        return request
    }

    private func performRemoval(from cgImage: CGImage, progress: Progress) throws -> (CGImage, Data) {
        let maskCIImage = try generateMask(cgImage, progress)
        guard !progress.isCancelled else { throw BackgroundRemovalError.cancelled }
        let inputCIImage = CIImage(cgImage: cgImage)

        let filter = CIFilter.blendWithMask()
        filter.inputImage = inputCIImage
        filter.maskImage = maskCIImage
        filter.backgroundImage = CIImage.empty()

        return try render(filter.outputImage, extent: inputCIImage.extent, progress: progress)
    }

    func render(_ output: CIImage?, extent: CGRect, progress: Progress) throws -> (CGImage, Data) {
        guard let output else { throw BackgroundRemovalError.filterOutputFailed }
        guard let outputCGImage = ciContext.createCGImage(output, from: extent) else {
            throw BackgroundRemovalError.finalImageConversionFailed
        }
        guard !progress.isCancelled else { throw BackgroundRemovalError.cancelled }
        guard let pngData = ImageManager.pngData(from: outputCGImage) else {
            throw BackgroundRemovalError.finalImageConversionFailed
        }

        return (outputCGImage, pngData)
    }

    private static func generateForegroundMask(from cgImage: CGImage, progress: Progress) throws -> CIImage {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        guard !progress.isCancelled else { throw BackgroundRemovalError.cancelled }

        return try scaledForegroundMask(from: request.results?.first, handler: handler)
    }

    static func scaledForegroundMask(from observation: (any ForegroundMaskObservation)?, handler: VNImageRequestHandler) throws -> CIImage {
        guard let observation else { throw BackgroundRemovalError.noForegroundDetected }
        let instances = observation.allInstances
        guard !instances.isEmpty else {
            throw BackgroundRemovalError.noForegroundDetected
        }

        do {
            let mask = try observation.generateScaledMaskForImage(forInstances: instances, from: handler)
            return CIImage(cvPixelBuffer: mask)
        } catch {
            throw BackgroundRemovalError.maskGenerationFailed
        }
    }
}
