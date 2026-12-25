import CryptoKit
import Foundation

/// The optional Core ML models on the ImageKid model server, each a single-model
/// `.mlpackage` served as its three files under `v1/<Name>/…`.
///
/// Every file's size and SHA-256 is pinned here, in the app, so a truncated,
/// corrupted or swapped download is rejected before anything is installed —
/// the server is trusted to deliver bytes, not to vouch for them.
public enum HostedModel: String, CaseIterable, Sendable {
    case birefnet = "BiRefNet"
    case u2net = "U2Net"
    case realESRGAN = "RealESRGAN"
    case auraSR = "AuraSR"

    /// Public R2 custom domain.
    public static let baseURL = URL(string: "https://models-data.hakobs.com/v1")!

    public struct File: Sendable {
        /// Name on the server, under `v1/<Name>/`.
        public let remote: String
        /// Path inside the installed `.mlpackage`.
        public let local: String
        public let byteCount: Int64
        /// Lowercase hex SHA-256 of the file's bytes.
        public let sha256: String
    }

    public var files: [File] {
        switch self {
        case .birefnet:
            return Self.package(
                manifest: (617, "a168fda5a7f125bc93b53c8b517c9cdd0aa06c294ce17e12c6079c22e21f0461"),
                model: (2_504_629, "c56203e7be68bf7da11fac0b2574fec0797201c4ea30b1e90aa7313f8963b632"),
                weights: (179_366_016, "d174703e35394dacaf370795d18fb808fc61da4ad0f07cb1a1ad15037f2842b5")
            )
        case .u2net:
            return Self.package(
                manifest: (617, "9abe3c88c1b604ce7e2d84b561507447266a9b934181af76b7fcdfb5cd4eba96"),
                model: (251_775, "30e27873686349dc1d75f13cd4a0def5fb0c14aadda75b6144bdf15fad88d43d"),
                weights: (87_977_280, "4b187c8de019f35be43e828f5920ae3aaca2490b1271a8f0bc1d18bbcd0728fd")
            )
        case .realESRGAN:
            return Self.package(
                manifest: (617, "17ff77725a186d4aec6d58c90c0cf935e96064410acda43d4be16ed66d62d6cb"),
                model: (656_392, "ac1929236f399038d02963691a556c170d78afc0b6ae2a60546e95ea5734b059"),
                weights: (33_440_896, "b0771b2a3874414cc1bc409300447a3398f8096fd92515b27f348d1137c6db3e")
            )
        case .auraSR:
            return Self.package(
                manifest: (617, "db2345de9e31dd3d280a8845ccd73ecdf38f23a5879abd52acfa012b9f04f6d5"),
                model: (368_580, "b238495d2906ae751476fab20d0ff1d54884a7cf018a8829080de25dfc1b4a8a"),
                weights: (205_209_472, "dc1e49ec7faf00b1cb469ccf92056116b995167d4e3f45c2cbe7bab31af3515e")
            )
        }
    }

    /// Where a file lives on the server.
    public func remoteURL(for file: File) -> URL {
        Self.baseURL.appendingPathComponent(rawValue).appendingPathComponent(file.remote)
    }

    /// Whether every file of the package is present at `packageURL`. A cheap
    /// filesystem check (installs are verified before they land), safe from any thread.
    public func isInstalled(at packageURL: URL) -> Bool {
        files.allSatisfy {
            FileManager.default.fileExists(atPath: packageURL.appendingPathComponent($0.local).path)
        }
    }

    /// The compiled model `PackageModelProvider` caches next to the package.
    public static func compiledModelURL(forPackage packageURL: URL) -> URL {
        packageURL.deletingPathExtension().appendingPathExtension("mlmodelc")
    }

    private static func package(
        manifest: (Int64, String),
        model: (Int64, String),
        weights: (Int64, String)
    ) -> [File] {
        [
            File(remote: "Manifest.json", local: "Manifest.json", byteCount: manifest.0, sha256: manifest.1),
            File(remote: "model.mlmodel", local: "Data/com.apple.CoreML/model.mlmodel", byteCount: model.0, sha256: model.1),
            File(remote: "weight.bin", local: "Data/com.apple.CoreML/weights/weight.bin", byteCount: weights.0, sha256: weights.1)
        ]
    }
}

public enum HostedModelInstallError: LocalizedError, Equatable {
    case badServerResponse(file: String, status: Int)
    case unexpectedSize(file: String)
    case checksumMismatch(file: String)

    public var errorDescription: String? {
        switch self {
        case .badServerResponse(let file, let status):
            return "The model server answered \(status) for \(file). Nothing was installed — try again later."
        case .unexpectedSize(let file), .checksumMismatch(let file):
            return "\(file) didn't match the model ImageKid expects, so nothing was installed. Try the download again."
        }
    }
}

/// Downloads a `HostedModel` into a staging folder beside its destination, checks
/// every file's size and SHA-256, and only then swaps the complete package into
/// place (clearing any compiled copy of an older one). A failed, truncated or
/// tampered download leaves the previous state untouched.
public enum HostedModelInstaller {
    /// Fetches one file to a temporary location; injectable for tests.
    public typealias Fetch = @Sendable (URL) async throws -> (URL, URLResponse)

    public static func install(
        _ model: HostedModel,
        at packageURL: URL,
        fetch: Fetch = { try await URLSession.shared.download(from: $0) },
        progress: @Sendable (Double) -> Void = { _ in }
    ) async throws {
        try await install(
            files: model.files,
            from: { model.remoteURL(for: $0) },
            at: packageURL,
            fetch: fetch,
            progress: progress
        )
    }

    /// `install(_:at:fetch:progress:)` for an explicit file list.
    static func install(
        files: [HostedModel.File],
        from remoteURL: (HostedModel.File) -> URL,
        at packageURL: URL,
        fetch: Fetch,
        progress: @Sendable (Double) -> Void
    ) async throws {
        let fileManager = FileManager.default
        let parent = packageURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let name = packageURL.deletingPathExtension().lastPathComponent
        let staging = parent.appendingPathComponent(".\(name)-\(UUID().uuidString).download", isDirectory: true)
        // Best-effort cleanup: after a successful install the staging folder is gone.
        defer { try? fileManager.removeItem(at: staging) }

        let total = files.reduce(Int64(0)) { $0 + $1.byteCount }
        var received: Int64 = 0
        for file in files {
            let (temporary, response) = try await fetch(remoteURL(file))
            defer { try? fileManager.removeItem(at: temporary) }
            if let http = response as? HTTPURLResponse, http.statusCode != 200 {
                throw HostedModelInstallError.badServerResponse(file: file.remote, status: http.statusCode)
            }
            try verify(temporary, against: file)

            let destination = staging.appendingPathComponent(file.local)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.moveItem(at: temporary, to: destination)
            received += file.byteCount
            progress(Double(received) / Double(max(total, 1)))
        }

        // Everything checked out: replace the installed package in one step.
        if fileManager.fileExists(atPath: packageURL.path) {
            try fileManager.removeItem(at: packageURL)
        }
        let compiled = HostedModel.compiledModelURL(forPackage: packageURL)
        if fileManager.fileExists(atPath: compiled.path) {
            try fileManager.removeItem(at: compiled)
        }
        try fileManager.moveItem(at: staging, to: packageURL)
    }

    /// Throws unless `url`'s size and SHA-256 are exactly `file`'s.
    static func verify(_ url: URL, against file: HostedModel.File) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
        guard size == file.byteCount else { throw HostedModelInstallError.unexpectedSize(file: file.remote) }
        guard try sha256(of: url) == file.sha256 else {
            throw HostedModelInstallError.checksumMismatch(file: file.remote)
        }
    }

    /// Lowercase hex SHA-256, read in chunks so a 200 MB file never sits in memory.
    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
