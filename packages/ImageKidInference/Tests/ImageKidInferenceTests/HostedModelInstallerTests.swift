import CryptoKit
import Foundation
import XCTest
@testable import ImageKidInference

/// Model downloads install only when every file matches its pinned size and SHA-256.
final class HostedModelInstallerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("HostedModelTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testEveryHostedModelPinsThreeWellFormedFiles() {
        for model in HostedModel.allCases {
            XCTAssertEqual(model.files.map(\.remote), ["Manifest.json", "model.mlmodel", "weight.bin"], "\(model)")
            for file in model.files {
                XCTAssertGreaterThan(file.byteCount, 0)
                XCTAssertEqual(file.sha256.count, 64)
                XCTAssertTrue(file.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase }, "\(model) \(file.remote)")
            }
        }
    }

    func testSHA256MatchesAKnownVector() throws {
        let url = root.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: url)
        XCTAssertEqual(
            try HostedModelInstaller.sha256(of: url),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }

    func testVerifiedFilesInstallAsAPackageAndClearAnOldCompiledModel() async throws {
        let (files, server) = try fixture()
        let package = root.appendingPathComponent("Test.mlpackage")
        let compiled = HostedModel.compiledModelURL(forPackage: package)
        try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)

        try await HostedModelInstaller.install(
            files: files, from: remote, at: package, fetch: server.fetch, progress: { _ in }
        )

        for file in files {
            XCTAssertEqual(try Data(contentsOf: package.appendingPathComponent(file.local)), server.bodies[file.remote])
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: compiled.path), "a stale compiled model is removed")
        XCTAssertEqual(try stagingLeftovers(), [])
    }

    func testATamperedFileInstallsNothingAndKeepsThePreviousPackage() async throws {
        let (files, server) = try fixture(tamper: "weight.bin")
        let package = root.appendingPathComponent("Test.mlpackage")
        let previous = package.appendingPathComponent("Manifest.json")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: previous)

        do {
            try await HostedModelInstaller.install(
                files: files, from: remote, at: package, fetch: server.fetch, progress: { _ in }
            )
            XCTFail("a tampered file must not install")
        } catch let error as HostedModelInstallError {
            XCTAssertEqual(error, .checksumMismatch(file: "weight.bin"))
        }

        XCTAssertEqual(try Data(contentsOf: previous), Data("old".utf8), "the installed package is untouched")
        XCTAssertEqual(try stagingLeftovers(), [])
    }

    func testATruncatedFileIsRejectedBeforeHashing() async throws {
        let (files, server) = try fixture(truncate: "model.mlmodel")
        let package = root.appendingPathComponent("Test.mlpackage")

        do {
            try await HostedModelInstaller.install(
                files: files, from: remote, at: package, fetch: server.fetch, progress: { _ in }
            )
            XCTFail("a truncated file must not install")
        } catch let error as HostedModelInstallError {
            XCTAssertEqual(error, .unexpectedSize(file: "model.mlmodel"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
    }

    func testAServerErrorIsReported() async throws {
        let (files, server) = try fixture(status: 404)
        let package = root.appendingPathComponent("Test.mlpackage")

        do {
            try await HostedModelInstaller.install(
                files: files, from: remote, at: package, fetch: server.fetch, progress: { _ in }
            )
            XCTFail("a 404 must not install")
        } catch let error as HostedModelInstallError {
            XCTAssertEqual(error, .badServerResponse(file: "Manifest.json", status: 404))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: package.path))
    }

    // MARK: - Fixture

    private func remote(_ file: HostedModel.File) -> URL {
        URL(string: "https://models.test/Test/\(file.remote)")!
    }

    /// Three small files with their real hashes pinned, served from temp copies.
    /// `tamper` flips one byte of a served file; `truncate` serves it one byte short.
    private func fixture(
        tamper: String? = nil,
        truncate: String? = nil,
        status: Int = 200
    ) throws -> ([HostedModel.File], FakeServer) {
        let bodies: [String: Data] = [
            "Manifest.json": Data(#"{"fileFormatVersion":"1.0.0"}"#.utf8),
            "model.mlmodel": Data((0..<2_000).map { UInt8($0 % 251) }),
            "weight.bin": Data((0..<50_000).map { UInt8(($0 * 7) % 256) })
        ]
        let locals = [
            "Manifest.json": "Manifest.json",
            "model.mlmodel": "Data/com.apple.CoreML/model.mlmodel",
            "weight.bin": "Data/com.apple.CoreML/weights/weight.bin"
        ]
        let files = ["Manifest.json", "model.mlmodel", "weight.bin"].map { name in
            HostedModel.File(
                remote: name,
                local: locals[name]!,
                byteCount: Int64(bodies[name]!.count),
                sha256: SHA256.hash(data: bodies[name]!).map { String(format: "%02x", $0) }.joined()
            )
        }
        var served = bodies
        if let tamper, var data = served[tamper] {
            data[data.count / 2] ^= 0xFF
            served[tamper] = data
        }
        if let truncate, let data = served[truncate] {
            served[truncate] = data.dropLast()
        }
        return (files, FakeServer(directory: root, bodies: bodies, served: served, status: status))
    }

    private func stagingLeftovers() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".download") }
    }
}

/// Serves fixture bodies the way `URLSession.download(from:)` does: a temporary file
/// plus an HTTP response.
private struct FakeServer: Sendable {
    let directory: URL
    let bodies: [String: Data]
    let served: [String: Data]
    let status: Int

    var fetch: HostedModelInstaller.Fetch {
        { [directory, served, status] url in
            let temporary = directory.appendingPathComponent("fetch-\(UUID().uuidString)")
            try served[url.lastPathComponent, default: Data()].write(to: temporary)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (temporary, response)
        }
    }
}
