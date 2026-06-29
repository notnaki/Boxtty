import SwiftUI
import AppKit

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar
    var blending: NSVisualEffectView.BlendingMode = .behindWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material; v.blendingMode = blending; v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material; v.blendingMode = blending }
}

struct WindowControls: View {
    @ObservedObject var state: AppState
    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.18)) { state.sidebarCollapsed.toggle() }
        } label: {
            Image(systemName: "sidebar.left")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(state.sidebarCollapsed ? Theme.muted : Theme.body)
                .frame(width: 24, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Toggle sidebar (⌘B)")
    }
}

struct WindowConfigurator: NSViewRepresentable {
    @ObservedObject var state: AppState
    @ObservedObject var config: Config
    func makeNSView(context: Context) -> NSView { let v = NSView(); DispatchQueue.main.async { apply(v.window) }; return v }
    func updateNSView(_ nsView: NSView, context: Context) { DispatchQueue.main.async { apply(nsView.window) } }
    private func apply(_ w: NSWindow?) {
        guard let w else { return }
        w.styleMask.insert(.fullSizeContentView)
        w.titlebarAppearsTransparent = true
        w.titlebarSeparatorStyle = .none
        w.titleVisibility = .hidden
        w.isMovableByWindowBackground = true
        w.isOpaque = true
        w.backgroundColor = Theme.backdropNS
        switch config.mode {
        case .light:  w.appearance = NSAppearance(named: .aqua)
        case .dark:   w.appearance = NSAppearance(named: .darkAqua)
        case .system: w.appearance = nil
        }
        w.toolbar = nil
        w.invalidateShadow()
    }
}

struct SidebarResizer: NSViewRepresentable {
    @ObservedObject var state: AppState
    func makeNSView(context: Context) -> ResizerView {
        let v = ResizerView()
        v.onDelta = { dx in state.sidebarWidth = min(max(state.sidebarWidth + dx, 180), 420) }
        v.onEnd = { UserDefaults.standard.set(Double(state.sidebarWidth), forKey: "sidebarWidth") }
        return v
    }
    func updateNSView(_ v: ResizerView, context: Context) {}
}

final class ResizerView: NSView {
    var onDelta: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDragged(with event: NSEvent) { onDelta?(event.deltaX) }
    override func mouseUp(with event: NSEvent) { onEnd?() }
}

let boxttyTitleBarHeight: CGFloat = 40

struct ToastView: View {
    @ObservedObject var state: AppState
    @ObservedObject var config: Config
    var body: some View {
        if let toast = state.toast {
            HStack(spacing: 12) {
                Text(toast.text).font(Theme.mono(12)).foregroundStyle(Theme.text)
                if toast.undoable {
                    Button("undo") { state.undo() }
                        .buttonStyle(.plain).font(Theme.mono(12, .semibold)).foregroundStyle(config.accent)
                        .keyboardShortcut("z", modifiers: .command)
                }
                Button { state.dismissToast() } label: { Image(systemName: "xmark").font(.system(size: 9)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Theme.elevated, in: Capsule())
            .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
            .padding(.bottom, 40)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: toast) {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                withAnimation(.easeOut(duration: 0.2)) { state.dismissToast() }
            }
        }
    }
}

struct TitleBar: View {
    @ObservedObject var state: AppState
    @ObservedObject var config: Config
    private var pathLabel: String {
        switch state.scope {
        case .allInboxes: return state.folder == .inbox ? "all inboxes" : state.folder.title
        case .account(let id):
            let acc = state.accounts.first { $0.id == id }?.email ?? "account"
            return state.folder == .inbox ? acc : "\(acc) / \(state.folder.title)"
        }
    }
    var body: some View {
        HStack(spacing: 9) {
            Color.clear.frame(width: 68, height: 1)
            WindowControls(state: state)
            HStack(spacing: 5) {
                Image(systemName: "circle.grid.2x2.fill").font(.system(size: 9)).foregroundStyle(config.accent)
                Text("boxtty").font(Theme.mono(11.5, .medium)).foregroundStyle(Theme.body)
                Text("/").font(Theme.mono(11.5)).foregroundStyle(Theme.faint)
                Text(pathLabel).font(Theme.mono(11.5)).foregroundStyle(Theme.muted)
                if state.inboxUnread > 0 {
                    Text("\(state.inboxUnread)").font(Theme.mono(9.5, .medium)).foregroundStyle(config.accent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(config.accent.opacity(0.14), in: Capsule())
                }
            }
            .padding(.leading, 4)
            Spacer()
            Text("⌘K").kbdChip().opacity(0.8)
        }
        .padding(.horizontal, 14)
        .frame(height: 36)
        .frame(maxWidth: .infinity)
        .background(Theme.backdrop)
        .contentShape(Rectangle())
    }
}

struct ReadingPlaceholder: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "envelope.open").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(Theme.faint)
            Text("select a conversation").font(Theme.mono(12)).foregroundStyle(Theme.faint)
            Text("j / k to move · enter to open · ⌘D to split").font(Theme.mono(10.5)).foregroundStyle(Theme.faint.opacity(0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.canvas)
    }
}

/// Draggable divider between the list and the reading pane (8pt hit area, 1px line).
struct PaneResizer: NSViewRepresentable {
    @ObservedObject var config: Config
    func makeNSView(context: Context) -> ResizerView {
        let v = ResizerView()
        v.onDelta = { dx in config.listWidth = min(max(config.listWidth + dx, 280), 620) }
        v.onEnd = { UserDefaults.standard.set(Double(config.listWidth), forKey: "listWidth") }
        return v
    }
    func updateNSView(_ v: ResizerView, context: Context) {}
}

struct Avatar: View {
    let name: String
    var size: CGFloat = 22
    private var seed: Int { name.unicodeScalars.reduce(0) { $0 + Int($1.value) } }
    private var initial: String { String(name.first.map(String.init) ?? "?").uppercased() }
    var body: some View {
        Circle()
            .fill(Color(hue: Double(seed % 360) / 360, saturation: 0.42, brightness: 0.62))
            .frame(width: size, height: size)
            .overlay(Text(initial).font(Theme.mono(size * 0.42, .semibold)).foregroundStyle(.white))
    }
}
