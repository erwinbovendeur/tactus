import AppKit
import WebKit

/// Floating panel that does not steal focus from your lighting software or DAW.
final class TouchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The first touch counts immediately, even when another program is active.
final class TouchWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Handle at the top for dragging the panel.
final class Grip: NSView {
    var onMoved: (() -> Void)?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
        onMoved?()
    }
    override func draw(_ dirty: NSRect) {
        NSColor(srgbRed: 0.33, green: 0.42, blue: 0.53, alpha: 1).setFill()
        NSBezierPath(roundedRect: NSRect(x: bounds.midX - 28, y: bounds.midY - 2.5, width: 56, height: 5),
                     xRadius: 2.5, yRadius: 2.5).fill()
    }
}
