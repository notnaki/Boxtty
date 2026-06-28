import SwiftUI

/// Pending "send later" messages, with the option to cancel (returns to nothing — the
/// message is dropped). Fired automatically by AppState's scheduler when due.
struct ScheduledView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("scheduled").font(Theme.mono(15, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider().overlay(Theme.lineSoft)
            if state.scheduled.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "clock").font(.system(size: 24, weight: .light)).foregroundStyle(Theme.faint)
                    Text("nothing scheduled").font(Theme.mono(13)).foregroundStyle(Theme.muted)
                    Text("use the clock next to send to schedule a message.").font(Theme.mono(11)).foregroundStyle(Theme.faint)
                }.padding(40).frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(state.scheduled.sorted { $0.sendAt < $1.sendAt }) { item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.to.isEmpty ? "(no recipient)" : item.to).font(Theme.mono(12, .medium)).foregroundStyle(Theme.text).lineLimit(1)
                                    Text(item.subject.isEmpty ? "(no subject)" : item.subject).font(Theme.mono(11.5)).foregroundStyle(Theme.body).lineLimit(1)
                                    Text(fullTime(item.sendAt)).font(Theme.mono(10.5)).foregroundStyle(config.accent)
                                }
                                Spacer(minLength: 8)
                                Button { state.sendScheduledNow(item.id) } label: {
                                    Text("send now").font(Theme.mono(11)).foregroundStyle(config.accent)
                                }.buttonStyle(.plain).disabled(!state.isConnected)
                                Button { state.cancelScheduled(item.id) } label: {
                                    Text("cancel").font(Theme.mono(11)).foregroundStyle(Theme.muted)
                                }.buttonStyle(.plain).padding(.leading, 8)
                            }
                            .padding(.horizontal, 18).padding(.vertical, 11)
                            Divider().overlay(Theme.lineSoft)
                        }
                    }
                }
            }
        }
        .frame(width: 440, height: 380).background(Theme.surface)
    }

    private func fullTime(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "EEE MMM d · h:mm a"; return f.string(from: d)
    }
}
