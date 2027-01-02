import Foundation

/// Tells changes other apps made from the ones Sheaf made itself, and from what Finder writes for itself.
public struct OwnChanges {
    /// When, and whether something was there once Sheaf was done. Nil while it is still at it, and for folders.
    private var made: [String: (at: Date, there: Bool?)] = [:]
    private let keep: TimeInterval
    public init(keep: TimeInterval = 30) { self.keep = keep }

    /// Without "/private" in front and without a slash at the end, letters left as they are.
    static func short(_ path: String) -> String {
        let p = path.hasPrefix("/private/") ? String(path.dropFirst(8)) : path
        return p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
    }
    static func plain(_ path: String) -> String { short(path).precomposedStringWithCanonicalMapping }

    /// Sheaf is about to change these paths, or has just changed them (`done`). The folders they are in change with them.
    public mutating func add(_ paths: [String], done: Bool = false, at now: Date = Date(), there: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) {
        made = made.filter { now.timeIntervalSince($0.value.at) < keep }
        for p in paths where !p.isEmpty {
            let p = Self.plain(p)
            made[p] = (now, done ? there(p) : nil)
            made[(p as NSString).deletingLastPathComponent] = (now, nil)
        }
    }

    /// Whether any of these changes is one Sheaf should look at. Hidden files never are: they are not in the library.
    /// A path that is not as Sheaf left it is news again at once: a file put back in Finder right after Sheaf trashed it.
    public func newsIn(_ paths: [String], under roots: [String], at now: Date = Date(), there: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        !news(paths, under: roots, at: now, there: there).isEmpty
    }
    /// Those of these changes that Sheaf should look at.
    public func news(_ paths: [String], under roots: [String], at now: Date = Date(), there: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> [String] {
        let roots = roots.map(Self.plain)
        return paths.filter { path in
            let p = Self.plain(path)
            if let t = made[p], now.timeIntervalSince(t.at) < keep, t.there == nil || t.there == there(p) { return false }
            guard let root = roots.filter({ p == $0 || p.hasPrefix($0 + "/") }).max(by: { $0.count < $1.count }) else { return true }
            return !p.dropFirst(root.count).split(separator: "/").contains { $0.hasPrefix(".") }
        }
    }
}

#if canImport(CoreServices) && !PORTABLE
import CoreServices

/// Tells the app when anything changes under the watched folders, using the system's
/// file-event stream. It only observes: it never reads or changes files itself.
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private var paths: [String] = []
    private let onChange: ([String], Bool) -> Void

    /// `onChange` gets the paths that changed, and whether there may be more than those: the system says so when it lost count.
    public init(onChange: @escaping ([String], Bool) -> Void) { self.onChange = onChange }
    deinit { stop() }

    public func watch(_ newPaths: [String]) {
        let sorted = newPaths.sorted()
        guard sorted != paths else { return }
        stop()
        paths = sorted
        guard !sorted.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let list = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            let changed = (0..<count).map { String(cString: list[$0]) }
            let unsure = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped
                | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount | kFSEventStreamEventFlagUnmount)
            let whole = (0..<count).contains { flags[$0] & unsure != 0 }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange(changed, whole)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf)
        guard let s = FSEventStreamCreate(nil, callback, &context, sorted as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2, flags) else { return }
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
