import Foundation
import ImageKidInference

/// Downloads the Best Quality Core ML models on demand from R2
/// (models-data.hakobs.com) and caches them in Application Support, so they don't
/// bloat the app binary. The files, their pinned checksums and the verified
/// download are `HostedModel` / `HostedModelInstaller`, shared with the Mac app.
@MainActor
final class ModelDownloader: ObservableObject {
    enum Model: String, CaseIterable, Identifiable {
        case birefnet = "BiRefNet"
        case u2net = "U2Net"
        case realESRGAN = "RealESRGAN"
        case auraSR = "AuraSR"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .birefnet: "BiRefNet — best background"
            case .u2net: "U²-Net — background"
            case .realESRGAN: "Real-ESRGAN — 4× upscale"
            case .auraSR: "AuraSR — best quality"
            }
        }

        var approxSize: String {
            switch self {
            case .birefnet: "179 MB"
            case .u2net: "88 MB"
            case .realESRGAN: "33 MB"
            case .auraSR: "196 MB"
            }
        }

        var hosted: HostedModel {
            switch self {
            case .birefnet: .birefnet
            case .u2net: .u2net
            case .realESRGAN: .realESRGAN
            case .auraSR: .auraSR
            }
        }
    }

    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case ready
        case failed(String)
    }

    /// Called after any state change so an owner (InferenceModel) can re-publish.
    var onChange: (() -> Void)?

    @Published private(set) var states: [Model: State] = [:] {
        didSet { onChange?() }
    }

    private var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Models", isDirectory: true)
    }

    func localPackageURL(for model: Model) -> URL {
        modelsDirectory.appendingPathComponent("\(model.rawValue).mlpackage", isDirectory: true)
    }

    /// A model is usable once all of its files are on disk (they are checked before
    /// they land).
    func isDownloaded(_ model: Model) -> Bool {
        model.hosted.isInstalled(at: localPackageURL(for: model))
    }

    func state(_ model: Model) -> State {
        if let state = states[model] { return state }
        return isDownloaded(model) ? .ready : .notDownloaded
    }

    func download(_ model: Model) {
        if case .downloading = state(model) { return }
        states[model] = .downloading(0)

        Task {
            do {
                // Verified into a staging folder and swapped in whole: a failed or
                // tampered download installs nothing and keeps any previous copy.
                try await HostedModelInstaller.install(
                    model.hosted,
                    at: localPackageURL(for: model),
                    progress: { fraction in
                        Task { @MainActor in
                            if case .downloading = self.states[model] { self.states[model] = .downloading(fraction) }
                        }
                    }
                )
                states[model] = .ready
            } catch {
                states[model] = .failed(error.localizedDescription)
            }
        }
    }

    func remove(_ model: Model) {
        try? FileManager.default.removeItem(at: localPackageURL(for: model))
        // PackageModelProvider caches the compiled model next to the package.
        try? FileManager.default.removeItem(at: HostedModel.compiledModelURL(forPackage: localPackageURL(for: model)))
        states[model] = .notDownloaded
    }
}
