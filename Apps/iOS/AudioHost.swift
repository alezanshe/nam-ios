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
    private var observers: [NSObjectProtocol] = []
    private var settings = Array(repeating: SlotSettings(), count: 4)

    func configureSlot(_ slot: Int, settings value: SlotSettings) {
        guard settings.indices.contains(slot), value.inputDb.isFinite, value.outputDb.isFinite else { return }
        if let audio, let engine = remote_audio_engine(audio) {
            guard nam_engine_configure(engine, UInt32(slot), value.enabled ? 1 : 0, value.inputDb, value.outputDb) == 0 else { message = "Slot update failed"; return }
        }
        settings[slot] = value
    }

    func configureScene(_ values: [SlotSettings]) {
        guard values.count == 4, values.allSatisfy({ $0.inputDb.isFinite && $0.outputDb.isFinite }) else { return }
        if let audio, let engine = remote_audio_engine(audio) {
            let enabled = values.map { Int32($0.enabled ? 1 : 0) }
            let input = values.map { $0.inputDb }
            let output = values.map { $0.outputDb }
            guard nam_engine_configure_scene(engine, enabled, input, output) == 0 else { message = "Scene update failed"; return }
        }
        settings = values
    }

    private func observeSession() {
        guard observers.isEmpty else { return }
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.running else { return }
                    self.stop()
                    self.message = "Audio route or session changed; restart manually"
                }
            })
        }
    }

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
            for (slot, value) in settings.enumerated() {
                guard nam_engine_configure(engine, UInt32(slot), value.enabled ? 1 : 0, value.inputDb, value.outputDb) == 0 else { throw HostError.failure("Slot configuration failed") }
            }
            guard nam_engine_gate(engine, Int32(gateMode), gateThreshold) == 0 else { throw HostError.failure("Gate configuration failed") }
            observeSession()
            guard remote_audio_start(next) == 0 else { throw HostError.failure("Audio start failed") }
            running = true
            message = "USB audio active"
        } catch {
            stop()
            message = error.localizedDescription
        }
    }

    func stop() {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if let audio { remote_audio_destroy(audio) }
        audio = nil
        running = false
        try? AVAudioSession.sharedInstance().setActive(false)
        message = "Stopped"
    }

    @Published private(set) var assetNames = Array<String?>(repeating: nil, count: 4)
    @Published private(set) var irAssetName: String?

    private var gateMode = 2
    private var gateThreshold: Float = -55
    func configureGate(mode: Int, threshold: Float) {
        guard !running, (0...2).contains(mode), threshold.isFinite else { return }
        gateMode = mode; gateThreshold = threshold
    }
    func swapSlots(_ a: Int, _ b: Int) {
        guard !running, settings.indices.contains(a), settings.indices.contains(b) else { return }
        let first = models[a], second = models[b]
        models[a] = second; models[b] = first
        assetNames.swapAt(a,b); settings.swapAt(a,b)
    }
    func restoreAssets(_ names: [String?], irName: String?) throws {
        guard !running, names.count == 4 else { throw HostError.failure("Stop audio before restoring assets") }
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        func resolve(_ name: String, ext: String) throws -> URL {
            guard name == (name as NSString).lastPathComponent, URL(fileURLWithPath: name).pathExtension.lowercased() == ext else { throw HostError.failure("Invalid asset name") }
            let url = dir.appendingPathComponent(name)
            guard FileManager.default.fileExists(atPath: url.path) else { throw HostError.failure("Missing asset: " + name) }
            return url
        }
        var next: [Int: URL] = [:]
        for (i, name) in names.enumerated() { if let name { next[i] = try resolve(name, ext: "nam") } }
        let nextIR = try irName.map { try resolve($0, ext: "wav") }
        models = next; ir = nextIR; assetNames = names; irAssetName = irName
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
            if let slot { models[slot] = dest; assetNames[slot] = dest.lastPathComponent } else { ir = dest; irAssetName = dest.lastPathComponent }
            message = "Imported " + url.lastPathComponent
        } catch { message = error.localizedDescription }
    }

    private enum HostError: LocalizedError {
        case failure(String)
        var errorDescription: String? { if case let .failure(s) = self { return s }; return nil }
    }
}
