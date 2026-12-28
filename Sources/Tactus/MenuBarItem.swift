import AppKit

/// Tempo and beat in the menu bar, next to the macOS clock.
final class MenuBarItem: NSObject {
    /// Click or tap: show or hide the panel.
    var onClick: (() -> Void)?
    /// Builds the menu for a right-click or Control-click.
    var menu: (() -> NSMenu)?

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var text = "", beat = -2, sync = SyncState.idle

    override init() {
        super.init()
        item.autosaveName = "Tactus"
        item.button?.imagePosition = .imageOnly
        item.button?.target = self
        item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    func show(bpm: Double, beat: Int, running: Bool, sync: SyncState) {
        let t = bpm > 0 ? String(Int(bpm.rounded())) : "–"
        let b = running ? beat : -1
        guard t != text || b != self.beat || sync != self.sync else { return }
        if t != text { item.button?.setAccessibilityLabel(bpm > 0 ? "Tactus, \(t) BPM" : "Tactus") }
        text = t; self.beat = b; self.sync = sync
        item.button?.image = Self.image(text: t, beat: b, sync: sync)
    }

    @objc private func clicked() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true {
            // Attach the menu only while it is open, otherwise it would also open on a normal click.
            item.menu = menu?()
            item.button?.performClick(nil)
            item.menu = nil
        } else {
            onClick?()
        }
    }

    /// Fixed width, so neighboring icons do not shift when the tempo changes.
    static func image(text: String, beat: Int, sync: SyncState) -> NSImage {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        let textWidth = ceil(NSAttributedString(string: "000", attributes: [.font: font]).size().width)
        let w: CGFloat = 5, gap: CGFloat = 2, x0 = textWidth + 5
        let image = NSImage(size: NSSize(width: x0 + 4 * w + 3 * gap, height: 18), flipped: false) { r in
            // The menu bar can be light or dark depending on the wallpaper, regardless of the system theme.
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let tint = dark ? sync.color : sync.color.blended(withFraction: 0.45, of: .black) ?? sync.color
            let str = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: tint])
            let size = str.size()
            str.draw(at: NSPoint(x: textWidth - size.width, y: (r.height - size.height) / 2))
            for i in 0..<4 {
                let color = i != beat ? tint.withAlphaComponent(0.3) : i == 0 ? (dark ? .white : .black) : tint
                color.setFill()
                NSBezierPath(roundedRect: NSRect(x: x0 + CGFloat(i) * (w + gap), y: 4.5, width: w, height: 9),
                             xRadius: 1.5, yRadius: 1.5).fill()
            }
            return true
        }
        image.cacheMode = .never
        return image
    }
}
