import AVFoundation
import Foundation
import Combine

@MainActor
final class AudioHost: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var message = "Stopped"
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var bufferDuration: Double = 0
    private var audio: OpaquePointer?
    private var models: [Int: URL] = [:]
    private var ir: URL?

    func start() async {
        guard !running else { return }
        guard await AVAudioApplication.requestRecordPermission() else {
            message = "Microphone permission denied"; return
        }
        guard !running else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [])
            try session.setPreferredSampleRate(48000)
            try session.setPreferredIOBufferDuration(64.0 / 48000.0)
            try session.setActive(true)
            guard session.currentRoute.inputs.contains(where: { $0.portType == .usbAudio }),
                  session.currentRoute.outputs.contains(where: { $0.portType == .usbAudio }) else {
                throw HostError.failure("Connect a USB audio interface for input and output")
            }
            sampleRate = session.sampleRate
            bufferDuration = session.ioBufferDuration
            guard let next = remote_audio_create(sampleRate) else { throw HostError.failure("RemoteIO initialization failed") }
            audio = next
            guard let engine = remote_audio_engine(next) else { throw HostError.failure("Engine unavailable") }
            for (slot,url) in models {
                guard url.path.withCString({ nam_engine_load(engine, UInt32(slot), $0) }) == 0 else {
                    throw HostError.failure("Model load failed: " + url.lastPathComponent)
                }
            }
            if let ir {
                guard ir.path.withCString({ nam_engine_load_ir(engine,$0) }) == 0 else {
                    throw HostError.failure("IR load failed")
                }
            }
            guard remote_audio_start(next) == 0 else { throw HostError.failure("Audio start failed") }
            running = true
            message = "USB audio active"
        } catch {
            stop()
            message = error.localizedDescription
        }
    }

    func stop() {
        if let audio { remote_audio_destroy(audio) }
        audio = nil
        running = false
        try? AVAudioSession.sharedInstance().setActive(false)
        message = "Stopped"
    }

    func importFile(_ url: URL, slot: Int?) {
        guard !running else { message = "Stop audio before importing"; return }
        let ext = url.pathExtension.lowercased()
        guard (slot != nil && ext == "nam") || (slot == nil && ext == "wav") else {
            message = "Unsupported file"; return
        }
        if let slot, !(0..<4).contains(slot) { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let dest = dir.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: url, to: dest)
            if let slot { models[slot] = dest } else { ir = dest }
            message = "Imported " + url.lastPathComponent
        } catch { message = error.localizedDescription }
    }

    private enum HostError: LocalizedError {
        case failure(String)
        var errorDescription: String? { if case let .failure(s) = self { return s }; return nil }
    }
}
