import Foundation

/// Where the time goes while files are read, for the benchmarks: started with SHEAF_TIMES=1, and otherwise nothing is counted.
public enum Stage {
    static let on = ProcessInfo.processInfo.environment["SHEAF_TIMES"] == "1"
    private static let lock = NSLock()
    private static var spent: [String: (ms: Double, times: Int)] = [:]

    static func time<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        guard on else { return try work() }
        let t = DispatchTime.now().uptimeNanoseconds
        defer { add(name, Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6) }
        return try work()
    }
    static func add(_ name: String, _ ms: Double) {
        guard on else { return }
        lock.lock(); defer { lock.unlock() }
        let was = spent[name] ?? (0, 0)
        spent[name] = (was.ms + ms, was.times + 1)
    }
    /// One line for each kind of work: its time over all threads, and how often it was done.
    public static var report: [String] {
        lock.lock(); defer { lock.unlock() }
        return spent.sorted { $0.value.ms > $1.value.ms }.map { "STAGE | \($0.key) | \(Int($0.value.ms)) ms | \($0.value.times)" }
    }
}
