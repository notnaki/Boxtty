import SwiftUI

struct NewLabelView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("new label").font(Theme.mono(14, .semibold)).foregroundStyle(Theme.text)
            TextField("label name", text: $name).textFieldStyle(.plain).font(Theme.mono(12))
                .padding(8).background(Theme.surface2, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.lineSoft, lineWidth: 1)).frame(width: 280)
            HStack {
                Spacer()
                Button("cancel") { dismiss() }.buttonStyle(.plain).foregroundStyle(Theme.muted).font(Theme.mono(11.5)).keyboardShortcut(.cancelAction)
                Button("create & apply") { state.applyNewLabel(name); dismiss() }
                    .buttonStyle(.borderedProminent).tint(config.accent).font(Theme.mono(12, .medium))
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 320).background(Theme.surface)
    }
}
