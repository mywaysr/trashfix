import Darwin
import Foundation

/// 파일 이름을 바이트 그대로 다루는 얇은 POSIX 래퍼.
/// Swift의 String 비교는 NFC/NFD를 같다고 보므로 이름 비교는 반드시 `sameBytes`를 쓴다.
enum Posix {
    static let lockFlags = UInt32(UF_IMMUTABLE | UF_APPEND | SF_IMMUTABLE | SF_APPEND)
    static let userLockFlags = UInt32(UF_IMMUTABLE | UF_APPEND)
    static let restrictedFlag: UInt32 = 0x0008_0000 // SF_RESTRICTED (SIP)

    static func sameBytes(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }

    static func stat(at fd: Int32, _ name: String) -> Result<Darwin.stat, PosixError> {
        var st = Darwin.stat()
        return fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 ? .success(st) : .failure(PosixError(errno))
    }

    /// 심볼릭 링크를 따라가지 않고 폴더를 연다.
    static func openDir(at fd: Int32, _ name: String) -> Result<Int32, PosixError> {
        let r = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        return r >= 0 ? .success(r) : .failure(PosixError(errno))
    }

    /// 숨은 `._` 파일까지 포함한 목록. Foundation의 목록은 `._` 파일을 빼고 돌려줄 때가 있다.
    static func list(_ fd: Int32) -> Result<[String], PosixError> {
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard copy >= 0 else { return .failure(PosixError(errno)) }
        guard let dir = fdopendir(copy) else {
            let e = errno
            close(copy)
            return .failure(PosixError(e))
        }
        defer { closedir(dir) }
        var names: [String] = []
        errno = 0
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
            errno = 0
        }
        return errno == 0 ? .success(names) : .failure(PosixError(errno))
    }

    static func isDir(_ st: Darwin.stat) -> Bool { st.st_mode & S_IFMT == S_IFDIR }
}

public struct PosixError: Error, Equatable, Sendable {
    public let code: Int32
    init(_ code: Int32) { self.code = code }
    public var text: String { String(cString: strerror(code)) }
}
