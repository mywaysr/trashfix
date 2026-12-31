import Darwin
import Foundation

public enum ScanError: Error, Equatable, Sendable { case needsFullDiskAccess, failed(Int32) }

public struct TrashScanner: Sendable {
    public init() {}

    /// 내장 디스크와 연결된 외장 디스크의 휴지통.
    public func roots() -> [TrashRoot] {
        var result: [TrashRoot] = []
        if let home = root(at: NSHomeDirectory() + "/.Trash") { result.append(home) }
        let volumes = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) ?? []
        for v in volumes where v.path.hasPrefix("/Volumes/") {
            if let r = root(at: v.path + "/.Trashes/\(getuid())") { result.append(r) }
        }
        return result
    }

    public func root(at path: String) -> TrashRoot? {
        var st = stat()
        // 심볼릭 링크로 바꿔치기된 휴지통은 쓰지 않는다.
        guard lstat(path, &st) == 0, Posix.isDir(st) else { return nil }
        var fs = statfs()
        guard statfs(path, &fs) == 0 else { return nil }
        let type = withUnsafePointer(to: &fs.f_fstypename) { $0.withMemoryRebound(to: CChar.self, capacity: 16) { String(cString: $0) } }
        let mount = withUnsafePointer(to: &fs.f_mntonname) { $0.withMemoryRebound(to: CChar.self, capacity: 1024) { String(cString: $0) } }
        let url = URL(fileURLWithPath: mount)
        let internalHome = !mount.hasPrefix("/Volumes/")
        let name = (try? URL(fileURLWithPath: internalHome ? "/" : mount).resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? url.lastPathComponent
        return TrashRoot(path: path, volumeName: name, fileSystem: type, isInternal: internalHome,
                         isReadOnly: fs.f_flags & UInt32(MNT_RDONLY) != 0)
    }

    public func items(in root: TrashRoot) -> Result<[TrashItem], ScanError> {
        let fd = open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return .failure(Self.scanError(errno)) }
        defer { close(fd) }
        switch Posix.list(fd) {
        case .failure(let e): return .failure(Self.scanError(e.code))
        case .success(let names):
            let items = names
                .filter { n in
                    if n == ".DS_Store" { return false }
                    // 본체가 있는 `._` 짝 파일은 본체와 함께 사라지므로 따로 보여주지 않는다.
                    if n.hasPrefix("._") { return !names.contains(String(n.dropFirst(2))) && n != "._.DS_Store" }
                    return true
                }
                .compactMap { inspect($0, in: fd, root: root) }
            return .success(items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        }
    }

    private static func scanError(_ code: Int32) -> ScanError {
        code == EPERM || code == EACCES ? .needsFullDiskAccess : .failed(code)
    }

    private struct Tally {
        var files = 0, folders = 0, hidden = 0, bytes: Int64 = 0
        var causes = Set<Cause>()
    }

    private func inspect(_ name: String, in fd: Int32, root: TrashRoot) -> TrashItem? {
        guard case .success(let st) = Posix.stat(at: fd, name) else { return nil }
        var t = Tally()
        if root.isReadOnly { t.causes.insert(.readOnlyVolume) }
        walk(name, st, in: fd, root: root, device: st.st_dev, tally: &t)
        return TrashItem(root: root, name: name, isFolder: Posix.isDir(st), files: t.files, folders: t.folders,
                         hiddenFiles: t.hidden, bytes: t.bytes, causes: Cause.allCases.filter(t.causes.contains))
    }

    private func walk(_ name: String, _ st: stat, in parent: Int32, root: TrashRoot, device: dev_t, tally t: inout Tally) {
        if st.st_flags & Posix.restrictedFlag != 0 { t.causes.insert(.systemProtected) }
        if st.st_flags & UInt32(SF_IMMUTABLE | SF_APPEND) != 0 { t.causes.insert(.needsAdmin) }
        if st.st_flags & Posix.userLockFlags != 0 { t.causes.insert(.locked) }
        if st.st_dev != device { t.causes.insert(.mountPoint); return }
        let nonASCII = name.utf8.contains { $0 >= 0x80 }
        if root.isFATFamily && nonASCII { t.causes.insert(name.hasPrefix("._") ? .hiddenLeftover : .nameForm) }

        guard Posix.isDir(st) else {
            if name.hasPrefix("._") || name == ".DS_Store" { t.hidden += 1 } else { t.files += 1; t.bytes += Int64(st.st_size) }
            return
        }
        t.folders += 1
        if !root.isFATFamily {
            if st.st_uid != getuid() { t.causes.insert(.needsAdmin) }
            else if st.st_mode & S_IWUSR == 0 || st.st_mode & S_IXUSR == 0 { t.causes.insert(.permission) }
        }
        switch Posix.openDir(at: parent, name) {
        case .failure(let e):
            if e.code == EACCES { t.causes.insert(st.st_uid == getuid() ? .permission : .needsAdmin) } else if e.code == EPERM { t.causes.insert(.privacy) }
        case .success(let fd):
            defer { close(fd) }
            guard case .success(let names) = Posix.list(fd) else { return }
            for n in names {
                if case .success(let child) = Posix.stat(at: fd, n) {
                    walk(n, child, in: fd, root: root, device: device, tally: &t)
                }
            }
        }
    }
}
