import AppKit
import CoreML
import ImageKidInference

enum BackgroundRemovalService {
    /// Best Quality is the downloadable Core ML BiRefNet model (no Python runtime).
    static var isBestQualityRuntimeAvailable: Bool {
        CoreMLModel.birefnet.isDownloaded
    }

    /// The engine to actually run: the preference, downgraded to Built-in
    /// while the Best Quality model is not on disk (it may still be
    /// downloading after a Best Quality offer). A cutout never dead-ends on a
    /// missing model — it just uses the engine that is there.
    static var effectiveEngine: BackgroundRemovalEngine {
        let preferred = BackgroundRemovalEngine(
            rawValue: UserDefaults.standard.string(forKey: "backgroundRemovalEngine")
                ?? BackgroundRemovalEngine.builtIn.rawValue
        ) ?? .builtIn
        return preferred == .bestQuality && !isBestQualityRuntimeAvailable ? .builtIn : preferred
    }

    static func removeBackground(from source: CGImage, engine: BackgroundRemovalEngine) async throws -> CGImage {
        switch engine {
        case .builtIn:
            return try await removeWithVision(from: source)
        case .bestQuality:
            return try await removeWithCoreML(from: source)
        }
    }

    /// The shared Vision remover, which refines Vision's 512 px mask onto the
    /// photo's own edges — the same built-in engine Cutout and the CLI use.
    private static func removeWithVision(from source: CGImage) async throws -> CGImage {
        do {
            return try await VisionBackgroundRemover().removeBackground(from: source, progress: nil)
        } catch InferenceError.noForegroundFound {
            throw BackgroundRemovalError.noForegroundFound
        }
    }

    /// BiRefNet must run in fp32 on the CPU (fp16 on the ANE/GPU overflows on its
    /// Swin backbone and produces NaNs). Matches the iOS configuration.
    private static func removeWithCoreML(from source: CGImage) async throws -> CGImage {
        guard CoreMLModel.birefnet.isDownloaded else {
            throw BackgroundRemovalError.bestQualityModelMissing
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .cpuOnly
        let provider = PackageModelProvider(
            packageURL: CoreMLModel.birefnet.localPackageURL,
            configuration: configuration
        )
        let remover = CoreMLBackgroundRemover(modelProvider: provider)
        return try await remover.removeBackground(from: source, progress: nil)
    }
}

enum BackgroundRemovalError: LocalizedError {
    case noForegroundFound
    case bestQualityModelMissing
    case bestQualityRuntimeMissing
    case bestQualityFailed(String)

    var errorDescription: String? {
        switch self {
        case .noForegroundFound:
            "ImageKid could not find a clear foreground subject in this image."
        case .bestQualityModelMissing:
            "Turn on the Best Quality add-on in Settings before using this option."
        case .bestQualityRuntimeMissing:
            "Best Quality is not ready yet. Turn it on in Settings, then try again."
        case .bestQualityFailed(let message):
            "Best Quality got stuck while peeling the background: \(message)"
        }
    }
}
