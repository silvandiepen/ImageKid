import Foundation
import ImageKidInference

/// The optional Core ML models ImageKid downloads on demand (never shipped in the
/// binary), cached in the shared ImageKid App Group when available. The files,
/// their pinned checksums and the download itself are `HostedModel` and
/// `HostedModelInstaller`, shared with the iOS app.
enum CoreMLModel: String, CaseIterable, Identifiable {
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

    static var modelsDirectory: URL {
        let fileManager = FileManager.default
        if let sharedContainer = fileManager.containerURL(forSecurityApplicationGroupIdentifier: "group.com.hakobs.imagekid") {
            return sharedContainer.appendingPathComponent("Models", isDirectory: true)
        }
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base
            .appendingPathComponent("ImageKid", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    var localPackageURL: URL {
        Self.modelsDirectory.appendingPathComponent("\(rawValue).mlpackage", isDirectory: true)
    }

    /// A model is usable once all of its files are on disk (they are checked before
    /// they land). Pure filesystem check, safe to call from any thread.
    var isDownloaded: Bool {
        hosted.isInstalled(at: localPackageURL)
    }
}

/// Downloads and manages the optional Core ML models, publishing progress for the
/// Settings UI.
@MainActor
final class ModelDownloader: ObservableObject {
    /// One downloader for the whole app: a download started from a Best
    /// Quality offer has to show its progress in Settings and in the Enhance
    /// sheet, and two instances would each see only their own work.
    static let shared = ModelDownloader()

    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case ready
        case failed(String)
    }

    @Published private(set) var states: [CoreMLModel: State] = [:]

    func state(_ model: CoreMLModel) -> State {
        if let state = states[model] { return state }
        return model.isDownloaded ? .ready : .notDownloaded
    }

    func download(_ model: CoreMLModel) {
        if case .downloading = state(model) { return }
        states[model] = .downloading(0)

        Task {
            do {
                // Verified into a staging folder and swapped in whole: a failed or
                // tampered download installs nothing and keeps any previous copy.
                try await HostedModelInstaller.install(
                    model.hosted,
                    at: model.localPackageURL,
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

    func remove(_ model: CoreMLModel) {
        try? FileManager.default.removeItem(at: model.localPackageURL)
        try? FileManager.default.removeItem(at: HostedModel.compiledModelURL(forPackage: model.localPackageURL))
        states[model] = .notDownloaded
    }
}
