import Foundation
#if os(Windows)
import WinSDK
#endif

/// Which file it is, not only where it is. Written down when Sheaf moves one, so that Undo never takes another file that has come to
/// stand in the same place for it.
struct FileMark: Equatable {
    var number: UInt64          // the disk's own number for the file; a move on the same disk keeps it
    var born: Double            // seconds since 1970; a program that saves by putting a new file in place usually keeps it
    var size: Int64
    var changed: Double

    /// The mark of the ordinary file at a path. Nil for a folder, a link, or nothing.
    static func at(_ path: String) -> FileMark? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: path), a[.type] as? FileAttributeType == .typeRegular else { return nil }
        #if os(Windows)
        let number = WindowsRules.number(path)        // Swift's library gives only its lower half, which Windows hands out again
        #else
        let number = (a[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        #endif
        return FileMark(number: number, born: (a[.creationDate] as? Date)?.timeIntervalSince1970 ?? 0,
                        size: (a[.size] as? NSNumber)?.int64Value ?? -1, changed: (a[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
    }

    var text: String { "\(number) \(born) \(size) \(changed)" }
    init(number: UInt64, born: Double, size: Int64, changed: Double) { self.number = number; self.born = born; self.size = size; self.changed = changed }
    init?(text: String) {
        let p = text.split(separator: " ")
        guard p.count == 4, let n = UInt64(p[0]), let b = Double(p[1]), let s = Int64(p[2]), let c = Double(p[3]) else { return nil }
        self.init(number: n, born: b, size: s, changed: c)
    }

    /// How sure it is that a file with the mark `other` is this one. 2: the very file. 1: as good as: the same content and date (copied
    /// back from a backup), or saved anew by a program that kept the day it was made. 0: another file.
    /// Windows gives a file that takes the name of one gone less than 15 seconds ago the birth of that one, just so that files saved anew
    /// keep it. So there a new file counts as the old one saved anew for that long.
    func matches(_ other: FileMark) -> Int {
        let sameBirth = abs(born - other.born) < 0.000_01
        if number != 0, number == other.number, sameBirth { return 2 }
        if size == other.size, abs(changed - other.changed) < 0.01 { return 1 }
        // Files unpacked together share a birth on the full second, so only one with a fraction says anything.
        if sameBirth, born != 0, abs(born - born.rounded()) > 0.000_01 { return 1 }
        return 0
    }
    /// The same for what is at a path now. 0 when there is nothing.
    func matches(at path: String) -> Int { FileMark.at(path).map(matches) ?? 0 }
}

/// One copy of Sheaf moves files at a time, also when two are open on the same library. The system lets go of the lock when a program
/// ends, however it ends, so one that crashed never stands in the way.
#if os(Windows)
struct MoveLock {
    // Nobody else may open the file while this handle does. Windows closes it when the program ends.
    private let handle: HANDLE?
    init?(library: String, wait: Double) {
        guard !library.isEmpty, library != ":memory:" else { handle = nil; return }
        let until = Date().addingTimeInterval(wait)
        while true {
            let h = (library + ".moving").withCString(encodedAs: UTF16.self) { CreateFileW($0, DWORD(GENERIC_READ) | DWORD(GENERIC_WRITE), 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil) }
            if h != INVALID_HANDLE_VALUE { handle = h; return }
            // Any other trouble than somebody holding it is no reason to refuse.
            guard GetLastError() == DWORD(ERROR_SHARING_VIOLATION) else { handle = nil; return }
            guard Date() < until else { return nil }
            Sleep(20)
        }
    }
    func release() { if let handle { CloseHandle(handle) } }
}
#else
struct MoveLock {
    private let handle: Int32
    /// Nil when another one is moving files and did not finish in time.
    init?(library: String, wait: Double) {
        guard !library.isEmpty, library != ":memory:" else { handle = -1; return }
        let h = open(library + ".moving", O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        // A place where no lock can be made is no reason to refuse.
        guard h >= 0 else { handle = -1; return }
        let until = Date().addingTimeInterval(wait)
        while flock(h, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR else { break }
            guard Date() < until else { close(h); return nil }
            usleep(20_000)
        }
        handle = h
    }
    func release() { if handle >= 0 { flock(handle, LOCK_UN); close(handle) } }
}
#endif
