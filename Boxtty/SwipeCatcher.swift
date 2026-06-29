import SwiftUI
import AppKit

/// Captures horizontal two-finger trackpad swipes and reports a direction (+1 next, -1 prev),
/// firing once per gesture. Vertical scrolling passes through untouched (events are returned).
struct SwipeCatcher: NSViewRepresentable {
    let onSwipe: (Int) -> Void
    func makeNSView(context: Context) -> NSView { let v = CatcherView(); v.onSwipe = onSwipe; return v }
    func updateNSView(_ v: NSView, context: Context) { (v as? CatcherView)?.onSwipe = onSwipe }

    final class CatcherView: NSView {
        var onSwipe: ((Int) -> Void)?
        private var monitor: Any?
        private var accumX: CGFloat = 0
        private var fired = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                self?.handle(e); return e
            }
        }
        deinit { if let m = monitor { NSEvent.removeMonitor(m) } }

        private func handle(_ e: NSEvent) {
            guard e.hasPreciseScrollingDeltas else { return }   // trackpad only, not a mouse wheel
            if e.phase == .began { accumX = 0; fired = false }
            if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) { accumX += e.scrollingDeltaX }   // horizontal must dominate
            if !fired, abs(accumX) > 70 {
                fired = true
                onSwipe?(accumX < 0 ? 1 : -1)   // swipe content left ⇒ next account
            }
            if e.phase == .ended || e.phase == .cancelled { accumX = 0; fired = false }
        }
    }
}
