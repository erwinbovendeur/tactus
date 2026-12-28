import Foundation

/// Small radix-2 FFT, so the core does not need Accelerate.
final class FFT {
    let n: Int
    private var cosT: [Float], sinT: [Float], rev: [Int]
    private var re: [Float], im: [Float]

    init(_ n: Int) {
        precondition(n > 1 && n & (n - 1) == 0)
        self.n = n
        cosT = (0..<n / 2).map { Float(cos(2 * Double.pi * Double($0) / Double(n))) }
        sinT = (0..<n / 2).map { Float(-sin(2 * Double.pi * Double($0) / Double(n))) }
        let bits = n.trailingZeroBitCount
        rev = (0..<n).map { i in
            var r = 0
            for b in 0..<bits where i & (1 << b) != 0 { r |= 1 << (bits - 1 - b) }
            return r
        }
        re = .init(repeating: 0, count: n)
        im = re
    }

    /// Writes the power spectrum (n/2 values) to `out`.
    func power(_ x: [Float], into out: inout [Float]) {
        for i in 0..<n { re[rev[i]] = x[i]; im[i] = 0 }
        re.withUnsafeMutableBufferPointer { re in
            im.withUnsafeMutableBufferPointer { im in
                var size = 2
                while size <= n {
                    let half = size / 2, step = n / size
                    var s = 0
                    while s < n {
                        var k = 0
                        for j in s..<s + half {
                            let c = cosT[k], d = sinT[k], q = j + half
                            let tr = re[q] * c - im[q] * d, ti = re[q] * d + im[q] * c
                            re[q] = re[j] - tr; im[q] = im[j] - ti
                            re[j] += tr; im[j] += ti
                            k += step
                        }
                        s += size
                    }
                    size *= 2
                }
                for i in 0..<n / 2 { out[i] = re[i] * re[i] + im[i] * im[i] }
            }
        }
    }
}
