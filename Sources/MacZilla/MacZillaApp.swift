import SwiftUI
import AppKit

@main
struct MacZillaApp: App {
    @State private var state = AppState()
    private let settings = AppSettings.shared

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        AppSettings.shared.applyAppearance()
    }

    static func showAbout() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info["CFBundleVersion"] as? String ?? ""
        let versionLine = build.isEmpty ? version : "\(version) (build \(build))"
        let credits = NSMutableAttributedString(
            string: "Autor: Grzegorz Miskiewicz\nWersja: \(versionLine)\nwww.avatec.pl",
            attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor])
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        credits.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: credits.length))
        let link = (credits.string as NSString).range(of: "www.avatec.pl")
        credits.addAttribute(.link, value: URL(string: "https://www.avatec.pl")!, range: link)
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: "MacZilla",
            .applicationVersion: versionLine,
            .version: "",
            .credits: credits,
        ])
    }

    var body: some Scene {
        WindowGroup("MacZilla") {
            ContentView().environment(state)
                .environment(\.locale, settings.locale)
        }
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("O programie MacZilla") { Self.showAbout() }
            }
            CommandMenu("Panele") {
                Button("Przełącz panel") { state.active = state.active == .left ? .right : .left }
                    .keyboardShortcut("\t", modifiers: .option)
                Button("Odśwież") { Task { await state.activePanel.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
                Button("Katalog nadrzędny") { Task { await state.activePanel.goUp() } }
                    .keyboardShortcut(.upArrow, modifiers: .command)
                Divider()
                Button("Menedżer serwerów…") { state.openSiteManager() }
                    .keyboardShortcut("k", modifiers: .command)
                Toggle("Pokaż ukryte pliki", isOn: Binding(
                    get: { state.showHidden },
                    set: { state.setShowHidden($0) }
                ))
                .keyboardShortcut(".", modifiers: [.command, .shift])
                Toggle("Synchroniczne przeglądanie katalogów", isOn: Binding(
                    get: { state.isSyncBrowsingEnabled },
                    set: { state.setSyncBrowsing($0) }
                ))
                .keyboardShortcut("s", modifiers: [.command, .option])
            }
        }
        Settings {
            SettingsView().environment(state).environment(\.locale, settings.locale)
        }
    }
}
