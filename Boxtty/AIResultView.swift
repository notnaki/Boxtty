import SwiftUI

struct AIResultView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(config.accent)
                Text(state.aiKind.title.lowercased()).font(Theme.mono(14, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider().overlay(Theme.lineSoft)

            ScrollView {
                if state.aiLoading {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("thinking…").font(Theme.mono(12)).foregroundStyle(Theme.muted) }
                        .frame(maxWidth: .infinity).padding(40)
                } else {
                    Text(state.aiResult ?? "")
                        .font(Theme.mono(12.5)).foregroundStyle(Theme.body).lineSpacing(5)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                }
            }

            Divider().overlay(Theme.lineSoft)
            HStack {
                if let r = state.aiResult, !state.aiLoading {
                    Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(r, forType: .string) } label: {
                        Text("copy").font(Theme.mono(12)).foregroundStyle(Theme.muted)
                    }.buttonStyle(.plain)
                }
                if let tid = state.aiThreadId, let t = state.threads.first(where: { $0.id == tid }), !state.aiLoading {
                    Button { state.runAI(state.aiKind, t) } label: {
                        HStack(spacing: 4) { Image(systemName: "arrow.clockwise").font(.system(size: 10)); Text("regenerate") }
                            .font(Theme.mono(12)).foregroundStyle(Theme.muted)
                    }.buttonStyle(.plain).padding(.leading, 12)
                }
                Spacer()
                if state.aiKind == .smartReply, !state.aiLoading, state.aiResult != nil {
                    Button { state.useAIReply() } label: {
                        HStack(spacing: 6) { Image(systemName: "arrowshape.turn.up.left"); Text("use as reply").font(Theme.mono(12, .medium)) }
                    }.buttonStyle(.borderedProminent).tint(config.accent)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 460, height: 440).background(Theme.surface)
    }
}
