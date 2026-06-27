import SwiftUI

struct ComposeView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var showCcBcc = false
    @State private var subject = ""
    @State private var messageBody = ""
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("new message").font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(Theme.lineSoft)
            VStack(spacing: 0) {
                field("to", text: $to, trailing: {
                    if !showCcBcc {
                        Button("cc/bcc") { showCcBcc = true }.buttonStyle(.plain).font(Theme.mono(11)).foregroundStyle(config.accent)
                    }
                })
                if showCcBcc {
                    Divider().overlay(Theme.lineSoft).padding(.leading, 16)
                    field("cc", text: $cc)
                    Divider().overlay(Theme.lineSoft).padding(.leading, 16)
                    field("bcc", text: $bcc)
                }
                Divider().overlay(Theme.lineSoft).padding(.leading, 16)
                field("subject", text: $subject)
            }
            Divider().overlay(Theme.lineSoft)
            TextEditor(text: $messageBody).font(Theme.mono(12.5)).foregroundStyle(Theme.body)
                .scrollContentBackground(.hidden).padding(12).frame(minHeight: 200)
            Divider().overlay(Theme.lineSoft)
            HStack {
                Button {
                    state.send(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                               inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                               threadGmailId: state.composeSeed.threadGmailId)
                    dismiss()
                } label: {
                    HStack(spacing: 6) { Image(systemName: "paperplane.fill"); Text("send").font(Theme.mono(12, .medium)) }
                }
                .buttonStyle(.borderedProminent).tint(config.accent).keyboardShortcut(.return, modifiers: .command)
                Menu {
                    ForEach(SnoozePreset.allCases) { p in
                        Button {
                            state.scheduleSend(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                                               inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                                               threadGmailId: state.composeSeed.threadGmailId, at: p.date())
                            dismiss()
                        } label: { Label(p.label, systemImage: p.icon) }
                    }
                } label: { Image(systemName: "clock") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Send later")
                Button {
                    state.saveDraft(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                                    inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                                    threadGmailId: state.composeSeed.threadGmailId)
                    dismiss()
                } label: { Text("save draft").font(Theme.mono(12, .medium)) }
                .buttonStyle(.plain).foregroundStyle(Theme.muted)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: 560, height: 480)
        .background(Theme.elevated)
        .onAppear {
            guard !loaded else { return }
            to = state.composeSeed.to; cc = state.composeSeed.cc; bcc = state.composeSeed.bcc
            subject = state.composeSeed.subject; messageBody = state.composeSeed.body
            showCcBcc = !cc.isEmpty || !bcc.isEmpty; loaded = true
        }
    }

    @ViewBuilder
    private func field<T: View>(_ label: String, text: Binding<String>, @ViewBuilder trailing: () -> T = { EmptyView() }) -> some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.mono(11)).foregroundStyle(Theme.faint).frame(width: 52, alignment: .leading)
            TextField("", text: text).textFieldStyle(.plain).font(Theme.mono(12.5))
            trailing()
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }
}
