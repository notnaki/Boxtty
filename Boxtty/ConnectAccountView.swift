import SwiftUI

struct ConnectAccountView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("connect gmail").font(Theme.mono(15, .semibold)).foregroundStyle(Theme.text)
            Text("sign in with Google in your browser. boxtty exchanges the code on a local loopback (PKCE) and stores the token in ~/.config/boxtty — no password ever touches the app.")
                .font(Theme.mono(11.5)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Image(systemName: "lock.shield").font(.system(size: 11)).foregroundStyle(config.accent)
                Text("scope: full mail access (read, modify, send)").font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
            }
            if state.isConnected, let acc = state.accounts.first {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill").foregroundStyle(config.accent)
                    Text("connected as \(acc.email)").font(Theme.mono(11.5)).foregroundStyle(Theme.body)
                }
            }
            HStack {
                if state.isConnected {
                    Button("disconnect") { state.disconnect() }.buttonStyle(.plain).font(Theme.mono(11.5)).foregroundStyle(Theme.muted)
                }
                Spacer()
                Button("close") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.plain).font(Theme.mono(11.5)).foregroundStyle(Theme.muted)
                Button { state.connectGmail() } label: {
                    HStack(spacing: 6) {
                        if state.connecting { ProgressView().controlSize(.small) }
                        Text(state.connecting ? "waiting for browser…" : "sign in with Google").font(Theme.mono(12, .medium))
                    }
                }
                .buttonStyle(.borderedProminent).tint(config.accent).disabled(state.connecting)
            }
        }
        .padding(24).frame(width: 460).background(Theme.surface)
    }
}
