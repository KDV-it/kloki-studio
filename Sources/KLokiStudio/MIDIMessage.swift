import Foundation

/// A MIDI 1.0 channel voice message. Channels are 0-based (0 = channel 1).
enum MIDIMessage {
    case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
    case noteOff(channel: UInt8, note: UInt8, velocity: UInt8)
    case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
    case programChange(channel: UInt8, program: UInt8)
    /// 14-bit value, 8192 = center.
    case pitchBend(channel: UInt8, value: UInt16)
    /// Channel aftertouch.
    case channelPressure(channel: UInt8, value: UInt8)
    /// Per-note (polyphonic) aftertouch.
    case polyPressure(channel: UInt8, note: UInt8, value: UInt8)

    /// Parses a 32-bit Universal MIDI Packet word of message type 0x2
    /// (MIDI 1.0 channel voice). Returns nil for messages we do not handle yet.
    init?(umpWord word: UInt32) {
        guard word >> 28 == 0x2 else { return nil }
        let statusByte = UInt8((word >> 16) & 0xFF)
        let status = statusByte & 0xF0
        let channel = statusByte & 0x0F
        let data1 = UInt8((word >> 8) & 0x7F)
        let data2 = UInt8(word & 0x7F)

        switch status {
        case 0x90:
            // Note On with velocity 0 means Note Off by convention.
            self = data2 == 0
                ? .noteOff(channel: channel, note: data1, velocity: 0)
                : .noteOn(channel: channel, note: data1, velocity: data2)
        case 0x80:
            self = .noteOff(channel: channel, note: data1, velocity: data2)
        case 0xB0:
            self = .controlChange(channel: channel, controller: data1, value: data2)
        case 0xC0:
            self = .programChange(channel: channel, program: data1)
        case 0xE0:
            self = .pitchBend(channel: channel, value: UInt16(data2) << 7 | UInt16(data1))
        case 0xD0:
            self = .channelPressure(channel: channel, value: data1)
        case 0xA0:
            self = .polyPressure(channel: channel, note: data1, value: data2)
        default:
            return nil
        }
    }

    var summary: String {
        switch self {
        case let .noteOn(channel, note, velocity):
            return "Note On    \(NoteName.name(for: note)) (\(note))  vel \(velocity)  ch \(channel + 1)"
        case let .noteOff(channel, note, _):
            return "Note Off   \(NoteName.name(for: note)) (\(note))  ch \(channel + 1)"
        case let .controlChange(channel, controller, value):
            return "CC \(controller)  value \(value)  ch \(channel + 1)"
        case let .programChange(channel, program):
            return "Program \(program)  ch \(channel + 1)"
        case let .pitchBend(channel, value):
            return "Pitch Bend \(Int(value) - 8192)  ch \(channel + 1)"
        case let .channelPressure(channel, value):
            return "Aftertouch \(value)  ch \(channel + 1)"
        case let .polyPressure(channel, note, value):
            return "Poly Aftertouch \(NoteName.name(for: note)) \(value)  ch \(channel + 1)"
        }
    }
}

enum NoteName {
    private static let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]

    /// Uses the convention where middle C (60) is C4.
    static func name(for note: UInt8) -> String {
        "\(names[Int(note) % 12])\(Int(note) / 12 - 1)"
    }
}
