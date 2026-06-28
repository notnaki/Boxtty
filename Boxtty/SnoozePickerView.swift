import SwiftUI

struct SnoozePickerView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss
    @State private var date = Date().addingTimeInterval(3600)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("snooze until").font(Theme.mono(14, .semibold)).foregroundStyle(Theme.text)
            DatePicker("", selection: $date, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                .labelsHidden().datePickerStyle(.graphical).frame(width: 320).tint(config.accent)
            HStack {
                Spacer()
                Button("cancel") { dismiss() }.buttonStyle(.plain).foregroundStyle(Theme.muted).font(Theme.mono(11.5))
                Button("snooze") {
                    if let id = state.snoozePickerFor { state.snooze(id, until: date) }
                    dismiss()
                }.buttonStyle(.borderedProminent).tint(config.accent).font(Theme.mono(12, .medium))
            }
        }
        .padding(20).frame(width: 360).background(Theme.surface)
    }
}
