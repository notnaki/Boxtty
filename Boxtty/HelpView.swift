import SwiftUI

struct HelpView: View {
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    private var rows: [(String, String)] {
        var r: [(String, String)] = Config.keyActions.map { (config.keymap[$0.0] ?? "", $0.1) }
        r += [
            ("↑ / ↓", "move up / down"), ("⏎", "open"), ("⎋", "back / clear selection"),
            ("⌥← / ⌥→", "switch account"), ("g then i/s/e/d/a/z/t", "go to folder"),
            ("/", "search"), ("⌘K", "command palette"), ("⌘A", "select all"), ("⌘R", "refresh"),
            ("⌘N", "new message"), ("⌘B", "toggle sidebar"), ("⌘0", "all inboxes"),
            ("⌫", "trash"), ("⇧⌘D", "density"), ("⌘Z", "undo"), ("⌘,", "settings"),
            ("swipe ⟷", "switch account"),
            ("⌘1–9", "jump to account"), ("⌘F", "search"), ("gg / G", "top / bottom"),
            ("Tab / ⇧Tab", "cycle panes"), ("⌘D", "split pane"), ("⌘[ / ⌘]", "back / next pane"),
            ("⇧⌘W", "close pane"), ("⌘⇧A", "attach (compose)"), ("⌘⏎", "send (compose)"),
            ("?", "this help"),
        ]
        return r
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("keyboard shortcuts").font(Theme.mono(14, .semibold)).foregroundStyle(Theme.text)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 7) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        Text(row.1).font(Theme.mono(11.5)).foregroundStyle(Theme.body)
                        Spacer(minLength: 8)
                        Text(row.0).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            HStack { Spacer(); Button("close") { dismiss() }.buttonStyle(.plain).foregroundStyle(Theme.muted).font(Theme.mono(11.5)).keyboardShortcut(.cancelAction) }
        }
        .padding(20).frame(width: 520).background(Theme.surface)
    }
}
