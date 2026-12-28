import Foundation

public enum TempoRange: Int, CaseIterable, Sendable {
    case slow, normal, fast
    /// Tempo the detection leans towards when several octaves fit.
    var centre: Double { switch self { case .slow: 76; case .normal: 108; case .fast: 170 } }
}

/// An estimate: a beat falls on `beatTime`, and every `period` seconds after that.
public struct BeatEstimate: Sendable {
    public var beatTime: Double
    public var period: Double
    public var confidence: Double
    public var bpm: Double { 60 / period }

    public init(beatTime: Double, period: Double, confidence: Double) {
        self.beatTime = beatTime
        self.period = period
        self.confidence = confidence
    }
}

/// Follows the tempo and phase of the music. Times are seconds since the first sample.
public final class BeatTracker {
    public static let bpmLimits = 45.0...230.0

    public var range: TempoRange = .normal { didSet { if range != oldValue { hint = nil; challenger = 0; period = 0 } } }
    public private(set) var estimate: BeatEstimate?
    public private(set) var levelDB: Double = -100

    private let sampleRate: Double
    private let onset: OnsetDetector
    private let fps: Double
    private let history: Int
    private var env: [Float]           // last `history` values, newest at the end
    private var smooth: [Float]
    private var frames = 0             // total number of frames since start
    private var valid = 0              // frames since last reset
    private var period = 0.0           // in frames; 0 = not known yet
    private var hint: Double?          // period chosen by the user, in frames
    private var challenger = 0
    private var conf = 0.0
    private var lastBeat = 0.0         // frame index of a recent beat
    private var levelAcc = 0.0, levelN = 0
    /// Frames between the actual moment of the onset and the peak in the curve (calibrated with click tracks).
    private let onsetDelay = 1.6

    public init(sampleRate: Double) {
        self.sampleRate = sampleRate
        onset = OnsetDetector(sampleRate: sampleRate)
        fps = onset.frameRate
        history = Int(8 * fps)
        env = .init(repeating: 0, count: history)
        smooth = env
    }

    /// Forgets the music so far (for example after silence). The time axis continues.
    public func reset(keepHint: Bool) {
        for i in env.indices { env[i] = 0 }
        valid = 0; conf = 0; challenger = 0; estimate = nil
        if !keepHint { hint = nil; period = 0 }
    }

    /// Forces the tempo to stay near `bpm`, for example after tapping or ×2.
    public func setHint(bpm: Double, beatTime: Double? = nil) {
        let b = min(max(bpm, Self.bpmLimits.lowerBound), Self.bpmLimits.upperBound)
        hint = fps * 60 / b
        period = hint!
        challenger = 0
        if let t = beatTime { lastBeat = t * fps + onsetDelay }
        estimate = BeatEstimate(beatTime: (lastBeat - onsetDelay) / fps, period: period / fps, confidence: max(conf, 0.5))
    }

    public func clearHint() { hint = nil }
    public var hasHint: Bool { hint != nil }

    public func process(_ x: UnsafeBufferPointer<Float>) {
        for s in x { levelAcc += Double(s * s) }
        levelN += x.count
        if Double(levelN) > sampleRate * 0.03 {
            let db = 10 * log10(levelAcc / Double(levelN) + 1e-10)
            levelDB = db > levelDB ? db : levelDB + 0.35 * (db - levelDB)
            levelAcc = 0; levelN = 0
        }
        onset.process(x) { v in
            self.env.withUnsafeMutableBufferPointer { p in
                p.baseAddress!.update(from: p.baseAddress! + 1, count: self.history - 1)
                p[self.history - 1] = v
            }
            self.frames += 1; self.valid += 1
            if self.frames % 8 == 0 && Double(self.valid) > 1.8 * self.fps { self.analyse() }
        }
    }

    private func analyse() {
        // Smooth slightly: human timing is never frame-accurate.
        for i in 2..<history - 2 {
            smooth[i] = 0.4 * env[i] + 0.22 * (env[i - 1] + env[i + 1]) + 0.08 * (env[i - 2] + env[i + 2])
        }
        smooth[history - 2] = 0; smooth[history - 1] = 0
        let used = min(valid, history)

        let coarse = chooseTempo(used: used)
        guard coarse > 0 else { conf *= 0.9; return }
        let (p, last, quality) = alignBeats(near: coarse, used: used)
        period = p
        conf += 0.12 * (quality - conf)
        lastBeat = last
        estimate = BeatEstimate(beatTime: (last - onsetDelay) / fps, period: p / fps, confidence: min(max(conf, 0), 1))
    }

    /// Coarse tempo via autocorrelation, with a preference for the chosen range and the current tempo.
    private func chooseTempo(used: Int) -> Double {
        let n = min(used, Int(6 * fps)), start = history - n
        let minLag = Int(fps * 60 / Self.bpmLimits.upperBound), maxLag = Int(fps * 60 / Self.bpmLimits.lowerBound)
        let top = min(maxLag * 4 + 4, n - Int(0.5 * fps))
        guard top > maxLag else { return hint ?? 0 }
        var mean: Float = 0
        for i in start..<history { mean += smooth[i] }
        mean /= Float(n)
        var ac = [Double](repeating: 0, count: top + 2)
        smooth.withUnsafeBufferPointer { s in
            func corr(_ lag: Int) -> Double {
                var a: Float = 0
                for i in start + lag..<history { a += (s[i] - mean) * (s[i - lag] - mean) }
                return Double(a) / Double(n - lag)
            }
            ac[0] = corr(0)
            for l in max(2, minLag / 2)...top { ac[l] = corr(l) }
        }
        guard ac[0] > 1e-6 else { return 0 }

        func at(_ x: Double) -> Double {
            let i = Int(x); guard i + 1 <= top else { return 0 }
            let f = x - Double(i)
            return ac[i] * (1 - f) + ac[i + 1] * f
        }
        func score(_ lag: Double) -> Double {
            var s = 0.0, w = 0.0
            for k in 1...4 where lag * Double(k) < Double(top) {
                // For multiples the peak may be slightly offset.
                let c = lag * Double(k), spread = Double(k - 1) * 0.5
                let v = max(at(c), at(c - spread), at(c + spread))
                let g = [1.0, 0.9, 0.5, 0.8][k - 1]
                s += g * v; w += g
            }
            let centre: Double, sigma: Double
            if let h = hint { centre = h; sigma = 0.09 } else { centre = fps * 60 / range.centre; sigma = 0.62 }
            let d = log2(lag / centre) / sigma
            return max(0, s / w / ac[0]) * exp(-0.5 * d * d)
        }
        var best = 0.0, bestLag = 0.0
        var lag = Double(minLag)
        while lag <= Double(maxLag) {
            let s = score(lag)
            if s > best { best = s; bestLag = lag }
            lag *= 1.005
        }
        guard best > 0.02 else { return period }
        if period == 0 { return bestLag }
        // Stay with the current tempo until something else has clearly fit better for a while.
        if abs(log2(bestLag / period)) < 0.06 { challenger = 0; return bestLag }
        var here = 0.0
        for d in [-0.03, -0.015, 0, 0.015, 0.03] { here = max(here, score(period * (1 + d))) }
        if best > here * 1.2 { challenger += 1 } else { challenger = max(0, challenger - 1) }
        if Double(challenger) > 1.6 * fps / 8 || conf < 0.15 { challenger = 0; return bestLag }
        return period
    }

    /// Jointly searches for the exact period and phase at which a beat grid best lands on the peaks.
    private func alignBeats(near coarse: Double, used: Int) -> (Double, Double, Double) {
        let end = Double(history - 3)
        let span = min(Double(used) - 6, 5.5 * fps)
        var bestS = -1.0, bestP = coarse, bestOff = 0.0
        let hasPrev = estimate != nil
        let prevAgo = hasPrev ? Double(frames) - lastBeat - 2 : 0   // frames before `end`
        smooth.withUnsafeBufferPointer { s in
            for pi in -9...9 {
                let p = coarse * (1 + Double(pi) * 0.004)
                let beats = Int(span / p)
                guard beats >= 2 else { continue }
                let decay = exp(-p / (2.6 * fps))
                var off = 0.0
                while off < p {
                    var sum = 0.0, w = 1.0, tot = 0.0, x = end - off
                    for _ in 0..<beats {
                        let i = Int(x), f = Float(x - Double(i))
                        sum += w * Double(s[i] * (1 - f) + s[i + 1] * f)
                        tot += w; w *= decay; x -= p
                    }
                    var v = sum / tot
                    if hasPrev {
                        // Inertia: a jump to the offbeat has to be truly earned.
                        var e = (off - prevAgo) / p
                        e -= e.rounded()
                        v *= 1 + 0.35 * exp(-0.5 * (e / 0.1) * (e / 0.1))
                    }
                    if v > bestS { bestS = v; bestP = p; bestOff = off }
                    off += 1
                }
            }
        }
        // Confidence: how much stronger is the curve on the beat than on average?
        let from = history - Int(span)
        var mean = 0.0
        for i in from..<history { mean += Double(smooth[i]) }
        mean /= span
        let ratio = bestS / (mean + 1e-6)
        return (bestP, Double(frames) - 2 - bestOff, min(max((ratio - 1.2) / 10, 0), 1))
    }
}
