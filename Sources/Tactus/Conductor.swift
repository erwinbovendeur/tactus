import BeatEngine
import Foundation

/// What the color of the panel and the Dock icon means.
enum SyncState: Int { case idle, seeking, synced, held }

/// Snapshot for the controls.
struct Snapshot {
    var bpm = 0.0, beat = 0, phase = 0.0, confidence = 0.0, level = -100.0
    var running = false, enabled = true, hold = false, silent = true, manual = false
    var range = TempoRange.normal
    var sync = SyncState.idle
}

/// Connects audio, beat detection and clock. The tracker lives on `queue`, the clock behind `lock`.
final class Conductor {
    let midi = MidiOut()
    private let queue = DispatchQueue(label: "tactus.analysis", qos: .userInteractive)
    private let lock = NSLock()

    // Only on `queue`:
    private var tracker = BeatTracker(sampleRate: 48_000)
    private var rate = 48_000.0
    private var samples = 0.0
    private var offset: Double?            // host time of sample 0
    private var quietSince: Double?
    private var taps: [Double] = []
    private var range = TempoRange.normal
    private var stopOnSilence = true, threshold = -50.0, release = 2.0, lead = 0.0

    // Behind `lock`:
    private var clock = ClockModel()
    private var current: BeatEstimate?     // in host time
    private var enabled = true, hold = false, silent = true, manual = false
    private var level = -100.0
    private var synced = false

    private var quitting = false

    init() {
        let t = Thread { [weak self] in
            while let self, !self.quitting {
                self.lock.lock()
                let events = self.clock.advance(to: hostNow())
                let busy = self.clock.running
                self.midi.send(events)
                self.lock.unlock()
                usleep(busy ? 700 : 8000)
            }
        }
        t.qualityOfService = .userInteractive
        t.name = "tactus.clock"
        t.start()
    }

    // MARK: Settings

    func configure(range: TempoRange, stopOnSilence: Bool, threshold: Double, release: Double, leadMs: Double) {
        queue.async {
            if range != self.range {
                self.range = range
                self.tracker.range = range
                self.locked { self.manual = false }
            }
            self.stopOnSilence = stopOnSilence
            self.threshold = threshold
            self.release = release
            self.lead = leadMs / 1000
        }
    }

    /// New audio source: start with a clean slate.
    func inputStarted(sampleRate: Double) {
        queue.async {
            self.rate = sampleRate
            self.tracker = BeatTracker(sampleRate: sampleRate)
            self.tracker.range = self.range
            self.samples = 0
            self.offset = nil
            self.quietSince = nil
            self.locked { self.silent = true; self.manual = false }
        }
    }

    func inputLost() {
        queue.async {
            self.locked {
                self.silent = true
                self.level = -100
                if !self.hold { self.midi.send(self.clock.halt()) }
            }
        }
    }

    // MARK: Audio

    func audio(_ x: [Float], at host: Double) {
        queue.async { self.analyse(x, host) }
    }

    private func analyse(_ x: [Float], _ host: Double) {
        let o = host - samples / rate
        if let old = offset, abs(o - old) < 0.05 {
            offset = old + 0.02 * (o - old)
        } else {
            // First block, or audio was dropped: old peaks are now misplaced.
            if offset != nil { tracker.reset(keepHint: true) }
            offset = o
        }
        x.withUnsafeBufferPointer { tracker.process($0) }
        samples += Double(x.count)

        let now = hostNow()
        let db = tracker.levelDB
        if db < threshold {
            if quietSince == nil { quietSince = now }
        } else {
            quietSince = nil
        }
        let quiet = quietSince.map { now - $0 > release } ?? false

        lock.lock(); defer { lock.unlock() }
        level = db
        if quiet {
            // A tapped tempo applies to this song, not the next one.
            if !silent { tracker.reset(keepHint: false); taps = []; if !hold { manual = false } }
            silent = true
            if stopOnSilence && !hold { midi.send(clock.halt()) }
            return
        }
        if quietSince == nil { silent = false }
        guard !silent, !hold, let e = tracker.estimate else { return }
        let h = BeatEstimate(beatTime: e.beatTime + offset! - lead, period: e.period, confidence: e.confidence)
        // When in doubt (speech, stray sounds) the clock continues at the last good tempo.
        if h.confidence > 0.3 || manual {
            current = h
            clock.follow(h)
            if enabled && !clock.running { clock.begin(at: now) }
        } else {
            current?.confidence = h.confidence
        }
    }

    private func locked(_ body: () -> Void) { lock.lock(); body(); lock.unlock() }

    // MARK: Controls

    func setEnabled(_ on: Bool) {
        queue.async {
            self.locked {
                self.enabled = on
                if !on {
                    self.midi.send(self.clock.halt())
                } else if self.current != nil && (!self.silent || self.hold || !self.stopOnSilence) {
                    self.clock.begin(at: hostNow())
                }
            }
        }
    }

    func setHold(_ on: Bool) {
        queue.async {
            self.locked {
                self.hold = on && self.current != nil
                if self.hold && self.enabled { self.clock.begin(at: hostNow()) }
            }
        }
    }

    func markDownbeat(age: Double) {
        let t = hostNow() - age
        queue.async { self.locked { self.clock.markDownbeat(at: t - self.lead) } }
    }

    func tap(age: Double) {
        let t = hostNow() - age
        queue.async {
            if let last = self.taps.last, t - last > 2 { self.taps = [] }
            self.taps.append(t)
            if self.taps.count > 8 { self.taps.removeFirst() }
            guard self.taps.count >= 3 else { return }
            // Straight line through the taps: one sloppy tap does not ruin the tempo.
            let n = Double(self.taps.count)
            let mx = (n - 1) / 2, my = self.taps.reduce(0, +) / n
            var num = 0.0, den = 0.0
            for (i, v) in self.taps.enumerated() {
                num += (Double(i) - mx) * (v - my)
                den += (Double(i) - mx) * (Double(i) - mx)
            }
            let period = num / den
            guard period > 0.2 else { return }
            self.force(BeatEstimate(beatTime: my + period * (n - 1 - mx), period: period, confidence: 1))
        }
    }

    func scaleTempo(_ f: Double) {
        queue.async {
            self.lock.lock(); let c = self.current; self.lock.unlock()
            guard let c, BeatTracker.bpmLimits.contains(c.bpm * f) else { return }
            self.force(BeatEstimate(beatTime: c.beatTime + self.lead, period: c.period / f, confidence: c.confidence))
        }
    }

    /// Back to fully automatic.
    func automatic() {
        queue.async {
            self.taps = []
            self.tracker.clearHint()
            self.locked { self.manual = false; self.hold = false }
        }
    }

    /// Tempo and beat from the user; `e.beatTime` is the audible moment.
    private func force(_ e: BeatEstimate) {
        if let o = offset { tracker.setHint(bpm: e.bpm, beatTime: e.beatTime - o) }
        locked {
            var h = e
            h.beatTime -= self.lead
            self.current = h
            self.manual = true
            // Without music there is nothing to follow: hold the tapped tempo in that case.
            if self.silent { self.hold = true }
            self.clock.follow(h)
            let now = hostNow()
            if self.clock.running { self.clock.snap(at: now) } else if self.enabled { self.clock.begin(at: now) }
        }
    }

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        // In sync = the beat is clear and the clock lands on it. Wide margin for dropping out, otherwise the color flickers.
        let conf = current?.confidence ?? 0, off = abs(clock.phaseError)
        synced = clock.running && !silent && (synced ? conf > 0.35 && off < 0.12 : conf > 0.45 && off < 0.06)
        let sync: SyncState = !enabled || (!clock.running && silent) ? .idle
            : hold ? .held : synced ? .synced : silent ? .idle : .seeking
        return Snapshot(bpm: current?.bpm ?? 0, beat: clock.beatInBar, phase: clock.phase,
                        confidence: current?.confidence ?? 0, level: level, running: clock.running,
                        enabled: enabled, hold: hold, silent: silent, manual: manual, range: range, sync: sync)
    }

    /// Final Stop before quitting, so the receiver is not left waiting.
    func shutdown() {
        locked { self.midi.send(self.clock.halt()); self.quitting = true }
    }
}
