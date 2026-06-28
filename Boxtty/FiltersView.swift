import SwiftUI

/// Filter rules: when a new message's sender/subject matches, auto-archive / trash /
/// mark read / star it. Applied on arrival and via "run now".
struct FiltersView: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var config: Config
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("filters").font(Theme.mono(15, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }.buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider().overlay(Theme.lineSoft)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach($state.rules) { $rule in ruleRow($rule) }
                    if state.rules.isEmpty {
                        Text("no rules yet — add one to auto-organize new mail.")
                            .font(Theme.mono(11)).foregroundStyle(Theme.faint).padding(.vertical, 24)
                    }
                }
                .padding(16)
            }

            Divider().overlay(Theme.lineSoft)
            HStack(spacing: 10) {
                Button { state.rules.append(MailRule()); state.saveRules() } label: {
                    HStack(spacing: 5) { Image(systemName: "plus"); Text("add rule").font(Theme.mono(12, .medium)) }
                }.buttonStyle(.plain).foregroundStyle(config.accent)
                Spacer()
                Button { state.applyRulesNow() } label: { Text("run now").font(Theme.mono(12)).foregroundStyle(Theme.muted) }.buttonStyle(.plain)
                Button { state.saveRules(); dismiss() } label: { Text("done").font(Theme.mono(12, .medium)) }
                    .buttonStyle(.borderedProminent).tint(config.accent)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: 560, height: 440).background(Theme.surface)
        .onDisappear { state.saveRules() }
    }

    private func ruleRow(_ rule: Binding<MailRule>) -> some View {
        HStack(spacing: 6) {
            Toggle("", isOn: rule.enabled).labelsHidden().toggleStyle(.switch).tint(config.accent).scaleEffect(0.8)
            Text("if").font(Theme.mono(11)).foregroundStyle(Theme.faint)
            Picker("", selection: rule.field) { Text("from").tag("from"); Text("subject").tag("subject") }.labelsHidden().frame(width: 80)
            Picker("", selection: rule.op) {
                Text("contains").tag("contains"); Text("not contains").tag("not_contains"); Text("is").tag("is")
            }.labelsHidden().frame(width: 100)
            TextField("value", text: rule.value).textFieldStyle(.plain).font(Theme.mono(11))
                .padding(.horizontal, 6).padding(.vertical, 3)
                .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
            Text("→").font(Theme.mono(11)).foregroundStyle(Theme.faint)
            Picker("", selection: rule.action) {
                Text("archive").tag("archive"); Text("trash").tag("trash"); Text("read").tag("read"); Text("star").tag("star"); Text("label").tag("label")
            }.labelsHidden().frame(width: 90)
            if rule.action.wrappedValue == "label" {
                TextField("label", text: rule.labelName).textFieldStyle(.plain).font(Theme.mono(11)).frame(width: 90)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(Theme.surface2, in: RoundedRectangle(cornerRadius: 5))
            }
            let n = state.threads.filter { rule.wrappedValue.matches($0) }.count
            if n > 0 {
                Text("\(n)").font(Theme.mono(9.5, .medium)).foregroundStyle(config.accent)
                    .padding(.horizontal, 5).padding(.vertical, 1).background(config.accent.opacity(0.12), in: Capsule())
                    .help("\(n) loaded threads match")
            }
            Button { state.rules.removeAll { $0.id == rule.wrappedValue.id }; state.saveRules() } label: {
                Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.faint)
            }.buttonStyle(.plain)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Theme.surface2.opacity(0.4), in: RoundedRectangle(cornerRadius: 7))
    }
}
