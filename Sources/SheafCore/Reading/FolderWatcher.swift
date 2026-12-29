import Foundation

/// Tells changes other apps made from the ones Sheaf made itself, and from what Finder writes for itself.
public struct OwnChanges {
    private var made: [String: Date] = [:]
    private let keep: TimeInterval
    public init(keep: TimeInterval = 30) { self.keep = keep }

    static func plain(_ path: String) -> String {
        let p = path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path
        return (p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p).precomposedStringWithCanonicalMapping
    }

    /// Sheaf is about to change, or has just changed, these paths. The folders they are in change with them.
    public mutating func add(_ paths: [String], at now: Date = Date()) {
        made = made.filter { now.timeIntervalSince($0.value) < keep }
        for p in paths where !p.isEmpty {
            let p = Self.plain(p)
            made[p] = now
            made[(p as NSString).deletingLastPathComponent] = now
        }
    }

    /// Whether any of these changes is one Sheaf should look at. Hidden files never are: they are not in the library.
    public func newsIn(_ paths: [String], under roots: [String], at now: Date = Date()) -> Bool {
        let roots = roots.map(Self.plain)
        return paths.contains { path in
            let p = Self.plain(path)
            if let t = made[p], now.timeIntervalSince(t) < keep { return false }
            guard let root = roots.filter({ p == $0 || p.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return true }
            return !p.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
        }
    }
}

#if canImport(CoreServices)
import CoreServices

/// Tells the app when anything changes under the watched folders, using the system's
/// file-event stream. It only observes: it never reads or changes files itself.
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private var paths: [String] = []
    private let onChange: ([String]) -> Void

    /// `onChange` gets the paths that changed.
    public init(onChange: @escaping ([String]) -> Void) { self.onChange = onChange }
    deinit { stop() }

    public func watch(_ newPaths: [String]) {
        let sorted = newPaths.sorted()
        guard sorted != paths else { return }
        stop()
        paths = sorted
        guard !sorted.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let list = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            let changed = (0..<count).map { String(cString: list[$0]) }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange(changed)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf)
        guard let s = FSEventStreamCreate(nil, callback, &context, sorted as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 2.0, flags) else { return }
        FSEventStreamSetDispatchQueue(s, DispatchQueue.main)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
        stream = nil; paths = []
    }
}
#endif
