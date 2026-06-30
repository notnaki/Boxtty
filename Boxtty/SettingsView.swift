import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject var config: Config
    @EnvironmentObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var sigAccount = ""   // "" = global default; else an account email
    @State private var addAccount = false

    private let presets: [(String, Color)] = [
        ("blue", Color(hex: 0x2F5BF1)), ("amber", Color(hex: 0xE08A2B)), ("green", Color(hex: 0x3FB36B)),
        ("violet", Color(hex: 0x8B5CF6)), ("red", Color(hex: 0xE0533B)), ("cyan", Color(hex: 0x2BB6C8)),
    ]

    private var labelsBinding: Binding<String> {
        Binding(
            get: { config.aiLabels.joined(separator: ", ") },
            set: { config.aiLabels = $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        )
    }
    private var sigBinding: Binding<String> {
        Binding(
            get: { sigAccount.isEmpty ? config.signature : (config.signatures[sigAccount.lowercased()] ?? "") },
            set: { if sigAccount.isEmpty { config.signature = $0 } else { config.signatures[sigAccount.lowercased()] = $0 } }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("settings").font(Theme.mono(15, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 24).padding(.vertical, 16)
            Divider().overlay(Theme.lineSoft)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    section("appearance") {
                        row("theme") {
                            Picker("", selection: $config.mode) {
                                Text("system").tag(Config.Mode.system); Text("light").tag(Config.Mode.light); Text("dark").tag(Config.Mode.dark)
                            }.pickerStyle(.segmented).labelsHidden().frame(width: 220)
                        }
                        row("accent") {
                            HStack(spacing: 8) {
                                ForEach(presets, id: \.0) { name, color in
                                    Button { config.accent = color } label: {
                                        Circle().fill(color).frame(width: 18, height: 18)
                                            .overlay(Circle().stroke(Theme.text, lineWidth: sameColor(color) ? 2 : 0))
                                    }.buttonStyle(.plain).help(name)
                                }
                                ColorPicker("", selection: $config.accent, supportsOpacity: false)
                                    .labelsHidden().frame(width: 18, height: 18).help("custom colour")
                            }
                        }
                        row("density") {
                            Picker("", selection: $config.compact) { Text("comfortable").tag(false); Text("compact").tag(true) }
                                .pickerStyle(.segmented).labelsHidden().frame(width: 220)
                        }
                        row("radius") {
                            HStack(spacing: 10) {
                                Slider(value: $config.radius, in: 0...20).frame(width: 180).tint(config.accent)
                                Text("\(Int(config.radius))").font(Theme.mono(11)).foregroundStyle(Theme.muted)
                            }
                        }
                        row("font") {
                            Picker("", selection: $config.fontDesign) {
                                Text("mono").tag("monospaced"); Text("sans").tag("sans")
                                Text("rounded").tag("rounded"); Text("serif").tag("serif")
                            }.pickerStyle(.segmented).labelsHidden().frame(width: 280)
                        }
                    }

                    section("accounts") {
                        ForEach(state.accounts) { a in
                            HStack(spacing: 10) {
                                Circle().fill(Theme.accountTint(a.id)).frame(width: 20, height: 20)
                                    .overlay(Text(a.avatarInitials).font(Theme.mono(8, .bold)).foregroundStyle(.white))
                                Text(a.email).font(Theme.mono(12)).foregroundStyle(Theme.body)
                                Spacer()
                            }
                        }
                        Button { addAccount = true } label: {
                            Label("add account", systemImage: "plus").font(Theme.mono(12))
                        }.buttonStyle(.bordered).tint(config.accent)
                    }

                    section("mail") {
                        toggleRow("mark read on open", $config.markReadOnOpen, "open a message and it's marked read")
                        toggleRow("dark email", $config.darkEmail, "blend HTML mail into the dark UI (off = white paper card)")
                        toggleRow("block remote images", $config.blockRemoteImages, "hide tracking pixels and remote images until you tap show images")
                    }

                    section("notifications") {
                        toggleRow("notify on new mail", $config.notifyOnArrival, "desktop notification when mail arrives and boxtty is in the background")
                        if config.notifyOnArrival {
                            ForEach(state.accounts) { a in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(a.email).font(Theme.mono(11)).foregroundStyle(Theme.muted)
                                    HStack(spacing: 6) {
                                        ForEach(Config.categories, id: \.self) { cat in
                                            let on = config.notifyEnabled(a.email, cat)
                                            Button { config.setNotify(a.email, cat, !on) } label: {
                                                Text(cat).font(Theme.mono(10))
                                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                                    .background(on ? config.accent.opacity(0.18) : Theme.surface2, in: Capsule())
                                                    .foregroundStyle(on ? config.accent : Theme.faint)
                                                    .overlay(Capsule().stroke(on ? config.accent.opacity(0.4) : Theme.lineSoft, lineWidth: 1))
                                            }.buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                            if state.accounts.isEmpty {
                                Text("connect an account to pick categories per account").font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                            }
                        }
                    }

                    section("compose") {
                        toggleRow("markdown formatting", $config.markdownCompose, "compile **bold** *italic* [links](url) `code` to HTML on send")
                        row("undo send") {
                            HStack(spacing: 10) {
                                Slider(value: Binding(get: { Double(config.undoSendSeconds) }, set: { config.undoSendSeconds = Int($0) }), in: 0...30, step: 1)
                                    .frame(width: 180).tint(config.accent)
                                Text(config.undoSendSeconds == 0 ? "off" : "\(config.undoSendSeconds)s").font(Theme.mono(11)).foregroundStyle(Theme.muted)
                            }
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("signature").font(Theme.mono(12)).foregroundStyle(Theme.muted)
                                Spacer()
                                if state.isConnected && state.accounts.count >= 1 {
                                    Picker("", selection: $sigAccount) {
                                        Text("default").tag("")
                                        ForEach(state.accounts) { a in Text(a.email).tag(a.email) }
                                    }.labelsHidden().font(Theme.mono(11)).frame(maxWidth: 220)
                                }
                            }
                            TextEditor(text: sigBinding)
                                .font(Theme.mono(12)).foregroundStyle(Theme.body).scrollContentBackground(.hidden)
                                .frame(height: 70).padding(8)
                                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.lineSoft, lineWidth: 1))
                            if !sigAccount.isEmpty {
                                Text("overrides the default for \(sigAccount)").font(Theme.mono(10)).foregroundStyle(Theme.faint)
                            }
                        }
                    }

                    section("sync") {
                        toggleRow("instant push (IMAP IDLE)", $config.syncIdle, "new mail appears instantly; off = poll only")
                        toggleRow("cache all on connect", $config.cacheAllOnConnect, "download the whole inbox after connecting so search and tabs are complete")
                        row("cache all mail") {
                            Button(state.caching ? "caching…" : "cache now") { state.cacheAllMail() }
                                .buttonStyle(.bordered).tint(config.accent).disabled(state.caching || !state.isConnected)
                                .font(Theme.mono(11))
                        }
                        row("poll every") {
                            HStack(spacing: 10) {
                                Slider(value: Binding(get: { Double(config.pollSeconds) }, set: { config.pollSeconds = Int($0) }), in: 10...120, step: 5)
                                    .frame(width: 180).tint(config.accent)
                                Text("\(config.pollSeconds)s").font(Theme.mono(11)).foregroundStyle(Theme.muted)
                            }
                        }
                    }

                    section("keyboard") {
                        ForEach(Config.keyActions, id: \.0) { action, title in
                            HStack(spacing: 14) {
                                Text(title).font(Theme.mono(12)).foregroundStyle(Theme.muted).frame(width: 130, alignment: .leading)
                                TextField("", text: Binding(
                                    get: { config.keymap[action] ?? "" },
                                    set: { config.keymap[action] = String($0.suffix(1)) }
                                ))
                                .textFieldStyle(.plain).font(Theme.mono(12, .semibold)).multilineTextAlignment(.center)
                                .frame(width: 36).padding(.vertical, 3)
                                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
                                .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.lineSoft, lineWidth: 1))
                                Spacer()
                            }
                        }
                    }

                    section("ai assist") {
                        row("provider") {
                            Picker("", selection: $config.aiProvider) {
                                ForEach(AIProvider.allCases) { Text($0.title).tag($0.rawValue) }
                            }.labelsHidden().frame(width: 240)
                        }
                        if AIProvider(rawValue: config.aiProvider)?.needsKey ?? false {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("api key").font(Theme.mono(12)).foregroundStyle(Theme.muted)
                                SecureField("key…", text: $config.aiKey)
                                    .textFieldStyle(.plain).font(Theme.mono(11)).padding(8)
                                    .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.lineSoft, lineWidth: 1))
                            }
                        }
                        if AIProvider(rawValue: config.aiProvider)?.needsBaseURL ?? false {
                            row("base url") {
                                TextField(AIProvider(rawValue: config.aiProvider) == .ollama ? "http://localhost:11434" : "https://api.openai.com", text: $config.aiBaseUrl)
                                    .textFieldStyle(.plain).font(Theme.mono(11)).frame(width: 220).padding(.vertical, 3)
                                    .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
                            }
                        }
                        if config.aiProvider != "apple" {
                            row("model") {
                                TextField(AIProvider(rawValue: config.aiProvider)?.defaultModel ?? "", text: $config.aiModel)
                                    .textFieldStyle(.plain).font(Theme.mono(11)).frame(width: 220).padding(.vertical, 3)
                                    .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
                            }
                        }
                        toggleRow("auto-label new mail", $config.aiAutoLabel, "classify arriving inbox mail into one of your labels and apply it in Gmail")
                        if config.aiAutoLabel {
                            row("labels") {
                                TextField("Work, Personal, Receipts", text: labelsBinding)
                                    .textFieldStyle(.plain).font(Theme.mono(11)).frame(width: 220).padding(.vertical, 3)
                                    .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
                            }
                        }
                        row("connection") {
                            HStack(spacing: 8) {
                                Button(state.aiTestResult == "testing…" ? "testing…" : "test") { state.testAI() }
                                    .buttonStyle(.bordered).tint(config.accent).font(Theme.mono(11)).disabled(state.aiTestResult == "testing…")
                                if let r = state.aiTestResult, r != "testing…" {
                                    Text(r).font(Theme.mono(10.5)).foregroundStyle(r.hasPrefix("✓") ? Color.green : Theme.muted).lineLimit(1)
                                }
                            }
                        }
                    }

                    Divider().overlay(Theme.lineSoft)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("config file").font(Theme.label()).tracking(0.8).foregroundStyle(Theme.faint)
                        Text("~/.config/boxtty/config.toml").font(Theme.mono(11)).foregroundStyle(Theme.body).textSelection(.enabled)
                        Text("edits apply live — no relaunch.").font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
                        Button("reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([Config.path]) }
                            .buttonStyle(.plain).font(Theme.mono(10.5)).foregroundStyle(config.accent).padding(.top, 2)
                    }
                }
                .padding(24)
            }

            Divider().overlay(Theme.lineSoft)
            HStack {
                Spacer()
                Button("done") { dismiss() }.buttonStyle(.borderedProminent).tint(config.accent).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: 460, height: 620).background(Theme.surface)
        .sheet(isPresented: $addAccount) { ConnectAccountView() }
        .onDisappear { config.save() }
    }

    private func sameColor(_ c: Color) -> Bool {
        NSColor(c).usingColorSpace(.sRGB)?.description == NSColor(config.accent).usingColorSpace(.sRGB)?.description
    }

    @ViewBuilder
    private func section<T: View>(_ title: String, @ViewBuilder content: () -> T) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title.uppercased()).font(Theme.label()).tracking(1.2).foregroundStyle(Theme.faint)
            content()
        }
    }

    @ViewBuilder
    private func row<T: View>(_ label: String, @ViewBuilder content: () -> T) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text(label).font(Theme.mono(12)).foregroundStyle(Theme.muted).frame(width: 90, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func toggleRow(_ label: String, _ binding: Binding<Bool>, _ help: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(Theme.mono(12)).foregroundStyle(Theme.body)
                Text(help).font(Theme.mono(10)).foregroundStyle(Theme.faint)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: binding).labelsHidden().toggleStyle(.switch).tint(config.accent)
        }
    }
}
