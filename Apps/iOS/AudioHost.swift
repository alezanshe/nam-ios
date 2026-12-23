import AVFoundation
import Foundation
import Combine

@MainActor
final class AudioHost: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var starting = false
    @Published private(set) var stats = RemoteAudioStats()
    @Published private(set) var routeName = ""
    @Published private(set) var outputDb: Float = -12
    @Published private(set) var muted = false
    var busy: Bool { running || starting }
    private var startToken = UUID()

    func setOutput(db: Float, muted: Bool) {
        guard db.isFinite else { return }
        outputDb = min(0, max(-60, db)); self.muted = muted
        if let audio { remote_audio_set_output(audio, outputDb, muted ? 1 : 0) }
    }
    func pollStats() {
        guard let audio, running else { return }
        var snapshot = RemoteAudioStats()
        remote_audio_stats(audio, &snapshot)
        stats = snapshot
    }
    static func displayName(_ name: String?) -> String? {
        guard let name else { return nil }
        if let separator = name.range(of: "--"), UUID(uuidString: String(name[..<separator.lowerBound])) != nil {
            return String(name[separator.upperBound...])
        }
        return name
    }
    @Published private(set) var message = "Stopped"
    @Published private(set) var rateConversionLatencyMs: Double = 0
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

    private var activeRoute: [String] = []
    private func routeSignature(_ session: AVAudioSession) -> [String] {
        session.currentRoute.inputs.map { "in:" + $0.uid } +
        session.currentRoute.outputs.map { "out:" + $0.uid }
    }

    private func observeSession() {
        guard observers.isEmpty else { return }
        let token = startToken
        for name in [AVAudioSession.routeChangeNotification, AVAudioSession.interruptionNotification, AVAudioSession.mediaServicesWereResetNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let interruption = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                Task { @MainActor in
                    guard let self, self.running, self.startToken == token else { return }
                    let session = AVAudioSession.sharedInstance()
                    if name == AVAudioSession.routeChangeNotification {
                        guard self.routeSignature(session) != self.activeRoute ||
                            abs(session.sampleRate - self.sampleRate) > 0.01 ||
                            abs(session.ioBufferDuration - self.bufferDuration) > 0.000001 else { return }
                    }
                    if name == AVAudioSession.interruptionNotification,
                       interruption == AVAudioSession.InterruptionType.ended.rawValue { return }
                    self.stop()
                    self.message = name == AVAudioSession.routeChangeNotification
                        ? "USB route or format changed; restart audio"
                        : "Audio interrupted or reset; restart audio"
                }
            })
        }
    }

    func start(inputChannel: Int, bufferFrames: Int) async {
        guard !busy, (0..<32).contains(inputChannel), [32,64,128,256,512].contains(bufferFrames) else { return }
        starting = true
        message = "Preparing USB audio"
        let token = UUID()
        startToken = token
        let permitted = await AVAudioApplication.requestRecordPermission()
        guard token == startToken else { return }
        defer { starting = false }
        guard permitted else {
            message = "Microphone permission denied"; return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [])
            try session.setPreferredSampleRate(48000)
            try session.setPreferredIOBufferDuration(Double(bufferFrames) / 48000.0)
            try session.setActive(true)
            guard session.currentRoute.inputs.contains(where: { $0.portType == .usbAudio }),
                  session.currentRoute.outputs.contains(where: { $0.portType == .usbAudio }) else {
                throw HostError.failure("Connect a USB audio interface for input and output")
            }
            sampleRate = session.sampleRate
            bufferDuration = session.ioBufferDuration
            routeName = session.currentRoute.inputs.map(\.portName).joined(separator: ", ")
            guard inputChannel < session.inputNumberOfChannels else {
                throw HostError.failure("Selected input channel is not available on this interface")
            }
            var status: Int32 = 0
            guard let next = remote_audio_create(sampleRate, UInt32(inputChannel), &status) else {
                throw HostError.failure("RemoteIO initialization failed (OSStatus \(status))")
            }
            audio = next
            guard let engine = remote_audio_engine(next) else { throw HostError.failure("Engine unavailable") }
            for (slot,url) in models {
                guard url.path.withCString({ nam_engine_load(engine, UInt32(slot), $0) }) == 0 else {
                    throw HostError.failure("Slot \(slot + 1): " + String(cString: nam_engine_last_error(engine)))
                }
            }
            if let ir {
                guard ir.path.withCString({ nam_engine_load_ir(engine,$0) }) == 0 else {
                    throw HostError.failure("IR: " + String(cString: nam_engine_last_error(engine)))
                }
            }
            for (slot, value) in settings.enumerated() {
                guard nam_engine_configure(engine, UInt32(slot), value.enabled ? 1 : 0, value.inputDb, value.outputDb) == 0 else { throw HostError.failure("Slot configuration failed") }
            }
            guard nam_engine_gate(engine, Int32(gateMode), gateThreshold) == 0 else { throw HostError.failure("Gate configuration failed") }
            rateConversionLatencyMs = 1000 * nam_engine_latency_samples(engine) / sampleRate
            remote_audio_set_output(next, outputDb, muted ? 1 : 0)
            activeRoute = routeSignature(session)
            observeSession()
            let result = remote_audio_start(next)
            guard result == 0 else { throw HostError.failure("Audio start failed (OSStatus \(result))") }
            running = true
            message = "USB audio active"
        } catch {
            stop()
            message = error.localizedDescription
        }
    }

    func stop() {
        startToken = UUID()
        starting = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        if let audio { remote_audio_destroy(audio) }
        audio = nil
        running = false
        routeName = ""
        activeRoute = []
        stats = RemoteAudioStats()
        sampleRate = 0; bufferDuration = 0; rateConversionLatencyMs = 0
        try? AVAudioSession.sharedInstance().setActive(false)
        message = "Stopped"
    }

    @Published private(set) var assetNames = Array<String?>(repeating: nil, count: 4)
    @Published private(set) var irAssetName: String?

    private var gateMode = 2
    private var gateThreshold: Float = -55
    func configureGate(mode: Int, threshold: Float) {
        guard !busy, (0...2).contains(mode), threshold.isFinite else { return }
        gateMode = mode; gateThreshold = threshold
    }
    func swapSlots(_ a: Int, _ b: Int) {
        guard !busy, settings.indices.contains(a), settings.indices.contains(b) else { return }
        let first = models[a], second = models[b]
        models[a] = second; models[b] = first
        assetNames.swapAt(a,b); settings.swapAt(a,b)
    }
    func restoreAssets(_ names: [String?], irName: String?) throws {
        guard !busy, names.count == 4 else { throw HostError.failure("Stop audio before restoring assets") }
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


    func libraryAssets(ext: String) throws -> [String] {
        guard ["nam", "wav"].contains(ext) else { return [] }
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])
            .filter { url in
                guard url.pathExtension.lowercased() == ext,
                      let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
                return info.isRegularFile == true && info.isSymbolicLink != true
            }
            .map(\.lastPathComponent)
            .sorted { (Self.displayName($0) ?? $0).localizedStandardCompare(Self.displayName($1) ?? $1) == .orderedAscending }
    }

    func selectLibraryAsset(_ name: String, slot: Int?) throws {
        guard !busy else { throw HostError.failure("Stop audio before selecting assets") }
        let ext = slot == nil ? "wav" : "nam"
        guard try libraryAssets(ext: ext).contains(name) else { throw HostError.failure("Asset is not in the local library") }
        var names = assetNames
        var nextIR = irAssetName
        if let slot {
            guard names.indices.contains(slot) else { throw HostError.failure("Invalid slot") }
            names[slot] = name
        } else { nextIR = name }
        try restoreAssets(names, irName: nextIR)
        message = "Selected " + (Self.displayName(name) ?? name)
    }

    func importFile(_ url: URL, slot: Int?) {
        guard !busy else { message = "Stop audio before importing"; return }
        let ext = url.pathExtension.lowercased()
        guard (slot != nil && ext == "nam") || (slot == nil && ext == "wav") else {
            message = "Unsupported file"; return
        }
        if let slot, !(0..<4).contains(slot) { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let original = String(url.deletingPathExtension().lastPathComponent.prefix(40))
            let dest = dir.appendingPathComponent(UUID().uuidString + "--" + original).appendingPathExtension(ext)
            try FileManager.default.copyItem(at: url, to: dest)
            if let slot { models[slot] = dest; assetNames[slot] = dest.lastPathComponent } else { ir = dest; irAssetName = dest.lastPathComponent }
            message = "Imported " + url.lastPathComponent
        } catch { message = error.localizedDescription }
    }

    func removeAsset(slot: Int?) {
        guard !busy else { return }
        if let slot {
            guard settings.indices.contains(slot) else { return }
            models[slot] = nil; assetNames[slot] = nil
        } else { ir = nil; irAssetName = nil }
        // Keep the copied file: other saved scenes and presets may reference it.
        message = "Asset removed from current scene"
    }

    private enum HostError: LocalizedError {
        case failure(String)
        var errorDescription: String? { if case let .failure(s) = self { return s }; return nil }
    }
}
