import Foundation

/// Converts audio into an onset curve: peaks where something new sounds (kick, snare, note attack).
final class OnsetDetector {
    let hop: Int
    let frameRate: Double
    private let size: Int
    private let fft: FFT
    private var window: [Float]
    private var buf: [Float]
    private var frame: [Float]
    private var spec: [Float]
    private var filled = 0
    private var bands: [(lo: Int, hi: Int, w: Float)] = []
    private var prev1: [Float], prev2: [Float], cur: [Float]
    private var mean: Float = 0, energy: Float = 1e-4
    private var warm = 0

    init(sampleRate: Double) {
        let scale = sampleRate > 64_000 ? (sampleRate > 128_000 ? 4 : 2) : 1
        hop = 256 * scale
        size = 1024 * scale
        frameRate = sampleRate / Double(hop)
        fft = FFT(size)
        let n = size
        window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
        buf = .init(repeating: 0, count: n)
        frame = buf
        spec = .init(repeating: 0, count: n / 2)

        // Roughly logarithmically spaced bands from 30 Hz to 14 kHz; low bands weigh more.
        let binHz = sampleRate / Double(n)
        var f = 30.0
        while f < min(14_000, sampleRate * 0.45) {
            let g = max(f * 1.26, f + binHz)
            let lo = max(1, Int((f / binHz).rounded())), hi = max(lo + 1, Int((g / binHz).rounded()))
            let w: Float = f < 160 ? 2.2 : (f < 400 ? 1.0 : (f < 5000 ? 0.8 : 0.5))
            bands.append((lo, min(hi, n / 2), w))
            f = g
        }
        prev1 = .init(repeating: 0, count: bands.count)
        prev2 = prev1; cur = prev1
    }

    func reset() {
        for i in buf.indices { buf[i] = 0 }
        for i in prev1.indices { prev1[i] = 0; prev2[i] = 0 }
        filled = 0; mean = 0; energy = 1e-4; warm = 0
    }

    /// Calls `emit` with one value per hop.
    func process(_ x: UnsafeBufferPointer<Float>, emit: (Float) -> Void) {
        for s in x {
            buf[size - hop + filled] = s
            filled += 1
            if filled == hop {
                emit(analyse())
                for i in 0..<size - hop { buf[i] = buf[i + hop] }
                filled = 0
            }
        }
    }

    private func analyse() -> Float {
        for i in 0..<size { frame[i] = buf[i] * window[i] }
        fft.power(frame, into: &spec)
        var flux: Float = 0
        for (b, band) in bands.enumerated() {
            var e: Float = 0
            for i in band.lo..<band.hi { e += spec[i] }
            cur[b] = log10(1 + 100 * e.squareRoot() / Float(size) * 40)
            flux += band.w * max(0, cur[b] - max(prev1[b], prev2[b]))
        }
        swap(&prev2, &prev1); swap(&prev1, &cur)
        warm += 1
        if warm < 5 { return 0 }

        // Subtract the local average and scale, so quiet and loud count equally.
        let am = Float(1 / (0.4 * frameRate)), ae = Float(1 / (3 * frameRate))
        mean += am * (flux - mean)
        let v = max(0, flux - mean)
        energy += max(ae, 1 / Float(warm)) * (v * v - energy)
        return min(v / (energy.squareRoot() + 1e-3), 5)
    }
}
