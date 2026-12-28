import AVFoundation
import CoreAudio
import Foundation

struct InputDevice {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let channels: Int
}

func hostNow() -> Double { Double(AudioConvertHostTimeToNanos(AudioGetCurrentHostTime())) / 1e9 }

/// Reads audio directly from a Core Audio device, including mixing consoles with 32 channels.
final class AudioInput {
    /// Mono block, host time of the first sample in seconds.
    var onAudio: (([Float], Double) -> Void)?
    var onDevicesChanged: (() -> Void)?

    private(set) var current: InputDevice?
    private(set) var sampleRate = 48_000.0
    private var proc: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "tactus.io", qos: .userInteractive)

    init() {
        for sel in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice] {
            var a = Self.address(sel)
            _ = AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
                self?.onDevicesChanged?()
            }
        }
    }

    private static func address(_ sel: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector) -> String? {
        var a = address(sel)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func inputChannels(_ id: AudioDeviceID) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: 16)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    static func devices() -> [InputDevice] {
        var a = address(kAudioHardwarePropertyDevices)
        let sys = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(sys, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(sys, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap { id in
            let ch = inputChannels(id)
            guard ch > 0, let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
            return InputDevice(id: id, uid: uid, name: string(id, kAudioObjectPropertyName) ?? uid, channels: ch)
        }
    }

    private static func defaultInput() -> AudioDeviceID {
        var a = address(kAudioHardwarePropertyDefaultInputDevice)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        _ = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    /// `uid` nil = macOS default input. `channel` 0 = all channels mixed, otherwise 1, 2, 3…
    @discardableResult
    func start(uid: String?, channel: Int) -> Bool {
        stop()
        let all = Self.devices()
        let fallback = Self.defaultInput()
        guard let dev = uid == nil ? all.first(where: { $0.id == fallback }) : all.first(where: { $0.uid == uid })
        else { return false }

        var a = Self.address(kAudioDevicePropertyNominalSampleRate)
        var rate = 48_000.0
        var size = UInt32(MemoryLayout<Double>.size)
        _ = AudioObjectGetPropertyData(dev.id, &a, 0, nil, &size, &rate)
        sampleRate = rate

        let pick = channel > dev.channels ? 0 : channel
        let sink = onAudio
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, dev.id, ioQueue) { _, input, inTime, _, _ in
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let first = list.first, first.mNumberChannels > 0 else { return }
            let frames = Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels))
            guard frames > 0 else { return }
            var mono = [Float](repeating: 0, count: frames)
            var base = 0, used = 0
            for b in list {
                let n = Int(b.mNumberChannels)
                guard let data = b.mData?.assumingMemoryBound(to: Float.self) else { base += n; continue }
                let m = min(frames, Int(b.mDataByteSize) / (4 * max(n, 1)))
                for c in 0..<n where pick == 0 || base + c + 1 == pick {
                    for i in 0..<m { mono[i] += data[i * n + c] }
                    used += 1
                }
                base += n
            }
            if used > 1 {
                // Do not divide by the number of channels: on a mixing console most of them are silent.
                let g = 1 / Float(used).squareRoot()
                for i in 0..<frames { mono[i] *= g }
            }
            sink?(mono, Double(AudioConvertHostTimeToNanos(inTime.pointee.mHostTime)) / 1e9)
        }
        guard status == noErr, let p = proc, AudioDeviceStart(dev.id, p) == noErr else {
            if let p = proc { _ = AudioDeviceDestroyIOProcID(dev.id, p) }
            proc = nil
            return false
        }
        current = dev
        return true
    }

    /// Does the running capture still match the device (disconnected, different sample rate)?
    var isHealthy: Bool {
        guard let c = current, proc != nil else { return false }
        var a = Self.address(kAudioDevicePropertyDeviceIsAlive)
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(c.id, &a, 0, nil, &size, &alive) == noErr, alive != 0 else { return false }
        a = Self.address(kAudioDevicePropertyNominalSampleRate)
        var rate = 0.0
        size = UInt32(MemoryLayout<Double>.size)
        guard AudioObjectGetPropertyData(c.id, &a, 0, nil, &size, &rate) == noErr else { return false }
        return abs(rate - sampleRate) < 1
    }

    func stop() {
        if let c = current, let p = proc {
            _ = AudioDeviceStop(c.id, p)
            _ = AudioDeviceDestroyIOProcID(c.id, p)
        }
        proc = nil
        current = nil
    }
}
