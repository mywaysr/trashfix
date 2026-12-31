import Darwin
import Foundation

/// 휴지통 항목을 지운다. 막히면 오류 코드에 맞는 방법을 차례로 시도한다.
/// 모든 작업은 열어 둔 폴더(fd)를 기준으로 하고 심볼릭 링크를 따라가지 않으므로 휴지통 밖으로 나가지 않는다.
public final class TrashDeleter {
    private var report = DeleteReport()
    private var device: dev_t = 0
    private var fat = false
    private var rootInode: ino_t = 0

    public init() {}

    public func delete(_ item: TrashItem) -> DeleteReport {
        report = DeleteReport()
        fat = item.root.isFATFamily
        guard !item.name.isEmpty, !item.name.contains("/"), item.name != ".", item.name != ".." else {
            return failed(item.path, EINVAL, .unknown)
        }
        if item.root.isReadOnly { return failed(item.path, EROFS, .readOnlyVolume) }
        let fd = open(item.root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return failed(item.path, errno, .privacy) }
        defer { close(fd) }
        var st = stat()
        fstat(fd, &st)
        device = st.st_dev
        rootInode = st.st_ino

        remove(item.name, in: fd, path: item.path)
        if case .failure(let e) = Posix.stat(at: fd, item.name), e.code == ENOENT { report.isGone = true }
        if !report.isGone && report.failures.isEmpty { add(item.path, EIO, .unknown) }
        return report
    }

    // MARK: - 재귀 삭제

    @discardableResult
    private func remove(_ name: String, in parent: Int32, path: String) -> Bool {
        let st: stat
        switch Posix.stat(at: parent, name) {
        case .success(let s): st = s
        // 본체를 지우면서 `._` 짝 파일이 함께 사라진 경우.
        case .failure(let e): return e.code == ENOENT ? true : add(path, e.code, cause(e.code, nil))
        }
        if st.st_flags & Posix.restrictedFlag != 0 { return add(path, EPERM, .systemProtected) }
        if st.st_dev != device { return add(path, EBUSY, .mountPoint) }
        guard Posix.isDir(st) else { return unlink(name, st, in: parent, path: path, isDir: false) }

        guard let fd = openFixing(name, st, in: parent, path: path) else { return false }
        defer { close(fd) }
        let before = report.failures.count
        guard empty(fd, path: path) else { return false }
        if unlink(name, st, in: parent, path: path, isDir: true, contents: fd) { return true }
        return report.failures.count == before && add(path, EIO, .unknown)
    }

    /// 폴더 안을 비운다. 지우는 동안 새로 보이는 항목이 있을 수 있어 몇 번 다시 읽는다.
    private func empty(_ fd: Int32, path: String) -> Bool {
        for _ in 0..<4 {
            switch Posix.list(fd) {
            case .failure(let e): return add(path, e.code, cause(e.code, nil))
            case .success(let names):
                if names.isEmpty { return true }
                var ok = true
                // 본체를 먼저 지우면 짝인 `._` 파일이 함께 정리된다.
                for n in names.filter({ !$0.hasPrefix("._") }) + names.filter({ $0.hasPrefix("._") }) {
                    if !remove(n, in: fd, path: path + "/" + n) { ok = false }
                }
                if !ok { return false }
            }
        }
        if case .success(let rest) = Posix.list(fd), rest.isEmpty { return true }
        return add(path, ENOTEMPTY, .inUse)
    }

    private func openFixing(_ name: String, _ st: stat, in parent: Int32, path: String) -> Int32? {
        switch Posix.openDir(at: parent, name) {
        case .success(let fd): return fd
        case .failure(let e) where e.code == EACCES:
            // 목록 읽기를 막는 ACL이 있으면 폴더를 열 수 없어 경로로 없앤다. 링크는 따라가지 않는다.
            if clearLinkACL(name, in: parent) {
                note(.aclRemoved)
                if case .success(let fd) = Posix.openDir(at: parent, name) { return fd }
            }
            if fchmodat(parent, name, (st.st_mode & 0o7777) | S_IRWXU, AT_SYMLINK_NOFOLLOW) == 0,
               case .success(let fd) = Posix.openDir(at: parent, name) {
                note(.permission)
                return fd
            }
            add(path, e.code, cause(e.code, st))
        case .failure(let e): add(path, e.code, cause(e.code, st))
        }
        return nil
    }

    // MARK: - 한 항목 지우기

    private func unlink(_ name: String, _ st: stat, in parent: Int32, path: String, isDir: Bool, contents: Int32? = nil) -> Bool {
        let flag = isDir ? AT_REMOVEDIR : 0
        func attempt(_ n: String) -> Int32 { unlinkat(parent, n, flag) == 0 ? 0 : errno }
        func done(_ fix: Fix?) -> Bool {
            report.deletedCount += 1
            if let fix { note(fix) }
            if name.hasPrefix("._") { note(.hiddenRemoved) }
            return true
        }

        var code = attempt(name)
        if code == 0 { return done(nil) }

        // 잠금은 모든 방법을 시도한 뒤에 되돌린다. 먼저 되돌리면 다음 방법이 잠금에 다시 막힌다.
        var restore: ((Bool) -> Void)?
        var deleted = false
        defer { restore?(deleted) }
        func finish(_ fix: Fix?) -> Bool {
            deleted = true
            return done(fix)
        }

        if code == EPERM || code == EACCES {
            let (fixes, undo) = unlock(name, st, in: parent)
            restore = undo
            fixes.forEach(note)
            code = attempt(name)
            if code == 0 { return finish(nil) }
        }

        if code == ENOTEMPTY, let contents, empty(contents, path: path) {
            code = attempt(name)
            if code == 0 { return finish(nil) }
        }

        // exFAT: 목록에 나온 이름과 저장된 이름의 한글 형식이 달라 "없는 파일"이라고 나온다.
        if code == ENOENT {
            guard case .success = Posix.stat(at: parent, name) else { return finish(nil) }
            for form in [name.precomposedStringWithCanonicalMapping, name.decomposedStringWithCanonicalMapping]
            where !Posix.sameBytes(form, name) {
                code = attempt(form)
                if code == 0 { return finish(.nameForm) }
            }
        }

        if code == EBUSY {
            for _ in 0..<5 {
                usleep(300_000)
                code = attempt(name)
                if code == 0 { return finish(.waited) }
            }
        }

        // 마지막 방법: 같은 폴더 안에서 영문 임시 이름으로 바꾼 뒤 지운다.
        if code == ENOENT || code == EINVAL || code == EILSEQ || (fat && code != EROFS) {
            let temp = ".trashfix-" + UUID().uuidString
            if renameat(parent, name, parent, temp) == 0 {
                let renamed = attempt(temp)
                if renamed == 0 { return finish(.renamed) }
                code = renamed
                _ = renameat(parent, temp, parent, name)
            }
        }
        return add(path, code, cause(code, st))
    }

    /// 항목과 상위 폴더의 잠금·ACL·쓰기 권한을 푼다.
    /// 돌려주는 함수에 삭제 성공 여부를 넘기면, 실패했거나 다른 하드 링크가 남은 파일의 잠금을 되돌린다.
    private func unlock(_ name: String, _ st: stat, in parent: Int32) -> ([Fix], (Bool) -> Void) {
        var fixes: [Fix] = []
        var undo: ((Bool) -> Void)?
        let fd = openat(parent, name, O_EVTONLY | O_SYMLINK | O_CLOEXEC)
        if fd >= 0 {
            if st.st_flags & Posix.lockFlags != 0, fchflags(fd, st.st_flags & ~Posix.lockFlags) == 0 {
                fixes.append(.unlocked)
                undo = { deleted in
                    if !deleted || (!Posix.isDir(st) && st.st_nlink > 1) { fchflags(fd, st.st_flags) }
                }
            }
            if clearACL(fd) { fixes.append(.aclRemoved) }
        }
        var ps = stat()
        // 휴지통 폴더 자체의 권한·ACL은 macOS가 정한 값이므로 절대 바꾸지 않는다.
        if fstat(parent, &ps) == 0, ps.st_ino != rootInode {
            if ps.st_flags & Posix.lockFlags != 0, fchflags(parent, ps.st_flags & ~Posix.lockFlags) == 0 { fixes.append(.unlocked) }
            if clearACL(parent) { fixes.append(.aclRemoved) }
            if ps.st_mode & S_IRWXU != S_IRWXU, fchmod(parent, (ps.st_mode & 0o7777) | S_IRWXU) == 0 { fixes.append(.permission) }
        }
        return (fixes, { deleted in
            undo?(deleted)
            if fd >= 0 { close(fd) }
        })
    }

    private func clearACL(_ fd: Int32) -> Bool {
        guard let old = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(old)) }
        var entry: acl_entry_t?
        guard acl_get_entry(old, Int32(bitPattern: UInt32(ACL_FIRST_ENTRY.rawValue)), &entry) == 0, let blank = acl_init(0) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(blank)) }
        return acl_set_fd_np(fd, blank, ACL_TYPE_EXTENDED) == 0
    }

    private func clearLinkACL(_ name: String, in parent: Int32) -> Bool {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(parent, F_GETPATH, &buf) == 0, let blank = acl_init(0) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(blank)) }
        return acl_set_link_np(String(cString: buf) + "/" + name, ACL_TYPE_EXTENDED, blank) == 0
    }

    // MARK: - 기록

    private func cause(_ code: Int32, _ st: stat?) -> Cause {
        switch code {
        case EROFS: return .readOnlyVolume
        case EBUSY, ETXTBSY: return .inUse
        case EPERM, EACCES:
            if fat { return .unknown }
            if let st, st.st_uid == getuid(), st.st_flags & UInt32(SF_IMMUTABLE | SF_APPEND) == 0, code == EACCES { return .permission }
            return .needsAdmin
        case ENOENT, EILSEQ, EINVAL: return .nameForm
        case ENOTEMPTY: return .hiddenLeftover
        default: return .unknown
        }
    }

    private func note(_ fix: Fix) { report.fixes[fix, default: 0] += 1 }

    @discardableResult
    private func add(_ path: String, _ code: Int32, _ cause: Cause) -> Bool {
        report.failures.append(Failure(path: path, code: code, cause: cause))
        return false
    }

    private func failed(_ path: String, _ code: Int32, _ cause: Cause) -> DeleteReport {
        add(path, code, cause)
        return report
    }
}
