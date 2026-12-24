import AVFoundation
import AudioToolbox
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
    @Published private(set) var routeRevision = 0
    var busy: Bool { running || starting }
    private var startToken = UUID()
    nonisolated(unsafe) private var routeObserver: NSObjectProtocol?

    init() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.routeRevision &+= 1
                guard self.running else { return }
                let session = AVAudioSession.sharedInstance()
                guard !self.routeMatches(session) else {
                    self.bufferDuration = session.ioBufferDuration
                    return
                }
                self.stopForSessionChange("USB route or format changed; reconnect or retry", session: session)
            }
        }
    }

    deinit {
        if let routeObserver {
            NotificationCenter.default.removeObserver(routeObserver)
        }
    }

    func setOutput(db: Float, muted: Bool) {
        guard db.isFinite else { return }
        outputDb = min(0, max(-60, db)); self.muted = muted
        if let audio { remote_audio_set_output(audio, outputDb, muted ? 1 : 0) }
    }
    func pollStats() {
        guard let audio, running else { return }
        let session = AVAudioSession.sharedInstance()
        guard routeMatches(session) else {
            stopForSessionChange("USB route or format changed; reconnect or retry", session: session)
            return
        }
        bufferDuration = session.ioBufferDuration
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
    @Published private(set) var diagnostic = ""
    @Published private(set) var rateConversionLatencyMs: Double = 0
    @Published private(set) var sampleRate: Double = 0
    @Published private(set) var bufferDuration: Double = 0
    private var audio: OpaquePointer?
    private var models: [Int: URL] = [:]
    private var ir: URL?
    private var observers: [NSObjectProtocol] = []
    private var settings = Array(repeating: SlotSettings(), count: 4)

    func configureSlot(_ slot: Int, settings value: SlotSettings) {
        guard settings.indices.contains(slot),
              value.inputDb.isFinite, value.outputDb.isFinite,
              value.bassDb.isFinite, value.middleDb.isFinite, value.trebleDb.isFinite else { return }
        if let audio, let engine = remote_audio_engine(audio) {
            guard nam_engine_configure(engine, UInt32(slot), value.enabled ? 1 : 0, value.inputDb, value.outputDb) == 0,
                  nam_engine_configure_eq(engine, UInt32(slot), value.bassDb, value.middleDb, value.trebleDb) == 0 else {
                message = "Slot update failed"; return
            }
        }
        settings[slot] = value
    }

    func configureScene(_ values: [SlotSettings]) {
        guard values.count == 4, values.allSatisfy({
            $0.inputDb.isFinite && $0.outputDb.isFinite &&
            $0.bassDb.isFinite && $0.middleDb.isFinite && $0.trebleDb.isFinite
        }) else { return }
        if let audio, let engine = remote_audio_engine(audio) {
            let enabled = values.map { Int32($0.enabled ? 1 : 0) }
            let input = values.map { $0.inputDb }
            let output = values.map { $0.outputDb }
            let bass = values.map { $0.bassDb }
            let middle = values.map { $0.middleDb }
            let treble = values.map { $0.trebleDb }
            guard nam_engine_configure_scene(engine, enabled, input, output) == 0,
                  nam_engine_configure_scene_eq(engine, bass, middle, treble) == 0 else {
                message = "Scene update failed"; return
            }
        }
        settings = values
    }

    private var activeRoute: [String] = []
    private var activeInputChannels = 0
    private var activeOutputChannels = 0

    private func routeSignature(_ session: AVAudioSession) -> [String] {
        (session.currentRoute.inputs.map { "in:" + $0.portType.rawValue + ":" + $0.uid } +
         session.currentRoute.outputs.map { "out:" + $0.portType.rawValue + ":" + $0.uid }).sorted()
    }

    private func hasUSBRoute(_ session: AVAudioSession) -> Bool {
        let route = session.currentRoute
        let validInput = !route.inputs.isEmpty && route.inputs.allSatisfy { $0.portType == .usbAudio }
        let validOutput = !route.outputs.isEmpty && route.outputs.allSatisfy {
            $0.portType == .usbAudio || $0.portType == .headphones || $0.portType == .lineOut
        }
        return validInput && validOutput &&
            session.inputNumberOfChannels > 0 && session.outputNumberOfChannels > 0
    }

    private func routeMatches(_ session: AVAudioSession) -> Bool {
        hasUSBRoute(session) && routeSignature(session) == activeRoute &&
        abs(session.sampleRate - sampleRate) < 0.01 &&
        session.inputNumberOfChannels == activeInputChannels &&
        session.outputNumberOfChannels == activeOutputChannels
    }

    private func routeSummary(_ session: AVAudioSession) -> String {
        let inputs = session.currentRoute.inputs.map { "\($0.portName) [\($0.portType.rawValue)]" }.joined(separator: ", ")
        let outputs = session.currentRoute.outputs.map { "\($0.portName) [\($0.portType.rawValue)]" }.joined(separator: ", ")
        let available = session.availableInputs?.map(\.portName).joined(separator: ", ") ?? "unknown"
        return "In: \(inputs) (\(session.inputNumberOfChannels) ch)\nOut: \(outputs) (\(session.outputNumberOfChannels) ch)\nAvailable: \(available)\n\(session.sampleRate) Hz · \(session.ioBufferDuration * 1000) ms buffer"
    }

    private func stopForSessionChange(_ reason: String, session: AVAudioSession) {
        diagnostic = reason + "\n" + routeSummary(session)
        stop()
        message = reason
    }

    private func observeSession() {
        guard observers.isEmpty else { return }
        let token = startToken
        for name in [AVAudioSession.interruptionNotification,
                     AVAudioSession.mediaServicesWereResetNotification, AVAudioSession.mediaServicesWereLostNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let interruption = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                Task { @MainActor in
                    guard let self, self.running, self.startToken == token else { return }
                    let session = AVAudioSession.sharedInstance()
                    if name == AVAudioSession.interruptionNotification,
                       interruption == AVAudioSession.InterruptionType.ended.rawValue { return }
                    self.stopForSessionChange("Audio interrupted or reset; retry connection", session: session)
                }
            })
        }
    }

    func start(inputChannel: Int, bufferFrames: Int) async {
        guard !busy, (0..<32).contains(inputChannel), [32,64,128,256,512].contains(bufferFrames) else { return }
        starting = true
        message = "Preparing USB audio"
        diagnostic = ""
        let token = UUID()
        startToken = token
        let permitted = await AVAudioApplication.requestRecordPermission()
        guard token == startToken else { return }
        defer { if token == startToken { starting = false } }
        guard permitted else {
            message = "Microphone permission denied"; return
        }
        let session = AVAudioSession.sharedInstance()
        var stage = "Audio session"
        do {
            try session.setCategory(.playAndRecord, mode: .measurement, options: [])
            if let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) {
                try? session.setPreferredInput(usb)
            }
            try? session.overrideOutputAudioPort(.none)
            try session.setPreferredSampleRate(48000)
            try session.setPreferredIOBufferDuration(Double(bufferFrames) / 48000.0)
            try session.setActive(true)
            stage = "USB routing"
            // Activating the session can precede the external route becoming available.
            // Request the USB input when necessary, then wait briefly for full duplex.
            for attempt in 0..<20 {
                if hasUSBRoute(session) { break }
                if attempt % 4 == 0 {
                    if !session.currentRoute.inputs.contains(where: { $0.portType == .usbAudio }),
                       let usb = session.availableInputs?.first(where: { $0.portType == .usbAudio }) {
                        try? session.setPreferredInput(usb)
                    }
                    try? session.overrideOutputAudioPort(.none)
                }
                try await Task.sleep(nanoseconds: 100_000_000)
                guard token == startToken else { return }
            }
            guard hasUSBRoute(session) else {
                throw HostError.failure("USB audio interface not routed")
            }
            let maxIn = min(32, max(1, session.maximumInputNumberOfChannels))
            let maxOut = min(32, max(1, session.maximumOutputNumberOfChannels))
            var formatAdjusted = false
            if session.inputNumberOfChannels < maxIn {
                try? session.setPreferredInputNumberOfChannels(maxIn)
                formatAdjusted = true
            }
            if session.outputNumberOfChannels < maxOut {
                try? session.setPreferredOutputNumberOfChannels(maxOut)
                formatAdjusted = true
            }
            try? session.setPreferredSampleRate(48000)
            try? session.setPreferredIOBufferDuration(Double(bufferFrames) / 48000.0)
            if formatAdjusted {
                try await Task.sleep(nanoseconds: 50_000_000)
                guard token == startToken else { return }
            }
            guard hasUSBRoute(session) else {
                throw HostError.failure("USB route lost while configuring channels")
            }
            sampleRate = session.sampleRate
            bufferDuration = session.ioBufferDuration
            routeName = session.currentRoute.inputs.map(\.portName).joined(separator: ", ")
            guard sampleRate > 0 else {
                throw HostError.failure("Invalid USB sample rate (\(sampleRate) Hz)")
            }
            guard inputChannel < session.inputNumberOfChannels else {
                throw HostError.failure("Selected input channel \(inputChannel + 1) is not available (\(session.inputNumberOfChannels) ch)")
            }
            activeRoute = routeSignature(session)
            activeInputChannels = session.inputNumberOfChannels
            activeOutputChannels = session.outputNumberOfChannels
            stage = "RemoteIO initialization"
            var status: Int32 = 0
            guard let next = remote_audio_create(
                sampleRate,
                UInt32(activeInputChannels),
                UInt32(activeOutputChannels),
                UInt32(inputChannel),
                &status
            ) else {
                throw HostError.failure("RemoteIO initialization failed (OSStatus \(status))")
            }
            audio = next
            guard let engine = remote_audio_engine(next) else { throw HostError.failure("Engine unavailable") }
            stage = "Rig loading"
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
                guard nam_engine_configure(engine, UInt32(slot), value.enabled ? 1 : 0, value.inputDb, value.outputDb) == 0,
                      nam_engine_configure_eq(engine, UInt32(slot), value.bassDb, value.middleDb, value.trebleDb) == 0 else {
                    throw HostError.failure("Slot configuration failed")
                }
            }
            guard nam_engine_gate(engine, Int32(gateMode), gateThreshold) == 0 else { throw HostError.failure("Gate configuration failed") }
            rateConversionLatencyMs = 1000 * nam_engine_latency_samples(engine) / sampleRate
            remote_audio_set_output(next, outputDb, muted ? 1 : 0)
            stage = "RemoteIO start"
            guard routeMatches(session) else { throw HostError.failure("USB route changed during initialization") }
            observeSession()
            let result = remote_audio_start(next)
            guard result == 0 else { throw HostError.failure("Audio start failed (OSStatus \(result))") }
            guard routeMatches(session) else { throw HostError.failure("USB route changed during audio start") }
            running = true
            bufferDuration = session.ioBufferDuration
            diagnostic = routeSummary(session)
            message = "USB audio active"
        } catch {
            guard token == startToken else { return }
            let reason = "\(stage): \(error.localizedDescription)"
            stopForSessionChange(reason, session: session)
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
        activeInputChannels = 0; activeOutputChannels = 0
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
        guard !starting, (0...2).contains(mode), threshold.isFinite else { return }
        if let audio, let engine = remote_audio_engine(audio) {
            guard nam_engine_gate(engine, Int32(mode), threshold) == 0 else { message = "Gate update failed"; return }
        }
        gateMode = mode; gateThreshold = threshold
    }

    // Prepare everything on the control thread. Only publish a complete graph;
    // failed parsing, rate adaptation or IR loading leaves the old graph untouched.
    private func applyRig(_ next: [Int: URL], ir nextIR: URL?, values: [SlotSettings],
                          mode: Int, threshold: Float) throws {
        guard !starting, values.count == 4, (0...2).contains(mode), threshold.isFinite,
              values.allSatisfy({
                  $0.inputDb.isFinite && $0.outputDb.isFinite &&
                  $0.bassDb.isFinite && $0.middleDb.isFinite && $0.trebleDb.isFinite
              }) else {
            throw HostError.failure("Rig is not ready to edit")
        }
        if next != models || nextIR != ir {
            let rate = sampleRate > 0 ? sampleRate : 48000
            guard let candidate = nam_engine_create(rate, 4096) else { throw HostError.failure("Cannot allocate rig") }
            var committed = false
            defer { if !committed { nam_engine_destroy(candidate) } }
            for slot in 0..<4 {
                if let url = next[slot] {
                    guard url.path.withCString({ nam_engine_load(candidate, UInt32(slot), $0) }) == 0 else {
                        throw HostError.failure("Slot \(slot + 1), \(Self.displayName(url.lastPathComponent) ?? url.lastPathComponent): " + String(cString: nam_engine_last_error(candidate)))
                    }
                }
            }
            if let nextIR {
                guard nextIR.path.withCString({ nam_engine_load_ir(candidate, $0) }) == 0 else {
                    throw HostError.failure("IR: " + String(cString: nam_engine_last_error(candidate)))
                }
            }
            let enabled = values.map { Int32($0.enabled ? 1 : 0) }
            let input = values.map { $0.inputDb }
            let output = values.map { $0.outputDb }
            let bass = values.map { $0.bassDb }
            let middle = values.map { $0.middleDb }
            let treble = values.map { $0.trebleDb }
            guard nam_engine_configure_scene(candidate, enabled, input, output) == 0,
                  nam_engine_configure_scene_eq(candidate, bass, middle, treble) == 0,
                  nam_engine_gate(candidate, Int32(mode), threshold) == 0 else {
                throw HostError.failure("Rig parameters rejected")
            }
            if let audio, running {
                let latency = 1000 * nam_engine_latency_samples(candidate) / rate
                guard remote_audio_replace_engine(audio, candidate) == 0 else {
                    throw HostError.failure("Cannot queue audio graph")
                }
                committed = true
                rateConversionLatencyMs = latency
            }
        } else {
            configureScene(values)
            configureGate(mode: mode, threshold: threshold)
        }
        models = next; ir = nextIR
        settings = values; gateMode = mode; gateThreshold = threshold
        assetNames = (0..<4).map { next[$0]?.lastPathComponent }
        irAssetName = nextIR?.lastPathComponent
        message = running ? "USB audio active" : "Rig updated"
    }

    @discardableResult func swapSlots(_ a: Int, _ b: Int) -> Bool {
        guard !starting, settings.indices.contains(a), settings.indices.contains(b) else { return false }
        var next = models
        next[a] = models[b]; next[b] = models[a]
        var values = settings; values.swapAt(a,b)
        do {
            try applyRig(next, ir: ir, values: values, mode: gateMode, threshold: gateThreshold)
            return true
        } catch { message = error.localizedDescription; return false }
    }

    func restoreAssets(_ names: [String?], irName: String?, values: [SlotSettings]? = nil,
                       mode: Int? = nil, threshold: Float? = nil) throws {
        guard !starting, names.count == 4 else { throw HostError.failure("Rig is not ready to edit") }
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        func resolve(_ name: String, extensions: [String]) throws -> URL {
            guard name == (name as NSString).lastPathComponent,
                  extensions.contains(URL(fileURLWithPath: name).pathExtension.lowercased()) else { throw HostError.failure("Invalid asset name") }
            let url = dir.appendingPathComponent(name)
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw HostError.failure("Invalid asset: " + name) }
            return url
        }
        var next: [Int: URL] = [:]
        for (i, name) in names.enumerated() { if let name { next[i] = try resolve(name, extensions: ["nam", "wav"]) } }
        let nextIR = try irName.map { try resolve($0, extensions: ["wav"]) }
        try applyRig(next, ir: nextIR, values: values ?? settings, mode: mode ?? gateMode, threshold: threshold ?? gateThreshold)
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
        guard !starting else { throw HostError.failure("Audio is starting") }
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        guard (slot == nil ? ext == "wav" : ["nam", "wav"].contains(ext)),
              try libraryAssets(ext: ext).contains(name) else { throw HostError.failure("Asset is not in the local library") }
        var names = assetNames
        var nextIR = irAssetName
        if let slot {
            guard names.indices.contains(slot) else { throw HostError.failure("Invalid slot") }
            names[slot] = name
        } else { nextIR = name }
        try restoreAssets(names, irName: nextIR)
        message = "Selected " + (Self.displayName(name) ?? name)
    }

    // Keep WAV IRs in the mono signal path. Stereo imports are averaged offline,
    // preserving the source sample rate and writing 24-bit PCM.
    private func copyIR(_ source: URL, to dest: URL) throws {
        let file = try AVAudioFile(forReading: source, commonFormat: .pcmFormatFloat32, interleaved: false)
        let format = file.processingFormat
        guard file.length > 0, file.length <= 65536, format.sampleRate > 0,
              (1...2).contains(format.channelCount) else {
            throw HostError.failure("IR must be a mono or stereo WAV of 1–65536 samples per channel")
        }
        if format.channelCount == 1 { try FileManager.default.copyItem(at: source, to: dest); return }
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)),
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let output = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: input.frameCapacity) else {
            throw HostError.failure("Cannot allocate IR conversion")
        }
        try file.read(into: input)
        guard input.frameLength > 0, let channels = input.floatChannelData, let out = output.floatChannelData else {
            throw HostError.failure("Cannot decode WAV")
        }
        output.frameLength = input.frameLength
        for i in 0..<Int(input.frameLength) { out[0][i] = 0.5 * (channels[0][i] + channels[1][i]) }
        let writer = try AVAudioFile(forWriting: dest, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false
        ], commonFormat: .pcmFormatFloat32, interleaved: false)
        try writer.write(from: output)
    }

    func importFile(_ url: URL, slot: Int?) {
        guard !starting else { message = "Audio is starting"; return }
        let ext = url.pathExtension.lowercased()
        guard (slot == nil ? ext == "wav" : ["nam", "wav"].contains(ext)) else {
            message = "Choose a .nam capture or .wav impulse response"; return
        }
        if let slot, !(0..<4).contains(slot) { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var created: URL?
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let original = String(url.deletingPathExtension().lastPathComponent.prefix(40))
            let dest = dir.appendingPathComponent(UUID().uuidString + "--" + original).appendingPathExtension(ext)
            created = dest
            if ext == "wav" { try copyIR(url, to: dest) }
            else { try FileManager.default.copyItem(at: url, to: dest) }
            var next = models
            var nextIR = ir
            if let slot { next[slot] = dest } else { nextIR = dest }
            try applyRig(next, ir: nextIR, values: settings, mode: gateMode, threshold: gateThreshold)
            message = "Imported " + url.lastPathComponent
        } catch {
            if let created { try? FileManager.default.removeItem(at: created) }
            message = error.localizedDescription
        }
    }

    @discardableResult func removeAsset(slot: Int?) -> Bool {
        guard !starting else { return false }
        var next = models, values = settings
        var nextIR = ir
        if let slot {
            guard settings.indices.contains(slot) else { return false }
            next[slot] = nil; values[slot] = SlotSettings()
        } else { nextIR = nil }
        do {
            try applyRig(next, ir: nextIR, values: values, mode: gateMode, threshold: gateThreshold)
            message = "Asset removed from current scene"
            return true
        } catch { message = error.localizedDescription; return false }
    }

    private enum HostError: LocalizedError {
        case failure(String)
        var errorDescription: String? { if case let .failure(s) = self { return s }; return nil }
    }
}


