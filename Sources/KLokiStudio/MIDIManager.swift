import CoreMIDI
import Foundation

struct MIDISource: Identifiable, Hashable {
    let id: MIDIUniqueID
    let name: String
    let manufacturer: String
}

/// Owns the CoreMIDI client, keeps the list of input devices up to date,
/// listens to all of them and parses what they send.
final class MIDIManager: ObservableObject {
    @Published private(set) var sources: [MIDISource] = []
    @Published private(set) var errorMessage: String?

    /// Called on CoreMIDI's real-time thread for every parsed message.
    /// Keep the work done here short.
    var onMessage: ((MIDIMessage, MIDIUniqueID) -> Void)?

    private var client = MIDIClientRef()
    private var inputPort = MIDIPortRef()
    private var connectedEndpoints: [MIDIEndpointRef] = []

    func start() {
        var status = MIDIClientCreateWithBlock("KLoki Studio" as CFString, &client) { [weak self] notification in
            guard notification.pointee.messageID == .msgSetupChanged else { return }
            DispatchQueue.main.async { self?.refreshSources() }
        }
        guard status == noErr else {
            errorMessage = "Could not create the MIDI client (error \(status))."
            return
        }

        status = MIDIInputPortCreateWithProtocol(
            client, "KLoki Studio Input" as CFString, ._1_0, &inputPort
        ) { [weak self] eventList, refCon in
            self?.receive(eventList, refCon: refCon)
        }
        guard status == noErr else {
            errorMessage = "Could not create the MIDI input port (error \(status))."
            return
        }

        refreshSources()
    }

    /// Reconnects to every MIDI source currently known to the system.
    /// Called on start and whenever a device is plugged in or removed.
    func refreshSources() {
        guard inputPort != 0 else { return }
        for endpoint in connectedEndpoints {
            MIDIPortDisconnectSource(inputPort, endpoint)
        }
        connectedEndpoints.removeAll()

        var found: [MIDISource] = []
        for index in 0..<MIDIGetNumberOfSources() {
            let endpoint = MIDIGetSource(index)
            guard endpoint != 0 else { continue }

            let uniqueID = Self.integerProperty(endpoint, kMIDIPropertyUniqueID) ?? 0
            let name = Self.stringProperty(endpoint, kMIDIPropertyDisplayName) ?? "Unknown device"
            let manufacturer = Self.stringProperty(endpoint, kMIDIPropertyManufacturer) ?? ""

            let refCon = UnsafeMutableRawPointer(bitPattern: Self.encode(uniqueID))
            if MIDIPortConnectSource(inputPort, endpoint, refCon) == noErr {
                connectedEndpoints.append(endpoint)
            }
            found.append(MIDISource(id: uniqueID, name: name, manufacturer: manufacturer))
        }
        sources = found
    }

    /// Must be called on the main thread.
    func sourceName(for id: MIDIUniqueID) -> String {
        sources.first { $0.id == id }?.name ?? "Unknown device"
    }

    // MARK: - Receiving

    private func receive(_ eventList: UnsafePointer<MIDIEventList>, refCon: UnsafeMutableRawPointer?) {
        let sourceID = Self.decode(refCon)
        let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \MIDIEventPacket.words) ?? 12

        for packet in eventList.unsafeSequence() {
            let wordCount = Int(packet.pointee.wordCount)
            let words = (UnsafeRawPointer(packet) + wordsOffset)
                .bindMemory(to: UInt32.self, capacity: wordCount)

            var index = 0
            while index < wordCount {
                let word = words[index]
                if let message = MIDIMessage(umpWord: word) {
                    onMessage?(message, sourceID)
                }
                index += Self.umpWordCount(forMessageType: word >> 28)
            }
        }
    }

    /// Size in 32-bit words of a Universal MIDI Packet, by its message type.
    private static func umpWordCount(forMessageType type: UInt32) -> Int {
        switch type {
        case 0x0, 0x1, 0x2, 0x6, 0x7: return 1
        case 0x3, 0x4, 0x8, 0x9, 0xA: return 2
        case 0xB, 0xC: return 3
        default: return 4
        }
    }

    // MARK: - Helpers

    /// Packs a unique ID into a pointer-sized value that is never zero,
    /// so it can travel through CoreMIDI's connection refCon.
    private static func encode(_ id: MIDIUniqueID) -> Int {
        Int(UInt32(bitPattern: id)) | (1 << 32)
    }

    private static func decode(_ refCon: UnsafeMutableRawPointer?) -> MIDIUniqueID {
        MIDIUniqueID(bitPattern: UInt32(truncatingIfNeeded: Int(bitPattern: refCon)))
    }

    private static func stringProperty(_ object: MIDIObjectRef, _ key: CFString) -> String? {
        var value: Unmanaged<CFString>?
        guard MIDIObjectGetStringProperty(object, key, &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func integerProperty(_ object: MIDIObjectRef, _ key: CFString) -> Int32? {
        var value: Int32 = 0
        guard MIDIObjectGetIntegerProperty(object, key, &value) == noErr else { return nil }
        return value
    }
}
