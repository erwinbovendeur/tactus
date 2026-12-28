import AppKit

extension SyncState {
    /// Same colors as the panel.
    var color: NSColor {
        switch self {
        case .idle: NSColor(srgbRed: 0.55, green: 0.62, blue: 0.70, alpha: 1)
        case .seeking: NSColor(srgbRed: 1, green: 0.70, blue: 0.24, alpha: 1)
        case .synced: NSColor(srgbRed: 0.25, green: 0.84, blue: 0.56, alpha: 1)
        case .held: NSColor(srgbRed: 0.49, green: 0.76, blue: 0.94, alpha: 1)
        }
    }
}

/// Dock icon with tempo and beat, in the same colors as the panel.
final class DockIcon: NSView {
    private var text = "", beat = -1, running = false, sync = SyncState.idle

    func show(bpm: Double, beat: Int, running: Bool, sync: SyncState) {
        let t = bpm > 0 ? String(Int(bpm.rounded())) : "–"
        let b = running ? beat : -1
        guard t != text || b != self.beat || running != self.running || sync != self.sync else { return }
        text = t; self.beat = b; self.running = running; self.sync = sync
        NSApp.dockTile.display()
    }

    override func draw(_ dirty: NSRect) {
        let s = bounds.width
        let plate = NSBezierPath(roundedRect: bounds.insetBy(dx: s * 0.09, dy: s * 0.09), xRadius: s * 0.19, yRadius: s * 0.19)
        NSColor(srgbRed: 0.10, green: 0.14, blue: 0.20, alpha: 1).setFill()
        plate.fill()

        let white = NSColor(srgbRed: 0.93, green: 0.95, blue: 0.97, alpha: 1)
        let font = NSFont.monospacedDigitSystemFont(ofSize: s * 0.36, weight: .semibold)
        let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: sync.color])
        let sz = str.size()
        str.draw(at: NSPoint(x: (s - sz.width) / 2, y: s * 0.60 - sz.height / 2))

        let w = s * 0.135, gap = s * 0.035, x0 = (s - 4 * w - 3 * gap) / 2
        for i in 0..<4 {
            let on = i == beat
            let c = on ? (i == 0 ? white : sync.color)
                       : NSColor(srgbRed: 0.20, green: 0.27, blue: 0.36, alpha: 1)
            c.setFill()
            NSBezierPath(roundedRect: NSRect(x: x0 + CGFloat(i) * (w + gap), y: s * 0.21, width: w, height: s * 0.11),
                         xRadius: s * 0.03, yRadius: s * 0.03).fill()
        }
    }
}
