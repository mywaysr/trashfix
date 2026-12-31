#if DEBUG
import AppKit
import SwiftUI

/// 개발용 화면 시험. `-TrashFixTour <저장 폴더>`로 실행하면 앱이 자기 화면을 PNG로 저장한다.
/// 실제 삭제는 `-TrashFixTestRoots`로 시험용 폴더를 지정했을 때만 진행한다. Release 빌드에는 없다.
@MainActor
enum DebugTour {
    static func runIfAsked(_ model: TrashModel) async {
        guard let dir = UserDefaults.standard.string(forKey: "TrashFixTour") else { return }
        await settle(model)
        save(NSApp.windows.first { $0.isVisible }?.contentView, dir + "/1.png")
        if let roots = UserDefaults.standard.string(forKey: "TrashFixTestRoots")?.split(separator: ":").map(String.init),
           !model.allItems.isEmpty, model.allItems.allSatisfy({ roots.contains($0.root.path) }) {
            model.toggleAll()
            try? await Task.sleep(for: .milliseconds(400))
            save(NSApp.windows.first { $0.isVisible }?.contentView, dir + "/2.png")
            let sheet = NSHostingView(rootView: ConfirmView(items: model.selectedItems) { _ in })
            sheet.frame.size = sheet.fittingSize
            save(sheet, dir + "/3.png")
            model.delete(model.selectedItems)
            try? await Task.sleep(for: .milliseconds(200))
            await settle(model)
            save(NSApp.windows.first { $0.isVisible }?.contentView, dir + "/4.png")
        }
        NSApp.terminate(nil)
    }

    private static func settle(_ model: TrashModel) async {
        for _ in 0..<100 where model.isBusy || !model.loaded { try? await Task.sleep(for: .milliseconds(100)) }
        try? await Task.sleep(for: .milliseconds(500))
    }

    private static func save(_ view: NSView?, _ path: String) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
