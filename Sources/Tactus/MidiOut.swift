import BeatEngine
import CoreMIDI
import Foundation

struct MidiDestination {
    let ref: MIDIEndpointRef
    let id: Int32
    let name: String
}

/// Sends the clock to its own virtual port ("Tactus") and to selected MIDI outputs.
final class MidiOut {
    var onChange: (() -> Void)?
    private var client = MIDIClientRef()
    private var source = MIDIEndpointRef()
    private var port = MIDIPortRef()
    private let lock = NSLock()
    private var targets: [MIDIEndpointRef] = []

    init() {
        MIDIClientCreateWithBlock("Tactus" as CFString, &client) { [weak self] note in
            if note.pointee.messageID == .msgSetupChanged {
                DispatchQueue.main.async { self?.onChange?() }
            }
        }
        MIDISourceCreate(client, "Tactus" as CFString, &source)
        // Fixed ID, so other programs recognize the port after a restart.
        MIDIObjectSetIntegerProperty(source, kMIDIPropertyUniqueID, 0x5441_4354)
        MIDIOutputPortCreate(client, "Tactus out" as CFString, &port)
    }

    static func destinations() -> [MidiDestination] {
        (0..<MIDIGetNumberOfDestinations()).compactMap { i in
            let ref = MIDIGetDestination(i)
            guard ref != 0 else { return nil }
            var id: Int32 = 0
            MIDIObjectGetIntegerProperty(ref, kMIDIPropertyUniqueID, &id)
            var name: Unmanaged<CFString>?
            MIDIObjectGetStringProperty(ref, kMIDIPropertyDisplayName, &name)
            return MidiDestination(ref: ref, id: id, name: (name?.takeRetainedValue() as String?) ?? "MIDI output \(i + 1)")
        }
    }

    func select(_ ids: Set<Int32>) {
        let refs = Self.destinations().filter { ids.contains($0.id) }.map(\.ref)
        lock.lock(); targets = refs; lock.unlock()
    }

    func send(_ events: [ClockEvent]) {
        guard !events.isEmpty else { return }
        lock.lock(); let out = targets; lock.unlock()
        for e in events {
            var byte: UInt8
            switch e {
            case .tick: byte = 0xF8
            case .start: byte = 0xFA
            case .stop: byte = 0xFC
            }
            var list = MIDIPacketList()
            withUnsafeMutablePointer(to: &list) { l in
                let p = MIDIPacketListInit(l)
                _ = MIDIPacketListAdd(l, MemoryLayout<MIDIPacketList>.size, p, mach_absolute_time(), 1, &byte)
                MIDIReceived(source, l)
                for t in out { MIDISend(port, t, l) }
            }
        }
    }
}
