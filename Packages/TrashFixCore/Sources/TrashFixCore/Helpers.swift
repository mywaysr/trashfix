import Darwin
import Foundation

/// 항목 안의 파일을 열고 있는 프로그램 찾기 (내 계정의 프로그램만 보인다).
public enum OpenFiles {
    public struct Holder: Hashable, Sendable {
        public let pid: Int32
        public let name: String
    }

    public static func holders(of path: String) -> [Holder] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
        p.arguments = ["-n", "-P", "-w", "-F", "pcn"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return parse(String(decoding: data, as: UTF8.self), path: path)
    }

    static func parse(_ output: String, path: String) -> [Holder] {
        var pid: Int32 = 0, name = "", found: [Holder] = []
        for line in output.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": name = value
            case "n" where value == path || value.hasPrefix(path + "/"):
                let h = Holder(pid: pid, name: name)
                if !found.contains(h) { found.append(h) }
            default: break
            }
        }
        return found
    }
}

/// 관리자 권한으로 실행할 셸 명령. macOS 기본 도구만 쓰고 심볼릭 링크를 따라가지 않는다.
public enum AdminCommand {
    public static func shell(for item: TrashItem) -> String {
        let q = quote(item.path)
let flags = "nouchg,nouappnd,noschg,nosappnd"
        // chflags는 -R과 -h를 함께 쓸 수 없다. 폴더가 아니면 -h로 링크 자체만 다룬다.
        if item.isFolder {
            return "/usr/bin/chflags -R -P \(flags) \(q); /bin/chmod -R -P -N \(q); /bin/rm -r -f -x \(q)"
        }
        return "/usr/bin/chflags -h \(flags) \(q); /bin/chmod -h -N \(q); /bin/rm -f \(q)"
    }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// AppleScript 문자열 안에 넣기 위한 처리.
    public static func appleScript(for item: TrashItem) -> String {
        let s = shell(for: item).replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "do shell script \"\(s)\" with prompt \"말끔이 휴지통 항목을 지우려고 합니다.\" with administrator privileges"
    }
}
