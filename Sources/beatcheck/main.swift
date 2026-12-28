import Foundation
import BeatEngine

// Usage: beatcheck file.wav [slow|normal|fast]   (16-bit PCM)
let args = CommandLine.arguments
guard args.count > 1, let d = FileManager.default.contents(atPath: args[1]), d.count > 44 else {
    print("usage: beatcheck file.wav [slow|normal|fast]"); exit(1)
}
func u16(_ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
var pos = 12, ch = 1, sr = 44100, dataAt = 0, dataLen = 0
while pos + 8 <= d.count {
    let id = String(decoding: d[pos..<pos + 4], as: UTF8.self), len = u32(pos + 4)
    if id == "fmt " {
        ch = u16(pos + 10); sr = u32(pos + 12)
        guard u16(pos + 22) == 16 else { print("16-bit PCM only"); exit(1) }
    }
    if id == "data" { dataAt = pos + 8; dataLen = min(len, d.count - dataAt); break }
    pos += 8 + len + (len & 1)
}
var x = [Float](); x.reserveCapacity(dataLen / 2 / ch)
for f in 0..<dataLen / 2 / ch {
    var s: Float = 0
    for c in 0..<ch { s += Float(Int16(bitPattern: UInt16(u16(dataAt + 2 * (f * ch + c))))) / 32768 }
    x.append(s / Float(ch))
}

let tr = BeatTracker(sampleRate: Double(sr))
if args.count > 2 { tr.range = ["slow": .slow, "fast": .fast][args[2]] ?? .normal }
var clock = ClockModel()
var ticks = 0, fresh = true
let began = Date()
// Same order as live: feed an audio block, then advance the clock to the end of that block.
let block = 128
var i = 0
while i + block <= x.count {
    x.withUnsafeBufferPointer { tr.process(UnsafeBufferPointer(rebasing: $0[i..<i + block])) }
    i += block
    let t = Double(i) / Double(sr)
    if let e = tr.estimate {
        clock.follow(e)
        if !clock.running && e.confidence > 0.3 { clock.begin(at: t) }
    }
    for e in clock.advance(to: t) {
        if e == .start { ticks = 0; fresh = false; print("start \(t)") }
        if e == .tick && !fresh {
            if ticks % 24 == 0 {
                print(String(format: "beat %.4f %.2f %.2f", t, clock.bpm, tr.estimate?.confidence ?? 0))
            }
            ticks += 1
        }
    }
}
FileHandle.standardError.write(String(format: "%.0fx realtime\n", Double(x.count) / Double(sr) / -began.timeIntervalSinceNow).data(using: .utf8)!)
