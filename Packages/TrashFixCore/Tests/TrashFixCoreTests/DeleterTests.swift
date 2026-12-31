import Darwin
import XCTest
@testable import TrashFixCore

/// 기본은 임시 폴더(APFS). TRASHFIX_EXFAT=/Volumes/이미지/폴더 를 주면 exFAT 시험도 실행한다.
final class DeleterTests: XCTestCase {
    var base = "", trash = ""

    override func setUpWithError() throws {
        base = NSTemporaryDirectory() + "trashfix-" + UUID().uuidString
        trash = base + "/.Trash"
        try FileManager.default.createDirectory(atPath: trash, withIntermediateDirectories: true)
    }
    override func tearDown() {
        run("/usr/bin/chflags", "-R", "nouchg,nouappnd", base)
        run("/bin/chmod", "-R", "-N", base)
        run("/bin/chmod", "-R", "u+rwx", base)
        try? FileManager.default.removeItem(atPath: base)
    }

    @discardableResult func run(_ tool: String, _ args: String...) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool); p.arguments = args
        p.standardError = FileHandle.nullDevice; p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        return p.terminationStatus
    }
    func write(_ path: String, _ data: Data = Data("x".utf8)) {
        let fd = open(path, O_CREAT | O_WRONLY, 0o600)
        XCTAssertGreaterThanOrEqual(fd, 0, path)
        data.withUnsafeBytes { _ = Darwin.write(fd, $0.baseAddress!, $0.count) }
        close(fd)
    }
    func exists(_ p: String) -> Bool { var st = stat(); return lstat(p, &st) == 0 }
    func item(_ name: String, in dir: String? = nil) throws -> TrashItem {
        let root = try XCTUnwrap(TrashScanner().root(at: dir ?? trash))
        return try XCTUnwrap(try TrashScanner().items(in: root).get().first { $0.name == name })
    }

    func testPlainFolder() throws {
        mkdir(trash + "/a", 0o700); mkdir(trash + "/a/b", 0o700); write(trash + "/a/b/f")
        let i = try item("a")
        XCTAssertEqual([i.files, i.folders], [1, 2]); XCTAssertEqual(i.causes, [])
        let r = TrashDeleter().delete(i)
        XCTAssertTrue(r.isGone); XCTAssertEqual(r.deletedCount, 3); XCTAssertTrue(r.fixes.isEmpty)
    }

    func testLockedFileAndFolder() throws {
        mkdir(trash + "/a", 0o700); write(trash + "/a/f")
        run("/usr/bin/chflags", "uchg", trash + "/a/f"); run("/usr/bin/chflags", "uchg", trash + "/a")
        let i = try item("a"); XCTAssertEqual(i.causes, [.locked])
        let r = TrashDeleter().delete(i)
        XCTAssertTrue(r.isGone, "\(r.failures)"); XCTAssertNotNil(r.fixes[.unlocked])
    }

    func testACLAndPermission() throws {
        mkdir(trash + "/a", 0o700); write(trash + "/a/f"); mkdir(trash + "/b", 0o700); write(trash + "/b/f"); mkdir(trash + "/c", 0o700); write(trash + "/c/f")
        XCTAssertEqual(run("/bin/chmod", "+a", "everyone deny delete", trash + "/a/f"), 0)
        run("/bin/chmod", "+a", "everyone deny delete_child", trash + "/a")
        run("/bin/chmod", "000", trash + "/b")
        run("/bin/chmod", "+a", "everyone deny list,search", trash + "/c")
        for n in ["a", "b", "c"] {
            let r = TrashDeleter().delete(try item(n))
            XCTAssertTrue(r.isGone, "\(n) \(r.failures)"); XCTAssertFalse(r.fixes.isEmpty, n)
        }
    }

    func testSymlinkTargetIsUntouched() throws {
        mkdir(base + "/outside", 0o700); write(base + "/outside/keep")
        mkdir(trash + "/a", 0o700)
        symlink(base + "/outside", trash + "/a/link"); symlink(base + "/outside", trash + "/top")
        for n in ["a", "top"] { XCTAssertTrue(TrashDeleter().delete(try item(n)).isGone) }
        XCTAssertTrue(exists(base + "/outside/keep"))
    }

    func testHardLinkOutsideKeepsItsLock() throws {
        write(base + "/keep"); link(base + "/keep", trash + "/f")
        run("/usr/bin/chflags", "uchg", trash + "/f")
        XCTAssertTrue(TrashDeleter().delete(try item("f")).isGone)
        var st = stat(); XCTAssertEqual(lstat(base + "/keep", &st), 0)
        XCTAssertNotEqual(st.st_flags & UInt32(UF_IMMUTABLE), 0)
    }

    func testTrashFolderItselfIsNeverChanged() throws {
        write(trash + "/f"); run("/bin/chmod", "u-w", trash)
        let r = TrashDeleter().delete(try item("f"))
        XCTAssertFalse(r.isGone); XCTAssertEqual(r.failures.count, 1)
        var st = stat(); lstat(trash, &st); XCTAssertEqual(st.st_mode & S_IWUSR, 0)
    }

    func testOnlySelectedItemIsDeleted() throws {
        write(trash + "/a"); write(trash + "/b")
        XCTAssertTrue(TrashDeleter().delete(try item("a")).isGone)
        XCTAssertTrue(exists(trash + "/b"))
    }

    func testAdminCommandHandlesOddNamesAndLinks() throws {
        mkdir(base + "/outside", 0o700); write(base + "/outside/keep")
        run("/bin/chmod", "+a", "everyone deny delete", base + "/outside/keep")
        write(base + "/outside/locked"); run("/usr/bin/chflags", "uchg", base + "/outside/locked")
        let odd = "it's \"$(touch x)\" \\ `한글`"
        mkdir(trash + "/" + odd, 0o700); symlink(base + "/outside", trash + "/" + odd + "/l"); write(trash + "/" + odd + "/f")
        run("/usr/bin/chflags", "uchg", trash + "/" + odd + "/f")
        symlink(base + "/outside", trash + "/top")
        for n in [odd, "top"] { run("/bin/sh", "-c", AdminCommand.shell(for: try item(n))); XCTAssertFalse(exists(trash + "/" + n), n) }
        XCTAssertTrue(exists(base + "/outside/keep"))
        XCTAssertNotEqual(unlink(base + "/outside/keep"), 0, "링크 대상의 ACL이 그대로여야 한다")
        var st = stat(); lstat(base + "/outside/locked", &st)
        XCTAssertNotEqual(st.st_flags & UInt32(UF_IMMUTABLE), 0, "링크 대상의 잠금이 그대로여야 한다")
    }

    func testLsofParsing() {
        let out = "p12\ncBash\nfcwd\nn/T/.Trash/plan\np13\ncVim\nn/T/.Trash/planet/x\n"
        XCTAssertEqual(OpenFiles.parse(out, path: "/T/.Trash/plan"), [.init(pid: 12, name: "Bash")])
    }

    // MARK: exFAT

    func exfat() throws -> String {
        guard let p = ProcessInfo.processInfo.environment["TRASHFIX_EXFAT"] else { throw XCTSkip("TRASHFIX_EXFAT 없음") }
        let dir = p + "/t-" + UUID().uuidString.prefix(8)
        mkdir(dir, 0o700)
        return dir
    }
    let appleDouble = Data([0, 5, 0x16, 7, 0, 2, 0, 0]) + Data(count: 4088)

    func testExfatEmptyLookingFolder() throws {
        let t = try exfat()
        mkdir(t + "/box", 0o700); mkdir(t + "/box/plan", 0o700)
        for i in 0..<20 { write(t + "/box/plan/._" + "기성 등록 \(i).md".precomposedStringWithCanonicalMapping, appleDouble) }
        XCTAssertThrowsError(try FileManager.default.removeItem(atPath: t + "/box"), "기본 삭제는 실패해야 재현된 것")
        let i = try item("box", in: t)
        XCTAssertEqual(i.causes, [.hiddenLeftover]); XCTAssertEqual(i.files, 0); XCTAssertGreaterThanOrEqual(i.hiddenFiles, 20)
        let r = TrashDeleter().delete(i)
        print("exFAT 숨은 파일:", r.fixes, r.failures)
        XCTAssertTrue(r.isGone, "\(r.failures)")
    }

    func testExfatNames() throws {
        let t = try exfat()
        let nfc = "모니터링".precomposedStringWithCanonicalMapping, nfd = "완료 항목".decomposedStringWithCanonicalMapping
        let mixed = "기성".precomposedStringWithCanonicalMapping + "등록".decomposedStringWithCanonicalMapping
        mkdir(t + "/box", 0o700)
        for d in [nfc, nfd, mixed] {
            mkdir(t + "/box/" + d, 0o700)
            for f in [nfc, nfd, mixed] {
                write(t + "/box/" + d + "/" + f + ".md")
                setxattr(t + "/box/" + d + "/" + f + ".md", "com.test", "1", 1, 0, 0)
            }
        }
        let r = TrashDeleter().delete(try item("box", in: t))
        print("exFAT 이름:", r.fixes, r.failures)
        XCTAssertTrue(r.isGone, "\(r.failures)")
    }

    func testExfatLocked() throws {
        let t = try exfat()
        mkdir(t + "/box", 0o700); let f = t + "/box/" + "잠금.md".precomposedStringWithCanonicalMapping
        write(f); run("/usr/bin/chflags", "uchg", f)
        let r = TrashDeleter().delete(try item("box", in: t))
        print("exFAT 잠금:", r.fixes, r.failures)
        XCTAssertTrue(r.isGone, "\(r.failures)")
    }
}
