import Foundation
import CryptoKit

/// Installs Ollama inside Sheaf's own folder, only when the person chooses "Install Ollama".
///
/// This is the one place Sheaf talks to the internet. It downloads the official command-line build
/// from Ollama's GitHub release page, checks it against the SHA-256 checksum published beside it and against Ollama's Apple developer signature,
/// unpacks it into Application Support/Sheaf/ollama, and confirms it starts. Nothing about the person
/// or their files is sent. The checksum comes from the same release as the file, so it catches a
/// damaged or incomplete download; the developer-signature check is what shows the file is Ollama's.
final class OllamaInstaller: NSObject, URLSessionDownloadDelegate {
    struct Failure: LocalizedError { let message: String; var errorDescription: String? { message } }

    static let releases = "https://github.com/ollama/ollama/releases"
    static let ollamaTeamID = "3MU9H2V9Y9"   // Infra Technologies, Inc (Ollama)
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sheaf/ollama", isDirectory: true)
    }
    /// Where the installed binary lives once `install` has succeeded.
    static var binary: String { folder.appendingPathComponent("current/ollama").path }

    private var continuation: CheckedContinuation<URL, Error>?
    private var onFraction: ((Double) -> Void)?

    /// Returns the version that was installed, for example "v0.40.16".
    func install(progress: @escaping (String, Double?) -> Void) async throws -> String {
        progress("Finding the latest version", nil)
        var head = URLRequest(url: URL(string: Self.releases + "/latest")!)
        head.httpMethod = "HEAD"
        head.timeoutInterval = 30
        let (_, resp) = try await URLSession.shared.data(for: head)
        guard let tag = resp.url?.lastPathComponent,
              tag.range(of: #"^v\d+\.\d+\.\d+$"#, options: .regularExpression) != nil
        else { throw Failure(message: "Could not work out the latest Ollama version. Check your connection, or install Ollama from ollama.com.") }

        progress("Reading the published checksum", nil)
        let base = Self.releases + "/download/\(tag)/"
        let (sumData, sumResp) = try await URLSession.shared.data(from: URL(string: base + "sha256sum.txt")!)
        guard (sumResp as? HTTPURLResponse)?.statusCode == 200,
              let sums = String(data: sumData, encoding: .utf8),
              let line = sums.split(separator: "\n").first(where: { $0.hasSuffix("ollama-darwin.tgz") }),
              let expected = line.split(separator: " ").first.map(String.init), expected.count == 64
        else { throw Failure(message: "Ollama \(tag) has no published checksum for macOS, so Sheaf did not install it.") }

        progress("Downloading Ollama \(tag) (about 185 MB)", 0)
        let archive = try await download(URL(string: base + "ollama-darwin.tgz")!) { f in
            progress("Downloading Ollama \(tag) (about 185 MB)", f)
        }
        defer { try? FileManager.default.removeItem(at: archive) }

        progress("Checking the download", nil)
        let actual = try await Task.detached { try Self.sha256(of: archive) }.value
        guard actual == expected.lowercased() else {
            throw Failure(message: "The download did not match Ollama's published checksum, so Sheaf deleted it. Try again, or install Ollama from ollama.com.")
        }

        progress("Unpacking", nil)
        let fm = FileManager.default
        let staging = Self.folder.appendingPathComponent("incoming-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        try await Task.detached {
            try Self.run("/usr/bin/tar", ["-xzf", archive.path, "-C", staging.path])
            try? Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", staging.path])
        }.value
        let bin = staging.appendingPathComponent("ollama")
        guard fm.fileExists(atPath: bin.path) else { throw Failure(message: "The Ollama download did not contain the program, so nothing was installed.") }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)

        progress("Checking who signed it", nil)
        // Ollama's own Apple Developer ID. This is what proves the file is from Ollama, beyond the checksum.
        let requirement = #"anchor apple generic and certificate leaf[subject.OU] = "\#(Self.ollamaTeamID)""#
        do { try await Task.detached { try Self.run("/usr/bin/codesign", ["--verify", "--strict", "-R=" + requirement, bin.path]) }.value }
        catch { throw Failure(message: "The download was not signed by Ollama's developer ID, so Sheaf did not install it. Install Ollama from ollama.com instead.") }

        progress("Making sure it starts", nil)
        do { try await Task.detached { try Self.run(bin.path, ["--version"], timeout: 20) }.value }
        catch { throw Failure(message: "The downloaded Ollama would not start on this Mac, so Sheaf did not keep it. Install it from ollama.com instead.") }

        let current = Self.folder.appendingPathComponent("current", isDirectory: true)
        if fm.fileExists(atPath: current.path) { try fm.removeItem(at: current) }
        try fm.moveItem(at: staging, to: current)
        return tag
    }

    // MARK: pieces

    private func download(_ url: URL, fraction: @escaping (Double) -> Void) async throws -> URL {
        onFraction = fraction
        return try await withCheckedThrowingContinuation { c in
            continuation = c
            let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
            session.downloadTask(with: url).resume()
        }
    }

    static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Runs a fixed program with fixed arguments. Nothing here comes from a model or from file contents.
    @discardableResult
    static func run(_ path: String, _ args: [String], timeout: TimeInterval = 120) throws -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        p.waitUntilExit()
        killer.cancel()
        guard p.terminationStatus == 0 else { throw Failure(message: "\((path as NSString).lastPathComponent) exited with status \(p.terminationStatus)") }
        return p.terminationStatus
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
        if total > 0 { onFraction?(Double(written) / Double(total)) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        defer { session.finishTasksAndInvalidate() }
        guard let c = continuation else { return }
        continuation = nil
        if let code = (downloadTask.response as? HTTPURLResponse)?.statusCode, code != 200 {
            c.resume(throwing: Failure(message: "The download failed (HTTP \(code)). Try again, or install Ollama from ollama.com."))
            return
        }
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("sheaf-ollama-\(UUID().uuidString).tgz")
        do { try FileManager.default.moveItem(at: location, to: dest); c.resume(returning: dest) }
        catch { c.resume(throwing: error) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        defer { session.finishTasksAndInvalidate() }
        guard let error, let c = continuation else { return }
        continuation = nil
        c.resume(throwing: Failure(message: "The download stopped: \(error.localizedDescription). Check your connection and try again."))
    }
}
