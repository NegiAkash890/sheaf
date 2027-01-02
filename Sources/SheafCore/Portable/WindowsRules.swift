import Foundation
#if os(Windows)
import WinSDK
#endif

/// What Windows asks of a file that the Mac does not. The rules are plain text in, plain text out, so that they are tested on every computer;
/// the few calls to Windows itself stand at the end.
enum WindowsRules {
    private static let taken: Set<String> = Set(["con", "prn", "aux", "nul"] + (1...9).flatMap { ["com\($0)", "lpt\($0)"] })

    /// "CON" and "nul.txt" are devices there, not names, whatever comes after the first dot. No name may end in a dot or a space.
    static func name(_ raw: String) -> String {
        var s = raw
        while let l = s.last, l == "." || l == " " { s.removeLast() }
        let stem = s.prefix { $0 != "." }.trimmingCharacters(in: .whitespaces)
        return taken.contains(stem.lowercased()) ? "_" + s : s
    }

    /// Folders right on a drive that hold Windows and the programs, not anybody's papers. They stay out when a whole drive is added.
    static func isOfWindows(_ path: String) -> Bool {
        let p = path.lowercased().split(separator: "/").map(String.init)
        guard p.count == 2, p[0].hasSuffix(":") else { return false }
        return ["windows", "windows.old", "program files", "program files (x86)", "programdata", "perflogs", "recovery", "$recycle.bin", "$windows.~bt", "$windows.~ws", "system volume information", "msocache", "config.msi"].contains(p[1])
    }

    /// Most programs there cannot open a path of 260 letters or more, so Sheaf does not make one. A folder has room for 12 fewer.
    static func tooLong(_ path: String, folder: Bool = false) -> Bool { path.utf16.count >= (folder ? 248 : 260) }

    /// One spelling for a path inside Sheaf: "C:\Users\riya" and "c:/Users/riya/" are both "C:/Users/riya". A share keeps its two strokes.
    static func path(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\\", with: "/")
        if s.hasPrefix("//?/UNC/") { s = "//" + s.dropFirst(8) } else if s.hasPrefix("//?/") { s = String(s.dropFirst(4)) }
        let share = s.hasPrefix("//")
        while let r = s.range(of: "//") { s.replaceSubrange(r, with: "/") }
        if share { s = "/" + s }
        if s.count > 1, s.dropFirst().first == ":", let d = s.first, d.isLetter { s = d.uppercased() + s.dropFirst() }
        while s.count > 3, s.last == "/" { s.removeLast() }
        return s
    }

    /// The addresses in the stamp a browser leaves on a download there: "[ZoneTransfer] ZoneId=3 HostUrl=https://…".
    static func addresses(inStamp text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let p = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard p.count == 2, ["hosturl", "referrerurl"].contains(p[0].lowercased()), p[1].contains(":"), !p[1].hasPrefix("about:") else { return nil }
            return p[1]
        }
    }

    #if os(Windows)
    /// The spelling in which Windows takes a path of any length, and nothing in it for anything but a name.
    private static func whole(_ path: String) -> String {
        let p = path.replacingOccurrences(of: "/", with: "\\")
        if p.hasPrefix("\\\\?\\") { return p }
        if p.hasPrefix("\\\\") { return "\\\\?\\UNC\\" + p.dropFirst(2) }
        return p.dropFirst().first == ":" ? "\\\\?\\" + p : p
    }
    /// Gives a file another place on the same disk. Windows itself refuses when something is there already, unless it is the file itself
    /// with other capitals, and when it would have to copy.
    static func move(_ from: String, _ to: String) throws {
        let done = whole(from).withCString(encodedAs: UTF16.self) { f in whole(to).withCString(encodedAs: UTF16.self) { MoveFileExW(f, $0, DWORD(MOVEFILE_WRITE_THROUGH)) } }
        guard !done else { return }
        switch Int32(GetLastError()) {
        case ERROR_SHARING_VIOLATION, ERROR_LOCK_VIOLATION: throw AIError("It is open in another program")
        case ERROR_ALREADY_EXISTS, ERROR_FILE_EXISTS: throw AIError("Something already exists there")
        case ERROR_ACCESS_DENIED: throw AIError("Windows does not let Sheaf move it")
        case ERROR_NOT_SAME_DEVICE: throw AIError("It would go to a different disk")
        case let other: throw AIError("Windows could not move it (\(other))")
        }
    }
    /// Whether another program holds a file so that it cannot be moved now.
    static func isBusy(_ path: String) -> Bool {
        let h = whole(path).withCString(encodedAs: UTF16.self) {
            CreateFileW($0, DWORD(0x0001_0000), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)     // DELETE
        }
        if let h, h != INVALID_HANDLE_VALUE { CloseHandle(h); return false }
        return GetLastError() == DWORD(ERROR_SHARING_VIOLATION)
    }
    private static func attributes(_ path: String) -> DWORD { whole(path).withCString(encodedAs: UTF16.self) { GetFileAttributesW($0) } }
    struct Facts {
        var isLink = false, isJunction = false, isFolder = false, isHidden = false, isOnlyInCloud = false, size: Int64 = 0, changed = 0.0, born = 0.0
        /// `special` is asked only when Windows says that there is something special about it.
        init(_ attributes: DWORD, sizeHigh: DWORD, sizeLow: DWORD, changed c: FILETIME, born b: FILETIME, special: () -> DWORD) {
            func seconds(_ t: FILETIME) -> Double { Double(UInt64(t.dwHighDateTime) << 32 | UInt64(t.dwLowDateTime)) / 10_000_000 - 11_644_473_600 }
            isFolder = attributes & 0x10 != 0; isHidden = attributes & 0x2 != 0; isOnlyInCloud = attributes & 0x0044_1000 != 0
            size = Int64(sizeHigh) << 32 | Int64(sizeLow); changed = seconds(c); born = seconds(b)
            if attributes & 0x400 != 0 { let s = special(); isLink = s == 0xA000_000C; isJunction = s == 0xA000_0003 }        // what OneDrive keeps is special too, and neither
        }
    }
    /// What Windows says of a file without opening it. Swift's library is not asked: there, a file of 2 to 4 GB ends the whole program,
    /// and a larger one counts as unreadable.
    static func facts(_ path: String) -> Facts? {
        var a = WIN32_FILE_ATTRIBUTE_DATA()
        guard whole(path).withCString(encodedAs: UTF16.self, { GetFileAttributesExW($0, GetFileExInfoStandard, &a) }) else { return nil }
        return Facts(a.dwFileAttributes, sizeHigh: a.nFileSizeHigh, sizeLow: a.nFileSizeLow, changed: a.ftLastWriteTime, born: a.ftCreationTime) { special(path) }
    }
    /// Everything in a folder with what Windows knows of it, in a few big pieces instead of several questions a file. Nil when it cannot be opened.
    static func folder(_ path: String) -> [(name: String, facts: Facts)]? {
        var found = WIN32_FIND_DATAW(), out: [(name: String, facts: Facts)] = []
        let inside = whole(path)
        let h = (inside + (inside.hasSuffix("\\") ? "*" : "\\*")).withCString(encodedAs: UTF16.self) { FindFirstFileExW($0, FindExInfoBasic, &found, FindExSearchNameMatch, nil, DWORD(2)) }     // in big pieces
        guard let h, h != INVALID_HANDLE_VALUE else { return GetLastError() == DWORD(ERROR_FILE_NOT_FOUND) ? [] : nil }        // an empty drive has not even "."
        defer { FindClose(h) }
        repeat {
            let name = withUnsafeBytes(of: &found.cFileName) { String(decoding: $0.bindMemory(to: UInt16.self).prefix { $0 != 0 }, as: UTF16.self) }
            guard name != ".", name != ".." else { continue }
            let what = found.dwReserved0
            out.append((name, Facts(found.dwFileAttributes, sizeHigh: found.nFileSizeHigh, sizeLow: found.nFileSizeLow, changed: found.ftLastWriteTime, born: found.ftCreationTime) { what }))
        } while FindNextFileW(h, &found)
        return GetLastError() == DWORD(ERROR_NO_MORE_FILES) ? out : nil
    }
    /// The disk a path is on. Nil when Windows cannot say.
    static func disk(_ path: String) -> String? {
        var room = [WCHAR](repeating: 0, count: 1024)
        let found = path.replacingOccurrences(of: "/", with: "\\").withCString(encodedAs: UTF16.self) { GetVolumePathNameW($0, &room, 1024) }
        return found ? String(decodingCString: room, as: UTF16.self).lowercased() : nil
    }
    /// What kind of special thing a path is: a link, a junction, something of OneDrive's. 0 when it is none or cannot be asked.
    private static func special(_ path: String) -> DWORD {
        var found = WIN32_FIND_DATAW()
        let h = whole(path).withCString(encodedAs: UTF16.self) { FindFirstFileW($0, &found) }
        guard let h, h != INVALID_HANDLE_VALUE else { return 0 }
        FindClose(h)
        return found.dwReserved0
    }
    /// OneDrive shows files that are not on the computer yet. Opening one would download it.
    static func isOnlyInCloud(_ path: String) -> Bool {
        let a = attributes(path)
        return a != DWORD.max && a & (0x0000_1000 | 0x0004_0000 | 0x0040_0000) != 0      // OFFLINE, RECALL_ON_OPEN, RECALL_ON_DATA_ACCESS
    }
    /// The Recycle Bin of the person on the disk a path is on: "C:/$Recycle.Bin/S-1-5-21-…".
    static func bin(for path: String) -> String? {
        guard path.dropFirst().first == ":", let drive = path.first, let me = person else { return nil }
        return "\(drive):/$Recycle.Bin/\(me)"
    }
    /// Who is signed in, as Windows writes it.
    private static let person: String? = {
        var token: HANDLE?
        guard OpenProcessToken(GetCurrentProcess(), DWORD(0x0008), &token), let token else { return nil }      // TOKEN_QUERY
        defer { CloseHandle(token) }
        var size: DWORD = 0
        _ = GetTokenInformation(token, TokenUser, nil, 0, &size)
        guard size > 0 else { return nil }
        let room = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { room.deallocate() }
        guard GetTokenInformation(token, TokenUser, room, size, &size) else { return nil }
        var text: LPWSTR?
        guard ConvertSidToStringSidW(room.assumingMemoryBound(to: TOKEN_USER.self).pointee.User.Sid, &text), let text else { return nil }
        defer { LocalFree(text) }
        return String(decodingCString: text, as: UTF16.self)
    }()
    /// Puts a file in the Recycle Bin and says where it is there. Only on a disk that has one: elsewhere Windows would delete it for good.
    static func recycle(_ path: String) throws -> String {
        guard let bin = bin(for: path), let drive = path.first,
              "\(drive):\\".withCString(encodedAs: UTF16.self, { GetDriveTypeW($0) }) == UINT(3) else { throw AIError("This drive has no Recycle Bin, so the file stays where it is") }
        let was = number(path)
        var from = Array(path.replacingOccurrences(of: "/", with: "\\").utf16)
        from += [0, 0]
        let refused: Bool = from.withUnsafeBufferPointer { p in
            var op = SHFILEOPSTRUCTW()
            op.wFunc = UINT(3)                                  // delete
            op.pFrom = p.baseAddress
            op.fFlags = FILEOP_FLAGS(0x0040 | 0x0010 | 0x0004 | 0x0400 | 0x4000)     // can be undone, no questions, no windows, but a warning when it would be for good
            return SHFileOperationW(&op) != 0
        }
        guard !refused, attributes(path) == DWORD.max else { throw AIError("Windows did not put it in the Recycle Bin") }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: bin)) ?? []
        for n in names where n.hasPrefix("$R") && was != 0 && number(bin + "/" + n) == was { return bin + "/" + n }
        return bin + "/gone"
    }
    /// The note Windows keeps beside a file in the bin goes once the file is back.
    static func forgetInBin(_ path: String) {
        let name = (path as NSString).lastPathComponent
        guard name.hasPrefix("$R"), path.contains("$Recycle.Bin") else { return }
        try? FileManager.default.removeItem(atPath: (path as NSString).deletingLastPathComponent + "/$I" + name.dropFirst(2))
    }

    /// Says when something changes anywhere in a folder, for as long as Sheaf runs or the folder is there.
    static func watch(_ path: String, _ changed: @escaping @Sendable () -> Void) {
        let t = Thread {
            let h = whole(path.hasSuffix("/") ? path : path + "/").withCString(encodedAs: UTF16.self) {
                CreateFileW($0, DWORD(0x0001), DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS), nil)
            }
            guard let h, h != INVALID_HANDLE_VALUE else { return }
            defer { CloseHandle(h) }
            let room = UnsafeMutableRawPointer.allocate(byteCount: 65_536, alignment: 8)
            defer { room.deallocate() }
            var n: DWORD = 0
            while ReadDirectoryChangesW(h, room, 65_536, true, DWORD(0x0001 | 0x0002 | 0x0008 | 0x0010), &n, nil, nil) { changed() }      // names of files and folders, sizes, dates
        }
        t.start()
    }

    /// The disk's own number for a file, whole. 0 when it cannot be asked for. Nothing of the file is opened for reading.
    static func number(_ path: String) -> UInt64 {
        let h = whole(path).withCString(encodedAs: UTF16.self) {
            CreateFileW($0, 0, DWORD(FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE), nil, DWORD(OPEN_EXISTING), DWORD(FILE_FLAG_BACKUP_SEMANTICS) | DWORD(FILE_FLAG_OPEN_REPARSE_POINT), nil)
        }
        guard let h, h != INVALID_HANDLE_VALUE else { return 0 }
        defer { CloseHandle(h) }
        var about = BY_HANDLE_FILE_INFORMATION()
        guard GetFileInformationByHandle(h, &about) else { return 0 }
        return UInt64(about.nFileIndexHigh) << 32 | UInt64(about.nFileIndexLow)
    }
    /// Hidden as Windows marks it, or as programs from other systems do, with a dot in front.
    static func isHidden(_ path: String) -> Bool {
        let a = attributes(path)
        return (a != DWORD.max && a & 0x2 != 0) || path.split(separator: "/").last?.first == "."
    }
    /// A junction: a folder that is really another one, perhaps the one it lies in. Swift's library takes it for an ordinary folder.
    static func isJunction(_ path: String) -> Bool {
        let a = attributes(path)
        guard a != DWORD.max, a & 0x410 == 0x410 else { return false }       // a folder, and something special about it
        return special(path) == 0xA000_0003
    }
    /// Removes a folder only when it is empty; Windows itself refuses otherwise.
    static func removeEmptyFolder(_ path: String) -> Bool { whole(path).withCString(encodedAs: UTF16.self) { RemoveDirectoryW($0) } }
    /// Whether a program on this computer answers at a port. One that is there does so at once.
    static func somebodyListens(port: UInt16) -> Bool {
        var about = WSADATA()
        guard WSAStartup(0x0202, &about) == 0 else { return false }
        defer { WSACleanup() }
        let s = socket(AF_INET, SOCK_STREAM, 0)
        guard s != SOCKET.max else { return false }
        defer { closesocket(s) }
        var on: u_long = 1
        ioctlsocket(s, Int32(bitPattern: 0x8004_667E), &on)        // FIONBIO: do not wait in connect
        // Windows knocks three times, half a second apart, where nobody is. Once is enough here (SIO_TCP_INITIAL_RTO, no repeats).
        var once: UInt32 = 0x00FE_FFFF, told: DWORD = 0
        _ = WSAIoctl(s, DWORD(0x9800_0011), &once, 4, nil, 0, &told, nil, nil)
        var to = sockaddr_in()
        to.sin_family = ADDRESS_FAMILY(AF_INET); to.sin_port = port.bigEndian; to.sin_addr.S_un.S_addr = UInt32(0x7F00_0001).bigEndian
        _ = withUnsafePointer(to: &to) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(s, $0, Int32(MemoryLayout<sockaddr_in>.size)) } }
        var p = WSAPOLLFD(fd: s, events: 0x0010, revents: 0)        // ready to write
        return WSAPoll(&p, 1, 300) > 0 && p.revents & 0x0010 != 0 && p.revents & 0x0007 == 0
    }
    static func stamp(_ path: String) -> String? { try? String(contentsOfFile: path + ":Zone.Identifier", encoding: .utf8) }
    #endif
}
