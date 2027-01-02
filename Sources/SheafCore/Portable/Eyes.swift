#if PORTABLE
import Foundation
#if os(Windows)
import WinSDK
#endif

/// Reads the words in pictures by asking the window's program, which asks Windows. It is started once with the word "--eyes" and then takes
/// one path a line and answers with one line of JSON: a text. Nothing leaves the computer.
final class Eyes: @unchecked Sendable {
    private let program: String, lock = NSLock()
    private var process: Process?, toIt: FileHandle?, fromIt: FileHandle?, rest = Data()
    init(program: String) { self.program = program }

    private func start() -> Bool {
        if let process, process.isRunning { return true }
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: program); p.arguments = ["--eyes"]
        p.standardInput = i; p.standardOutput = o
        guard (try? p.run()) != nil else { return false }
        process = p; toIt = i.fileHandleForWriting; fromIt = o.fileHandleForReading; rest = Data()
        return true
    }
    func read(_ path: String) -> String? { ask(path)?["text"] as? String }
    func words(_ path: String) -> String? { ask("\twords\t" + path)?["text"] as? String }
    func picture(_ path: String, _ side: Int) -> Data? { (ask("\t\(side)\t" + path)?["picture"] as? String).flatMap { Data(base64Encoded: $0) } }
    func points(_ path: String) -> Data? { (ask("\tpoints\t" + path)?["picture"] as? String).flatMap { Data(base64Encoded: $0) } }
    private func ask(_ path: String) -> [String: Any]? {
        lock.lock(); defer { lock.unlock() }
        guard !path.contains(where: { $0.isNewline }), start(), let toIt, let fromIt else { return nil }
        guard (try? toIt.write(contentsOf: Data((path + "\n").utf8))) != nil else { process = nil; return nil }
        while true {
            if let end = rest.firstIndex(of: 10) {
                let line = Data(rest[rest.startIndex..<end])
                rest = Data(rest[rest.index(after: end)...])
                return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
            }
            let more = fromIt.availableData
            guard !more.isEmpty else { process = nil; return nil }          // it has ended
            rest.append(more)
        }
    }
    /// A drawn page goes by way of a picture file that is gone right after.
    func read(pixels: UnsafeRawPointer, width: Int, height: Int, step: Int) -> String? {
        var d = Data()
        func put(_ v: Int, _ n: Int) { var x = UInt32(truncatingIfNeeded: v); for _ in 0..<n { d.append(UInt8(x & 255)); x >>= 8 } }
        let size = width * 4 * height
        d.append(contentsOf: [0x42, 0x4D]); put(54 + size, 4); put(0, 4); put(54, 4)
        put(40, 4); put(width, 4); put(-height, 4); put(1, 2); put(32, 2); put(0, 4); put(size, 4); put(2835, 4); put(2835, 4); put(0, 4); put(0, 4)
        for y in 0..<height { d.append(pixels.advanced(by: y * step).assumingMemoryBound(to: UInt8.self), count: width * 4) }
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("sheaf-page-\(UUID().uuidString).bmp")
        guard (try? d.write(to: u)) != nil else { return nil }
        defer { try? FileManager.default.removeItem(at: u) }
        return read(u.path)
    }
}

/// Lets Sheaf read pictures with the program named in SHEAF_EYES, when there is one.
public func openEyes() {
    guard let p = ProcessInfo.processInfo.environment["SHEAF_EYES"], !p.isEmpty, FileManager.default.fileExists(atPath: p) else { return }
    let pairs = PairsOfEyes(program: p, ProcessInfo.processInfo.environment["SHEAF_EYES_MANY"].flatMap(Int.init) ?? Indexer.readers)
    func words(_ t: String?) -> String? { t.flatMap { $0.isEmpty ? nil : $0 } }
    PlainPictures.reader = { path in words(pairs.with { $0.read(path) }) }
    PlainPictures.pageReader = { a, b, c, d in words(pairs.with { $0.read(pixels: a, width: b, height: c, step: d) }) }
    PlainPictures.documentReader = { path in words(pairs.with { $0.words(path) }) }
    PlainPictures.points = { path in pairs.with { $0.points(path) } }
    PlainPictures.shrinker = { path, side in pairs.with { $0.picture(path, side) }.flatMap { $0.isEmpty ? nil : $0 } }
}

/// Several pictures are read at once, each by a program of its own, which is only started when the others are busy.
final class PairsOfEyes: @unchecked Sendable {
    private let lock = NSLock(), turn: DispatchSemaphore, program: String
    private var idle: [Eyes] = []
    init(program: String, _ most: Int) { self.program = program; turn = DispatchSemaphore(value: most) }
    func with<T>(_ work: (Eyes) -> T) -> T {
        turn.wait()
        let e = lock.withLock { idle.popLast() } ?? Eyes(program: program)
        defer { lock.withLock { idle.append(e) }; turn.signal() }
        return work(e)
    }
}
#endif

#if PORTABLE
/// Windows 11 keeps programs without a window on the slow cores, at a low speed. The core has none, yet someone waits for it.
public enum FullSpeed {
    public static func on() {
        #if os(Windows)
        var how = PROCESS_POWER_THROTTLING_STATE()
        how.Version = 1; how.ControlMask = 1; how.StateMask = 0        // the speed is ours to say, and it is not to be held back
        _ = SetProcessInformation(GetCurrentProcess(), ProcessPowerThrottling, &how, DWORD(MemoryLayout<PROCESS_POWER_THROTTLING_STATE>.size))
        #endif
    }
}
#endif
