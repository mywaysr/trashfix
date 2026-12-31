import Foundation

/// 디스크 하나의 휴지통.
public struct TrashRoot: Identifiable, Hashable, Sendable {
    public let path: String
    public let volumeName: String
    public let fileSystem: String
    public let isInternal: Bool
    public let isReadOnly: Bool
    public var id: String { path }

    public var fileSystemLabel: String {
        switch fileSystem {
        case "apfs": return "APFS"
        case "hfs": return "Mac OS 확장"
        case "exfat": return "ExFAT"
        case "msdos": return "FAT"
        case "ntfs": return "NTFS"
        default: return fileSystem.uppercased()
        }
    }
    /// 권한·소유자·한글 이름 저장 방식이 맥 형식과 다른 디스크.
    var isFATFamily: Bool { fileSystem == "exfat" || fileSystem == "msdos" }
}

/// 삭제를 막을 수 있는 원인. 진단에서는 "예상", 실패 결과에서는 "확인된 이유".
public enum Cause: String, CaseIterable, Sendable {
    case readOnlyVolume, systemProtected, mountPoint, inUse, needsAdmin
    case locked, permission, hiddenLeftover, nameForm, privacy, unknown

    public var title: String {
        switch self {
        case .readOnlyVolume: return "읽기 전용 디스크"
        case .systemProtected: return "macOS가 보호하는 파일"
        case .mountPoint: return "다른 디스크가 연결된 폴더"
        case .inUse: return "다른 프로그램이 사용 중"
        case .needsAdmin: return "관리자 권한이 필요함"
        case .locked: return "잠긴 파일"
        case .permission: return "폴더 쓰기 권한 없음"
        case .hiddenLeftover: return "한글 이름의 숨은 파일이 남아 있음"
        case .nameForm: return "한글 이름 저장 방식이 다를 수 있음"
        case .privacy: return "읽을 권한이 없음"
        case .unknown: return "원인을 확인하지 못함"
        }
    }

    public var advice: String {
        switch self {
        case .readOnlyVolume: return "이 디스크는 맥에서 쓸 수 없는 상태라 지울 수 없습니다. 다른 컴퓨터에서 지우거나 디스크를 쓰기 가능하게 연결하세요."
        case .systemProtected: return "macOS 시스템 보호(SIP) 대상이라 앱에서 지울 수 없습니다."
        case .mountPoint: return "이 폴더에 연결된 디스크를 먼저 추출한 뒤 다시 시도하세요."
        case .inUse: return "사용 중인 프로그램을 종료한 뒤 다시 시도하세요."
        case .needsAdmin: return "다른 사용자가 소유했거나 시스템이 잠근 파일입니다. 관리자 암호가 있으면 지울 수 있습니다."
        case .locked: return "잠금을 풀지 못했습니다."
        case .permission: return "폴더 권한을 고치지 못했습니다."
        case .hiddenLeftover, .nameForm: return "디스크 유틸리티에서 이 디스크에 응급 처치를 실행한 뒤 다시 시도하세요."
        case .privacy: return "전체 디스크 접근 권한을 확인하세요."
        case .unknown: return "디스크 유틸리티에서 이 디스크에 응급 처치를 실행한 뒤 다시 시도하세요."
        }
    }
}

public struct TrashItem: Identifiable, Hashable, Sendable {
    public let root: TrashRoot
    public let name: String
    public let isFolder: Bool
    public let files: Int
    public let folders: Int
    public let hiddenFiles: Int
    public let bytes: Int64
    public let causes: [Cause]

    public var path: String { root.path + "/" + name }
    /// 이름의 바이트까지 구분한다 (NFC와 NFD는 다른 항목).
    public var id: String { root.path + "/" + name.utf8.map { String($0, radix: 16) }.joined(separator: ".") }
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    public func hash(into h: inout Hasher) { h.combine(id) }
}

public enum Fix: String, CaseIterable, Sendable {
    case nameForm, renamed, unlocked, aclRemoved, permission, hiddenRemoved, waited, admin

    public var text: String {
        switch self {
        case .nameForm: return "저장된 한글 이름 형식을 찾아 지움"
        case .renamed: return "이름을 영문으로 바꾼 뒤 지움"
        case .unlocked: return "파일 잠금을 풀고 지움"
        case .aclRemoved: return "삭제 거부 설정(ACL)을 없애고 지움"
        case .permission: return "폴더 권한을 고치고 지움"
        case .hiddenRemoved: return "남아 있던 숨은 파일을 지움"
        case .waited: return "잠시 기다렸다가 지움"
        case .admin: return "관리자 권한으로 지움"
        }
    }
}

public struct Failure: Sendable, Equatable {
    public let path: String
    public let code: Int32
    public let cause: Cause
}

public struct DeleteReport: Sendable {
    public var deletedCount = 0
    public var fixes: [Fix: Int] = [:]
    public var failures: [Failure] = []
    /// 최상위 항목이 실제로 사라졌는지 삭제 후 다시 확인한 결과.
    public var isGone = false
    public init() {}

    public var mainCause: Cause? {
        Cause.allCases.first { c in failures.contains { $0.cause == c } }
    }
}
