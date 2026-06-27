import SwiftUI

@main
struct BoxttyApp: App {
    @StateObject private var state = AppState()
    @StateObject private var config = Config()

    init() {
        if CommandLine.arguments.contains("--selfcheck") {
            MainActor.assumeIsolated { SelfCheck.run() }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
                .environmentObject(config)
                .frame(minWidth: 880, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Message") { state.compose() }.keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { state.settingsOpen = true }.keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Go") {
                Button("Command Palette") { state.paletteOpen.toggle() }.keyboardShortcut("k", modifiers: .command)
                Button("All Inboxes") { state.scope = .allInboxes; state.back() }.keyboardShortcut("0", modifiers: .command)
                Button("Toggle Sidebar") { state.sidebarCollapsed.toggle() }.keyboardShortcut("b", modifiers: .command)
                Button("Toggle Density") { config.compact.toggle() }.keyboardShortcut("d", modifiers: [.command, .shift])
                Divider()
                Button("Back to List") { state.back() }.keyboardShortcut("[", modifiers: .command)
            }
            CommandMenu("Panes") {
                Button("Split (open cursor in new pane)") { state.split() }.keyboardShortcut("d", modifiers: .command)
                Button("Close Pane") { state.closePane() }.keyboardShortcut("w", modifiers: [.command, .shift])
                Button("Focus Next Pane") { state.focusNextPane() }.keyboardShortcut("]", modifiers: .command)
            }
        }
    }
}
