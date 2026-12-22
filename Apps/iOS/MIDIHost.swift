import CoreMIDI
import Foundation

@MainActor
final class MIDIHost {
    private var client: MIDIClientRef = 0
    private var port: MIDIPortRef = 0
    private var sources = Set<MIDIEndpointRef>()
    var onMessage: ((MIDIMessage) -> Void)?

    func start() throws {
        guard client == 0 else { return }
        let status = MIDIClientCreateWithBlock("NAM iOS" as CFString, &client) { [weak self] _ in
            Task { @MainActor in self?.refreshSources() }
        }
        guard status == noErr else { client = 0; throw MIDIError.status(status) }
        let result = MIDIInputPortCreateWithProtocol(client, "NAM Control" as CFString, ._1_0, &port) { [weak self] list, _ in
            // MIDI 1.0 UMP channel voice packets each occupy one word.
            // Decode directly using packet iteration, avoiding retained callback context.
            let offset = MemoryLayout<MIDIEventList>.offset(of: \.packet)!
            var packet = UnsafeRawPointer(list).advanced(by: offset).assumingMemoryBound(to: MIDIEventPacket.self)
            for _ in 0..<list.pointee.numPackets {
                let count = Int(packet.pointee.wordCount)
                let wordsOffset = MemoryLayout<MIDIEventPacket>.offset(of: \.words)!
                let words = UnsafeRawPointer(packet).advanced(by: wordsOffset).assumingMemoryBound(to: UInt32.self)
                var i = 0
                while i < count {
                    let word = words[i]
                    let type = Int(word >> 28)
                    if let decoded = MIDIMessage(word: word) {
                        Task { @MainActor in self?.onMessage?(decoded) }
                    }
                    i += [1,1,1,2,2,4,1,1,2,2,2,3,3,4,4,4][type]
                }
                packet = UnsafePointer(MIDIEventPacketNext(packet))
            }
        }
        guard result == noErr else { stop(); throw MIDIError.status(result) }
        refreshSources()
    }

    func refreshSources() {
        guard port != 0 else { return }
        let current = Set((0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) }.filter { $0 != 0 })
        for source in sources.subtracting(current) { MIDIPortDisconnectSource(port, source); sources.remove(source) }
        for source in current.subtracting(sources) {
            if MIDIPortConnectSource(port, source, nil) == noErr { sources.insert(source) }
        }
    }

    func stop() {
        if port != 0 { MIDIPortDispose(port) }
        if client != 0 { MIDIClientDispose(client) }
        port = 0; client = 0; sources.removeAll()
    }
    enum MIDIError: Error { case status(OSStatus) }
}
