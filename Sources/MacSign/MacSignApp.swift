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
            CommandGroup(replacing: .appInfo) {
                Button("About MacSign") { showAboutPanel() }
            }
            CommandGroup(replacing: .newItem) {
                Button("Open…") { model.chooseFile() }
                    .keyboardShortcut("o")
                    .disabled(model.isSigning)
            }
        }
    }
}

@MainActor
private func showAboutPanel() {
    let centered = NSMutableParagraphStyle()
    centered.alignment = .center
    let link = NSAttributedString(
        string: "github.com/mgax/macsign",
        attributes: [
            .link: URL(string: "https://github.com/mgax/macsign#readme")!,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: centered,
        ])
    NSApplication.shared.orderFrontStandardAboutPanel(options: [.credits: link])
    NSApplication.shared.activate()
}
