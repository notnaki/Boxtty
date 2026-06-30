import SwiftUI
import UniformTypeIdentifiers

struct ComposeView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    private func close() { state.composeOpen = false }

    @State private var to = ""
    @State private var cc = ""
    @State private var bcc = ""
    @State private var showCcBcc = false
    @State private var subject = ""
    @State private var messageBody = ""
    @State private var loaded = false
    @State private var from = ""
    @State private var attachments: [OutgoingAttachment] = []
    @State private var importing = false
    @State private var initialBody = ""
    @State private var confirmDiscard = false
    @State private var preview = false
    @State private var showSchedulePicker = false
    @State private var scheduleDate = Date().addingTimeInterval(3600)
    @FocusState private var bodyFocused: Bool

    private var snippets: [String] { config.composeSnippets }
    private func attach(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        attachments.append(OutgoingAttachment(filename: url.lastPathComponent, mimeType: mime, data: data))
    }
    // Gmail's ~25 MB cap is on the WHOLE message AFTER base64, which inflates attachment bytes by ~4/3,
    // so the raw-bytes ceiling is ~18 MB. Block the send before Gmail bounces it.
    private static let attachmentLimit = 18 * 1024 * 1024
    private var attachmentBytes: Int { attachments.reduce(0) { $0 + $1.data.count } }
    private var withinAttachmentLimit: Bool { attachmentBytes <= Self.attachmentLimit }
    // need a recipient, and every typed address (to/cc/bcc) must look valid — catches typos before a silent bounce
    private var canSend: Bool {
        !to.trimmingCharacters(in: .whitespaces).isEmpty
            && [to, cc, bcc].allSatisfy(ContactBook.recipientsValid)
            && withinAttachmentLimit
    }

    var body: some View {
        ZStack {
        Color.black.opacity(0.45).ignoresSafeArea().onTapGesture { tryClose() }   // click the backdrop to dismiss
        VStack(spacing: 0) {
            HStack {
                Text("new message").font(Theme.mono(13, .semibold)).foregroundStyle(Theme.text)
                if state.accounts.count > 1 && state.composeSeed.threadGmailId == nil {
                    Picker("", selection: $from) {
                        ForEach(state.accounts) { a in Text(a.email).tag(a.email) }
                    }.labelsHidden().font(Theme.mono(11)).frame(maxWidth: 220)
                }
                Spacer()
                Button { tryClose() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            Divider().overlay(Theme.lineSoft)
            VStack(spacing: 0) {
                RecipientField(label: "to", text: $to, autofocus: state.composeSeed.to.isEmpty) {
                    if !showCcBcc {
                        Button("cc/bcc") { showCcBcc = true }.buttonStyle(.plain).font(Theme.mono(11)).foregroundStyle(config.accent)
                    }
                }.zIndex(3)
                if showCcBcc {
                    Divider().overlay(Theme.lineSoft).padding(.leading, 16)
                    RecipientField(label: "cc", text: $cc).zIndex(2)
                    Divider().overlay(Theme.lineSoft).padding(.leading, 16)
                    RecipientField(label: "bcc", text: $bcc).zIndex(1)
                }
                Divider().overlay(Theme.lineSoft).padding(.leading, 16)
                field("subject", text: $subject)
            }
            .zIndex(10)   // keep recipient dropdowns above the snippet bar + body below
            Divider().overlay(Theme.lineSoft)
            // shorthand snippet bar
            HStack(spacing: 6) {
                ForEach(snippets, id: \.self) { s in
                    Button { insert(s) } label: {
                        Text(s.trimmingCharacters(in: .whitespaces)).font(Theme.mono(10.5))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.surface2.opacity(0.6), in: Capsule())
                    }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                }
                Spacer()
                if config.markdownCompose {
                    Button { preview.toggle() } label: {
                        Image(systemName: preview ? "pencil" : "eye").font(.system(size: 12)).foregroundStyle(preview ? config.accent : Theme.muted)
                    }.buttonStyle(.plain).help(preview ? "edit" : "preview markdown")
                }
                Button { importing = true } label: {
                    Image(systemName: "paperclip").font(.system(size: 12)).foregroundStyle(Theme.muted)
                }.buttonStyle(.plain).help("attach files (⌘⇧A)").keyboardShortcut("a", modifiers: [.command, .shift])
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            if !attachments.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(attachments, id: \.self) { a in
                            HStack(spacing: 5) {
                                Image(systemName: "doc").font(.system(size: 9))
                                Text(a.filename).font(Theme.mono(10)).lineLimit(1)
                                Text(humanSize(a.data.count)).font(Theme.mono(9)).foregroundStyle(Theme.faint)
                                Button { attachments.removeAll { $0 == a } } label: { Image(systemName: "xmark").font(.system(size: 8)) }.buttonStyle(.plain)
                            }
                            .foregroundStyle(Theme.body)
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }.padding(.horizontal, 14)
                }
                .padding(.bottom, 6)
            }
            Divider().overlay(Theme.lineSoft)
            if preview {
                ScrollView {
                    Text((try? AttributedString(markdown: messageBody, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(messageBody))
                        .font(Theme.mono(12.5)).foregroundStyle(Theme.body).lineSpacing(4)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12)
                }.frame(minHeight: 200)
            } else {
                TextEditor(text: $messageBody).font(Theme.mono(12.5)).foregroundStyle(Theme.body)
                    .scrollContentBackground(.hidden).padding(12).frame(minHeight: 200).focused($bodyFocused)
            }
            Divider().overlay(Theme.lineSoft)
            HStack {
                Button {
                    state.send(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                               inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                               threadGmailId: state.composeSeed.threadGmailId, from: from, attachments: attachments)
                    close()
                } label: {
                    HStack(spacing: 6) { Image(systemName: "paperplane.fill"); Text("send").font(Theme.mono(12, .medium)) }
                }
                .buttonStyle(.borderedProminent).tint(config.accent).keyboardShortcut(.return, modifiers: .command)
                .disabled(!canSend)
                if let gid = state.composeSeed.threadGmailId {   // replies/forwards within a thread: send & archive it
                    Button {
                        state.send(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                                   inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                                   threadGmailId: gid, from: from, attachments: attachments, reloadAfter: false)  // don't let the reply-reload race the archive
                        state.archiveByGmailId(gid)
                        close()
                    } label: {
                        HStack(spacing: 5) { Image(systemName: "archivebox.fill").font(.system(size: 10)); Text("send & archive").font(Theme.mono(11.5)) }
                    }
                    .buttonStyle(.plain).foregroundStyle(canSend ? Theme.muted : Theme.faint)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
                    .disabled(!canSend).help("Send this reply and archive the conversation")
                }
                if !withinAttachmentLimit {
                    Text("attachments too large — Gmail caps messages at 25 MB").font(Theme.mono(10.5)).foregroundStyle(.red.opacity(0.8))
                } else if !to.trimmingCharacters(in: .whitespaces).isEmpty && !canSend {
                    Text("check the address").font(Theme.mono(10.5)).foregroundStyle(.red.opacity(0.8))
                }
                Button { showSchedulePicker = true } label: {
                    Image(systemName: "clock").font(.system(size: 14)).foregroundStyle(Theme.muted).frame(width: 30, height: 30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Send later")
                .popover(isPresented: $showSchedulePicker, arrowEdge: .top) {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(SnoozePreset.allCases) { p in
                            Button { sched(p.date()) } label: { Label(p.label, systemImage: p.icon).font(Theme.mono(11.5)).foregroundStyle(Theme.body) }.buttonStyle(.plain)
                        }
                        Divider().overlay(Theme.lineSoft)
                        DatePicker("", selection: $scheduleDate, in: Date()..., displayedComponents: [.date, .hourAndMinute]).labelsHidden().datePickerStyle(.compact)
                        Button("schedule send") { sched(scheduleDate) }.buttonStyle(.borderedProminent).tint(config.accent).font(Theme.mono(11.5, .medium))
                    }.padding(14).frame(width: 230)
                }
                Button {
                    state.saveDraft(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                                    inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                                    threadGmailId: state.composeSeed.threadGmailId, from: from, attachments: attachments)
                    close()
                } label: { Text("save draft").font(Theme.mono(12, .medium)) }
                .buttonStyle(.plain).foregroundStyle(Theme.muted)
                Spacer()
                Button { tryClose() } label: { Image(systemName: "trash") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
        .frame(width: 560, height: 520)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: config.radius + 2, style: .continuous))
        .shadow(color: .black.opacity(0.35), radius: 20, y: 10)
        .onExitCommand { tryClose() }
        .confirmationDialog("Discard this message?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { close() }
            Button("Keep editing", role: .cancel) {}
        }
        .onChange(of: state.composeSeed.attachments) {
            for a in state.composeSeed.attachments where !attachments.contains(a) { attachments.append(a) }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            (try? result.get())?.forEach(attach)
        }
        .dropDestination(for: URL.self) { urls, _ in   // drag files from Finder onto the compose window
            urls.forEach(attach); return !urls.isEmpty
        }
        .onAppear {
            guard !loaded else { return }
            to = state.composeSeed.to; cc = state.composeSeed.cc; bcc = state.composeSeed.bcc
            subject = state.composeSeed.subject; messageBody = state.composeSeed.body
            showCcBcc = !cc.isEmpty || !bcc.isEmpty; from = state.composeSeed.fromEmail ?? state.accounts.first?.email ?? ""; initialBody = messageBody; attachments = state.composeSeed.attachments; loaded = true
            if !to.isEmpty { bodyFocused = true }
        }
        }
    }

    private var hasContent: Bool {
        !to.isEmpty || !subject.isEmpty || !attachments.isEmpty || messageBody != initialBody
    }
    private func tryClose() { if hasContent { confirmDiscard = true } else { close() } }
    private func sched(_ date: Date) {
        state.scheduleSend(to: to, subject: subject, body: messageBody, cc: cc, bcc: bcc,
                           inReplyTo: state.composeSeed.inReplyTo, references: state.composeSeed.references,
                           threadGmailId: state.composeSeed.threadGmailId, at: date)
        showSchedulePicker = false; close()
    }

    /// Append a snippet (TextEditor has no caret binding before macOS 15).
    // ponytail: append-at-end; switch to TextSelection insertion if we ever bump the target to 15+
    private func insert(_ s: String) {
        let sep = messageBody.isEmpty || messageBody.hasSuffix("\n") || messageBody.hasSuffix(" ") ? "" : "\n"
        messageBody += sep + s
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

/// A recipient field with remembered-contact autocomplete (matches name or email).
private struct RecipientField<Trailing: View>: View {
    let label: String
    @Binding var text: String
    var autofocus = false
    @ViewBuilder var trailing: () -> Trailing
    @FocusState private var focused: Bool
    @State private var sel = 0

    init(label: String, text: Binding<String>, autofocus: Bool = false, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }) {
        self.label = label; self._text = text; self.autofocus = autofocus; self.trailing = trailing
    }

    private var tokens: [String] { text.components(separatedBy: ",") }
    private var token: String { (tokens.last ?? "").trimmingCharacters(in: .whitespaces) }
    private var entered: Set<String> {
        Set(tokens.dropLast().map { ContactBook.parse($0).email.lowercased() }.filter { !$0.isEmpty })
    }
    private var matches: [Contact] { focused ? ContactBook.shared.suggest(token, excluding: entered) : [] }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(Theme.mono(11)).foregroundStyle(Theme.faint).frame(width: 52, alignment: .leading)
            TextField("", text: $text).textFieldStyle(.plain).font(Theme.mono(12.5)).focused($focused)
                .onAppear { if autofocus { DispatchQueue.main.async { focused = true } } }   // overlay has no auto-focus; grab it for a new message
                .onChange(of: token) { sel = 0 }
                .onKeyPress(.downArrow) { guard !matches.isEmpty else { return .ignored }; sel = min(sel + 1, matches.count - 1); return .handled }
                .onKeyPress(.upArrow)   { guard !matches.isEmpty else { return .ignored }; sel = max(sel - 1, 0); return .handled }
                .onKeyPress(.return)    { guard !matches.isEmpty else { return .ignored }; complete(matches[sel]); return .handled }
                .onKeyPress(.tab)       { guard !matches.isEmpty else { return .ignored }; complete(matches[sel]); return .handled }
            trailing()
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
        .overlay(alignment: .topLeading) {
            if !matches.isEmpty { dropdown.offset(x: 60, y: 34) }
        }
    }

    private var dropdown: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(matches.enumerated()), id: \.element.id) { i, c in
                HStack(spacing: 8) {
                    if !c.name.isEmpty {
                        Text(c.name).font(Theme.mono(11.5)).foregroundStyle(Theme.body)
                    }
                    Text(c.email).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(i == sel ? Theme.accountTint(0).opacity(0.18) : .clear)
                .contentShape(Rectangle())
                .onTapGesture { complete(c) }
            }
        }
        .frame(width: 320, alignment: .leading)
        .background(Theme.elevated, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.lineSoft, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 12, y: 6)
    }

    private func complete(_ c: Contact) {
        var parts = text.components(separatedBy: ",")
        parts[parts.count - 1] = " \(c.formatted)"
        text = parts.joined(separator: ",") + ", "
        sel = 0
    }
}
