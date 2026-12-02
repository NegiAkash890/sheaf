import Foundation
#if canImport(CoreServices)
import CoreServices

/// Tells the app when anything changes under the watched folders, using the system's
/// file-event stream. It only observes: it never reads or changes files itself.
public final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private var paths: [String] = []
    private let onChange: () -> Void

    public init(onChange: @escaping () -> Void) { self.onChange = onChange }
    deinit { stop() }

    public func watch(_ newPaths: [String]) {
        let sorted = newPaths.sorted()
        guard sorted != paths else { return }
        stop()
        paths = sorted
        guard !sorted.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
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
