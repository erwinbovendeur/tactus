import Foundation

public enum ClockEvent: Equatable, Sendable {
    case tick       // 0xF8, 24 per beat
    case start      // 0xFA
    case stop       // 0xFC
}

/// Smooth musical clock. Gradually shifts towards the measured beat,
/// so the MIDI receiver never gets a jump or a double tick.
public struct ClockModel: Sendable {
    public static let ticksPerBeat = 24
    public private(set) var position = 0.0       // beats; 0, 4, 8… is "the one"
    public private(set) var beatsPerSecond = 2.0
    public private(set) var running = false
    /// Difference from the measured beat, as a fraction of a beat (-0.5 to 0.5).
    public private(set) var phaseError = 0.0
    private var target: BeatEstimate?
    private var time = 0.0
    private var pendingStart = false
    private var nextTick = 0                     // next tick (absolute)

    public init() {}

    public var bpm: Double { 60 * (target.map { 1 / $0.period } ?? beatsPerSecond) }
    public var beatInBar: Int { ((Int(position.rounded(.down)) % 4) + 4) % 4 }
    public var phase: Double { position - position.rounded(.down) }

    public mutating func follow(_ e: BeatEstimate) { target = e }

    /// Start running (again), in phase with the latest estimate. Start falls on the next beat one.
    public mutating func begin(at t: Double) {
        guard !running, let e = target else { return }
        time = t
        let b = (t - e.beatTime) / e.period
        position = b - b.rounded(.down) + 3      // next whole beat is beat one
        beatsPerSecond = 1 / e.period
        nextTick = Int((position * 24).rounded(.up))
        running = true
        pendingStart = true
    }

    public mutating func halt() -> [ClockEvent] {
        guard running else { return [] }
        running = false; pendingStart = false
        return [.stop]
    }

    /// The beat closest to `t` becomes beat one; the receiver restarts on the next one.
    public mutating func markDownbeat(at t: Double) {
        guard running else { return }
        let p = position + (t - time) * beatsPerSecond
        let nearest = Int(p.rounded())
        let shift = ((nearest % 4) + 4) % 4
        position -= Double(shift)
        nextTick -= shift * 24
        pendingStart = true
    }

    /// Corrects the phase immediately, for tapping by hand.
    public mutating func snap(at t: Double) {
        guard running, let e = target else { return }
        let b = (t - e.beatTime) / e.period
        var err = (b - position - (t - time) * beatsPerSecond)
        err -= err.rounded()
        // Never go back behind a tick already sent: the clock waits briefly instead.
        position += err
        beatsPerSecond = 1 / e.period
    }

    /// Advances the clock to time `t` and returns what has to be sent.
    public mutating func advance(to t: Double) -> [ClockEvent] {
        guard running, t > time else { return [] }
        let dt = t - time
        time = t
        if let e = target {
            var err = (t - e.beatTime) / e.period - position - dt * beatsPerSecond
            err -= err.rounded()
            phaseError = err
            let base = 1 / e.period
            // Small error: at most 4% faster or slower. Large error: up to 15%, so it is right within a few beats.
            let limit = abs(err) > 0.12 ? 0.15 : 0.04
            let want = base * (1 + min(max(err * 0.5, -limit), limit))
            let a = 1 - exp(-dt / 0.12)
            beatsPerSecond += a * (want - beatsPerSecond)
        }
        position += dt * beatsPerSecond
        var out: [ClockEvent] = []
        while Double(nextTick) <= position * 24 {
            if pendingStart && nextTick % 96 == 0 { out.append(.start); pendingStart = false }
            out.append(.tick)
            nextTick += 1
        }
        return out
    }
}
