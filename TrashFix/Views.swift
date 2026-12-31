import SwiftUI
import TrashFixCore

enum Theme {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
    static let ground = dynamic(0xF4F5F6, 0x1E1F22)
    static let panel = dynamic(0xFFFFFF, 0x26282C)
    static let line = dynamic(0xE1E3E7, 0x34373D)
    static let sub = dynamic(0x5C626C, 0xA9AEB8)
    static let mint = dynamic(0x0B7A61, 0x5FD3B6)
    static let danger = dynamic(0xB93A28, 0xFF8A7A)
    static let warn = dynamic(0x8A5A00, 0xF2B84B)
    static let onAccent = dynamic(0xFFFFFF, 0x12201C)
}

struct FilledButton: ButtonStyle {
    var color = Theme.mint
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, 16).frame(minHeight: 34)
            .background(color.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: 8))
            .opacity(enabled ? 1 : 0.4)
    }
}

struct RootView: View {
    @EnvironmentObject private var model: TrashModel

    var body: some View {
        Group {
            if !model.loaded { Color.clear }
            else if model.screen == .results { ResultsView() }
            else if model.needsPermission { PermissionView() }
            else { ListView() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.ground)
        .overlay {
            if let text = model.progress {
                ZStack {
                    Theme.ground.opacity(0.7)
                    HStack(spacing: 12) { ProgressView().controlSize(.small); Text(text).lineLimit(1) }
                        .padding(18).background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line))
                }
            }
        }
        .task {
            model.refresh()
            #if DEBUG
            await DebugTour.runIfAsked(model)
            #endif
        }
    }
}

struct Header<Actions: View>: View {
    let subtitle: String
    @ViewBuilder let actions: Actions
    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("말끔").font(.system(size: 20, weight: .bold))
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.sub)
            }
            Spacer()
            actions
        }
        .controlSize(.large)
        .padding(.horizontal, 24).padding(.top, 18).padding(.bottom, 14)
    }
}

// MARK: - 권한 안내

struct PermissionView: View {
    @EnvironmentObject private var model: TrashModel
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("휴지통을 읽을 권한이 필요합니다").font(.system(size: 26, weight: .bold))
            Text("macOS는 휴지통을 보호합니다. 설정에서 말끔을 한 번 켜 주세요.").foregroundStyle(Theme.sub)
            VStack(alignment: .leading, spacing: 10) {
                Text("1.  아래 버튼으로 전체 디스크 접근 권한 화면을 엽니다.")
                Text("2.  목록에서 말끔을 켭니다. 없으면 + 를 눌러 추가합니다.")
                Text("3.  말끔을 종료하고 다시 엽니다.")
            }
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            HStack {
                Button("설정 열기") { model.openPrivacySettings() }.buttonStyle(FilledButton())
                Button("앱 파일 보기") { model.revealApp() }
                Button("다시 확인") { model.refresh() }
            }
            .controlSize(.large)
        }
        .font(.system(size: 14))
        .frame(width: 480)
    }
}

// MARK: - 목록

struct ListView: View {
    @EnvironmentObject private var model: TrashModel
    @State private var confirming = false

    var body: some View {
        VStack(spacing: 0) {
            Header(subtitle: "휴지통에서 안 지워지는 항목의 원인을 찾아 지웁니다") {
                Button("새로 고침") { model.refresh() }
                Button(!model.allItems.isEmpty && model.selection.count == model.allItems.count ? "선택 해제" : "모두 선택") { model.toggleAll() }
                    .disabled(model.allItems.isEmpty)
            }
            ScrollView {
                VStack(spacing: 14) {
                    ForEach(model.sections) { SectionCard(section: $0) }
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
            Divider().overlay(Theme.line)
            HStack {
                Text(model.selection.isEmpty ? "지울 항목을 고르세요" : "\(model.selection.count)개 선택함").foregroundStyle(Theme.sub)
                Spacer()
                Button("완전 삭제…") { confirming = true }
                    .buttonStyle(FilledButton(color: Theme.danger))
                    .disabled(model.selection.isEmpty || model.isBusy)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .sheet(isPresented: $confirming) {
            ConfirmView(items: model.selectedItems) { model.delete($0) }
        }
    }
}

struct SectionCard: View {
    let section: TrashModel.Section
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(section.root.volumeName).fontWeight(.bold)
                Spacer()
                Text("\(section.root.isInternal ? "내장" : "외장") 디스크 · \(section.root.fileSystemLabel)\(section.root.isReadOnly ? " · 읽기 전용" : "")").foregroundStyle(Theme.sub)
            }
            .font(.system(size: 13)).padding(.horizontal, 16).padding(.vertical, 10)
            if let error = section.error {
                note(error == .needsFullDiskAccess ? "이 휴지통을 읽을 권한이 없습니다." : "이 휴지통을 읽지 못했습니다.")
            } else if section.items.isEmpty {
                note("휴지통이 비어 있습니다.")
            }
            ForEach(section.items) { ItemRow(item: $0) }
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
    }
    private func note(_ text: String) -> some View {
        VStack(spacing: 0) {
            Divider().overlay(Theme.line)
            Text(text).foregroundStyle(Theme.sub).padding(14).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ItemRow: View {
    @EnvironmentObject private var model: TrashModel
    let item: TrashItem

    var body: some View {
        let on = Binding(get: { model.selection.contains(item.id) },
                         set: { if $0 { model.selection.insert(item.id) } else { model.selection.remove(item.id) } })
        VStack(spacing: 0) {
            Divider().overlay(Theme.line)
            Toggle(isOn: on) {
                HStack(spacing: 12) {
                    Image(systemName: item.isFolder ? "folder.fill" : "doc.fill")
                        .foregroundStyle(item.isFolder ? Color.blue.opacity(0.75) : Theme.sub).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Text(item.summary).font(.system(size: 12)).foregroundStyle(Theme.sub)
                    }
                    Spacer(minLength: 16)
                    Text(item.causes.first?.title ?? "막는 원인이 보이지 않음")
                        .font(.system(size: 13)).foregroundStyle(item.causes.isEmpty ? Theme.sub : Theme.warn)
                        .help(item.causes.map(\.title).joined(separator: "\n"))
                }
                .padding(.leading, 6).contentShape(Rectangle())
            }
            .toggleStyle(.checkbox)
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }
}

extension TrashItem {
    var summary: String {
        var parts: [String] = []
        if isFolder { parts.append("폴더 \(folders)") }
        parts.append("파일 \(files)")
        if hiddenFiles > 0 { parts.append("숨은 파일 \(hiddenFiles)") }
        if bytes > 0 { parts.append(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 확인

struct ConfirmView: View {
    @Environment(\.dismiss) private var dismiss
    let items: [TrashItem]
    let onDelete: ([TrashItem]) -> Void

    private var detail: String {
        let files = items.reduce(0) { $0 + $1.files }, hidden = items.reduce(0) { $0 + $1.hiddenFiles }
        let first = files == 0 ? "보이는 파일은 없고" : "파일 \(files)개와"
        return "되돌릴 수 없습니다. \(first) 숨은 파일 \(hidden)개가 함께 지워집니다."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(items.count)개 항목을 완전히 삭제할까요?").font(.system(size: 18, weight: .bold))
            Text(detail).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { i in
                        Text("\(i.root.volumeName) · \(i.name)  (\(i.summary))").lineLimit(1).truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            }
            .font(.system(size: 13))
            .frame(height: min(CGFloat(items.count) * 21 + 24, 200))
            .background(Theme.ground, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("완전 삭제") { dismiss(); onDelete(items) }.buttonStyle(FilledButton(color: Theme.danger))
            }
            .controlSize(.large)
        }
        .padding(24).frame(width: 500).background(Theme.panel)
    }
}

// MARK: - 결과

struct ResultsView: View {
    @EnvironmentObject private var model: TrashModel
    var body: some View {
        let gone = model.outcomes.filter(\.report.isGone).count
        VStack(spacing: 0) {
            Header(subtitle: gone == model.outcomes.count ? "\(gone)개를 모두 지웠습니다" : "\(model.outcomes.count)개 중 \(gone)개를 지웠습니다") {
                Button("목록으로") { model.backToList() }.buttonStyle(FilledButton())
            }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(model.outcomes) { OutcomeRow(outcome: $0) }
                }
                .background(Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
    }
}

struct OutcomeRow: View {
    @EnvironmentObject private var model: TrashModel
    let outcome: TrashModel.Outcome

    var body: some View {
        let r = outcome.report
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: r.isGone ? "checkmark" : "xmark")
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(r.isGone ? Theme.mint : Theme.danger).frame(width: 18)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(outcome.item.name).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        Text(r.isGone ? "삭제됨" : "남음").fontWeight(.semibold).foregroundStyle(r.isGone ? Theme.mint : Theme.danger)
                    }
                    Text(outcome.explanation).font(.system(size: 13)).foregroundStyle(Theme.sub)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                if !r.isGone { actions(r.mainCause ?? .unknown) }
            }
            .padding(16)
            Divider().overlay(Theme.line)
        }
    }

    @ViewBuilder private func actions(_ cause: Cause) -> some View {
        VStack(alignment: .trailing) {
            if cause == .needsAdmin { Button("관리자 권한으로 삭제") { model.deleteAsAdmin(outcome) } }
            if [.unknown, .nameForm, .hiddenLeftover].contains(cause) { Button("디스크 유틸리티 열기") { model.openDiskUtility() } }
            if cause == .privacy { Button("설정 열기") { model.openPrivacySettings() } }
            if ![.systemProtected, .readOnlyVolume].contains(cause) { Button("다시 시도") { model.retry(outcome) } }
        }
        .disabled(model.isBusy)
    }
}

extension TrashModel.Outcome {
    var explanation: String {
        if report.isGone {
            let how = Fix.allCases.compactMap { f in report.fixes[f].map { "\(f.text) (\($0)회)" } }
            return how.isEmpty ? "막는 것 없이 지웠습니다." : how.joined(separator: "\n")
        }
        let cause = report.mainCause ?? .unknown
        var lines = ["\(cause.title). \(cause.advice)"]
        if !holders.isEmpty { lines.append("사용 중인 프로그램: " + holders.map(\.name).joined(separator: ", ")) }
        if let f = report.failures.first(where: { $0.cause == cause }) { lines.append("막힌 곳: \(f.path) (오류 \(f.code))") }
        if let adminMessage { lines.append(adminMessage) }
        return lines.joined(separator: "\n")
    }
}
