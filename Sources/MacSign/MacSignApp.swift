import SwiftUI

@main
struct MacSignApp: App {
    @StateObject private var model = SigningModel()

    var body: some Scene {
        Window("MacSign", id: "main") {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.open($0) }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.chooseFile() }
                    .keyboardShortcut("o")
                    .disabled(model.isSigning)
            }
        }
    }
}
