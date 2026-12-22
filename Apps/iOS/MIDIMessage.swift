import Foundation

enum MIDIMessage: Equatable {
    case controlChange(channel: Int, controller: Int, value: Int)
    case programChange(channel: Int, program: Int)

    init?(word: UInt32) {
        // MIDI 1.0 channel voice UMP, message type 2.
        guard (word >> 28) == 2 else { return nil }
        let status = Int((word >> 16) & 0xff)
        let a = Int((word >> 8) & 0x7f)
        let b = Int(word & 0x7f)
        let channel = status & 0xf
        switch status & 0xf0 {
        case 0xb0: self = .controlChange(channel: channel, controller: a, value: b)
        case 0xc0: self = .programChange(channel: channel, program: a)
        default: return nil
        }
    }
}

enum MIDITarget: Codable, Equatable {
    case scene(Int)
    case slotBypass(Int)
    case slotInputGain(Int)
    case slotOutputGain(Int)
}
struct MIDIBinding: Codable, Equatable {
    var channel: Int
    var controller: Int
    var target: MIDITarget
    func matches(_ message: MIDIMessage) -> Bool {
        if case let .controlChange(ch, cc, _) = message {
            return channel == ch && controller == cc
        }
        return false
    }
}
