import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    private let presets: [(String, Color)] = [
        ("blue", Color(hex: 0x2F5BF1)), ("amber", Color(hex: 0xE08A2B)), ("green", Color(hex: 0x3FB36B)),
        ("violet", Color(hex: 0x8B5CF6)), ("red", Color(hex: 0xE0533B)), ("cyan", Color(hex: 0x2BB6C8)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("settings").font(Theme.mono(15, .semibold)).foregroundStyle(Theme.text)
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
            Divider().overlay(Theme.lineSoft)
            VStack(alignment: .leading, spacing: 4) {
                Text("config file").font(Theme.label()).tracking(0.8).foregroundStyle(Theme.faint)
                Text("~/.config/boxtty/config.toml").font(Theme.mono(11)).foregroundStyle(Theme.body).textSelection(.enabled)
                Text("edits apply live — no relaunch.").font(Theme.mono(10.5)).foregroundStyle(Theme.faint)
            }
            HStack {
                Spacer()
                Button("done") { dismiss() }.buttonStyle(.borderedProminent).tint(config.accent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440).background(Theme.surface)
        .onDisappear { config.save() }
    }

    private func sameColor(_ c: Color) -> Bool {
        NSColor(c).usingColorSpace(.sRGB)?.description == NSColor(config.accent).usingColorSpace(.sRGB)?.description
    }
    @ViewBuilder
    private func row<T: View>(_ label: String, @ViewBuilder content: () -> T) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text(label).font(Theme.mono(12)).foregroundStyle(Theme.muted).frame(width: 70, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}
