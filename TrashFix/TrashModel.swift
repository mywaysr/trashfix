import AppKit
import SwiftUI
import TrashFixCore

@MainActor
final class TrashModel: ObservableObject {
    struct Section: Identifiable {
        let root: TrashRoot
        var items: [TrashItem] = []
        var error: ScanError?
        var id: String { root.id }
    }
    struct Outcome: Identifiable {
        let item: TrashItem
        var report: DeleteReport
        var holders: [OpenFiles.Holder] = []
        var adminMessage: String?
        var id: String { item.id }
    }
    enum Screen { case list, results }

    @Published private(set) var sections: [Section] = []
    @Published var selection = Set<TrashItem.ID>()
    @Published private(set) var outcomes: [Outcome] = []
    @Published private(set) var progress: String?
    @Published var screen = Screen.list
    @Published private(set) var loaded = false

    var isBusy: Bool { progress != nil }
    var allItems: [TrashItem] { sections.flatMap(\.items) }
    var selectedItems: [TrashItem] { allItems.filter { selection.contains($0.id) } }
    /// 내장 휴지통을 읽지 못하면 전체 디스크 접근 권한이 없는 것이다.
    var needsPermission: Bool { sections.contains { $0.root.isInternal && $0.error == .needsFullDiskAccess } }

    func refresh() {
        guard !isBusy else { return }
        progress = "휴지통을 읽는 중…"
        Task {
            let found = await Task.detached { Self.scan() }.value
            sections = found
            selection.formIntersection(Set(allItems.map(\.id)))
            loaded = true
            progress = nil
        }
    }

    func toggleAll() {
        selection = selection.count == allItems.count ? [] : Set(allItems.map(\.id))
    }

    func delete(_ items: [TrashItem]) {
        guard !isBusy, !items.isEmpty else { return }
        outcomes = []
        Task {
            for (n, item) in items.enumerated() {
                progress = "\(items.count)개 중 \(n + 1)번째: \(item.name)"
                outcomes.append(await Task.detached { Self.run(item) }.value)
            }
            await finish()
            screen = .results
        }
    }

    func retry(_ outcome: Outcome) {
        guard !isBusy else { return }
        Task {
            progress = "다시 시도 중: \(outcome.item.name)"
            replace(await Task.detached { Self.run(outcome.item) }.value)
            await finish()
        }
    }

    /// macOS의 암호 창을 띄워 관리자 권한으로 지운다. 암호는 macOS가 받으며 앱은 볼 수 없다.
    func deleteAsAdmin(_ outcome: Outcome) {
        guard !isBusy else { return }
        progress = "관리자 권한으로 지우는 중: \(outcome.item.name)"
        Task {
            // NSAppleScript는 메인 스레드에서 실행해야 한다. 진행 표시가 먼저 그려지도록 잠깐 쉰다.
            try? await Task.sleep(for: .milliseconds(100))
            var error: NSDictionary?
            NSAppleScript(source: AdminCommand.appleScript(for: outcome.item))?.executeAndReturnError(&error)
            var next = outcome
            if FileProbe.isGone(outcome.item.path) {
                next.report.isGone = true
                next.report.failures = []
                next.report.fixes[.admin] = 1
            } else if error?[NSAppleScript.errorNumber] as? Int == -128 {
                next.adminMessage = "암호 입력을 취소했습니다."
            } else {
                next.adminMessage = "관리자 권한으로도 지우지 못했습니다. " + (error?[NSAppleScript.errorMessage] as? String ?? "")
            }
            replace(next)
            await finish()
        }
    }

    func backToList() {
        screen = .list
        refresh()
    }

    // MARK: - 바로가기

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
    func revealApp() { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) }
    func openDiskUtility() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app"))
    }

    // MARK: - 내부

    private func replace(_ o: Outcome) {
        if let i = outcomes.firstIndex(where: { $0.id == o.id }) { outcomes[i] = o }
    }

    private func finish() async {
        progress = "목록을 확인하는 중…"
        sections = await Task.detached { Self.scan() }.value
        selection = []
        progress = nil
    }

    private nonisolated static func scan() -> [Section] {
        let scanner = TrashScanner()
        var roots = scanner.roots()
        #if DEBUG
        // 화면 시험용: 실제 휴지통 대신 지정한 폴더만 본다. 배포(Release) 빌드에는 없다.
        if let test = UserDefaults.standard.string(forKey: "TrashFixTestRoots") {
            roots = test.split(separator: ":").compactMap { scanner.root(at: String($0)) }
        }
        #endif
        return roots.map { root in
            switch scanner.items(in: root) {
            case .success(let items): return Section(root: root, items: items)
            case .failure(let e): return Section(root: root, error: e)
            }
        }
    }

    private nonisolated static func run(_ item: TrashItem) -> Outcome {
        let report = TrashDeleter().delete(item)
        let holders = report.mainCause == .inUse ? OpenFiles.holders(of: item.path) : []
        return Outcome(item: item, report: report, holders: holders)
    }
}

enum FileProbe {
    static func isGone(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) != 0 && errno == ENOENT
    }
}
