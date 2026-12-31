import SwiftUI

@main
struct TrashFixApp: App {
    @StateObject private var model = TrashModel()

    var body: some Scene {
        Window("말끔", id: "main") {
            RootView()
                .environmentObject(model)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 920, height: 620)
        .commands {
            CommandGroup(after: .toolbar) {
                Button("새로 고침") { model.refresh() }.keyboardShortcut("r").disabled(model.isBusy)
            }
        }
    }
}
