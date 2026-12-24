import SwiftUI
import AVFoundation
import Combine
import Foundation
import UniformTypeIdentifiers

@main
struct NamIOSApp: App {
    var body: some Scene {
        WindowGroup { RigView() }
    }
}

@MainActor
struct RigView: View {
    private enum Screen: String, CaseIterable {
        case rig = "Rig", live = "Live", library = "Presets", setup = "Setup"
        var icon: String {
            switch self {
            case .rig: return "waveform.path"
            case .live: return "square.grid.2x2"
            case .library: return "folder"
            case .setup: return "slider.horizontal.3"
            }
        }
    }

    private enum Editor: Identifiable {
        case gate, model(Int), cabinet
        var id: String {
            switch self {
            case .gate: return "gate"
            case .model(let index): return "nam-\(index)"
            case .cabinet: return "cabinet"
            }
        }
        var slot: Int? {
            if case .model(let index) = self { return index }
            return nil
        }
        var title: String {
            switch self {
            case .gate: return "Noise gate"
            case .model(let index): return "Slot \(index + 1)"
            case .cabinet: return "Cabinet IR"
            }
        }
    }

    @StateObject private var host = AudioHost()
    @State private var screen: Screen = .rig
    @State private var editor: Editor?
    private let uiPreview = ProcessInfo.processInfo.arguments.contains("--ui-preview")
    @State private var dragToken = UUID()
    @State private var importing = false
    @State private var presetQuery = ""
    @State private var assetQuery = ""
    @State private var libraryNames: [String] = []
    @State private var libraryError = ""
    @AppStorage("audio.autoStartUSB") private var autoStartUSB = true
    @State private var nextUSBProbe = Date.distantPast
    @State private var needsUSBProbe = true
    @State private var lastUSBInputs: Set<String>?
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("audio.inputChannel") private var inputChannel = 0
    @AppStorage("audio.bufferFrames") private var bufferFrames = 128
    @AppStorage("midi.pcChannel") private var pcChannel = -1
    @State private var settings = Array(repeating: SlotSettings(), count: 4)
    @State private var preset = RigPreset(name: "Default Rig")
    @State private var sceneIndex = 0
    @State private var presetStatus = ""
    @State private var savedPresets: [RigPreset] = []
    @State private var midi = MIDIHost()
    @State private var midiStatus = "Disconnected"
    @State private var bindings: [MIDIBinding] = []
    @State private var learning: MIDITarget?
    @State private var midiConnected = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private func receiveMIDI(_ message: MIDIMessage) {
        switch message {
        case let .programChange(channel, program):
            if (pcChannel == -1 || pcChannel == channel), (0..<8).contains(program) { selectScene(program) }
        case let .controlChange(channel, controller, value):
            if let target = learning {
                bindings.removeAll { $0.target == target || ($0.channel == channel && $0.controller == controller) }
                bindings.append(MIDIBinding(channel: channel, controller: controller, target: target))
                if let data = try? JSONEncoder().encode(bindings) { UserDefaults.standard.set(data, forKey: "midi.bindings.v1") }
                learning = nil
                midiStatus = "Learned CC \(controller), channel \(channel + 1)"
                return
            }
            for binding in bindings where binding.matches(message) {
                switch binding.target {
                case let .scene(i): if value >= 64 { selectScene(i) }
                case let .slotBypass(i):
                    if settings.indices.contains(i) { settings[i].enabled = value >= 64 }
                case let .slotInputGain(i):
                    if settings.indices.contains(i) { settings[i].inputDb = -24 + 36 * Float(value) / 127 }
                case let .slotOutputGain(i):
                    if settings.indices.contains(i) { settings[i].outputDb = -24 + 36 * Float(value) / 127 }
                }
            }
        }
    }
    @State private var gateMode = 2
    @State private var gateThreshold: Float = -55
    @discardableResult private func swapSlots(_ a: Int, _ b: Int) -> Bool {
        guard !host.starting, settings.indices.contains(a), settings.indices.contains(b), a != b,
              host.swapSlots(a,b) else { return false }
        settings.swapAt(a,b)
        return true
    }
    private func captureScene() {
        for i in settings.indices { settings[i].asset = host.assetNames[i] }
        preset.scenes[sceneIndex].slots = settings
        preset.scenes[sceneIndex].irAsset = host.irAssetName
        preset.scenes[sceneIndex].gateMode = gateMode
        preset.scenes[sceneIndex].gateThreshold = gateThreshold
        preset.selectedScene = sceneIndex
    }
    private func copyScene(to index: Int) {
        guard preset.scenes.indices.contains(index), index != sceneIndex else { return }
        captureScene()
        let name = preset.scenes[index].name
        preset.scenes[index] = preset.scenes[sceneIndex]
        preset.scenes[index].name = name
        presetStatus = "Copied current rig to " + name
    }
    private func refreshPresets() {
        savedPresets = (try? PresetStore().listPresets()) ?? []
    }
    private func selectScene(_ index: Int) {
        guard preset.scenes.indices.contains(index) else { return }
        guard index != sceneIndex, !host.starting else { return }
        captureScene()
        let next = preset.scenes[index]
        do {
            try host.restoreAssets(next.slots.map(\.asset), irName: next.irAsset,
                                   values: next.slots, mode: next.gateMode, threshold: next.gateThreshold)
            gateMode = next.gateMode; gateThreshold = next.gateThreshold
        } catch { presetStatus = error.localizedDescription; return }
        sceneIndex = index
        preset.selectedScene = index
        settings = next.slots
        presetStatus = ""
    }
    private func savePreset() {
        do {
            captureScene()
            let store = try PresetStore()
            try store.save(preset)
            refreshPresets()
            presetStatus = "Saved"
        } catch { presetStatus = error.localizedDescription }
    }
    @discardableResult private func loadPreset(_ id: UUID) -> Bool {
        do {
            let next = try PresetStore().load(id)
            let scene = next.scenes[next.selectedScene]
            try host.restoreAssets(scene.slots.map(\.asset), irName: scene.irAsset, values: scene.slots, mode: scene.gateMode, threshold: scene.gateThreshold)
            preset = next
            sceneIndex = preset.selectedScene
            settings = preset.scenes[sceneIndex].slots
            gateMode = scene.gateMode; gateThreshold = scene.gateThreshold
            presetStatus = "Preset loaded"
            return true
        } catch { presetStatus = error.localizedDescription; return false }
    }

    private var gateName: String {
        switch gateMode {
        case 0: return "Soft"
        case 1: return "Hard"
        default: return "Bypass"
        }
    }

    private func assetTitle(_ name: String?, fallback: String) -> String {
        guard let name = AudioHost.displayName(name) else { return fallback }
        return (name as NSString).deletingPathExtension
    }

    private var outputBinding: Binding<Float> {
        Binding(get: { host.outputDb }, set: { host.setOutput(db: $0, muted: host.muted) })
    }

    private func usbInputIDs(_ session: AVAudioSession) -> Set<String>? {
        session.availableInputs.map { Set($0.filter { $0.portType == .usbAudio }.map(\.uid)) }
    }

    private func autoConnectUSB() async {
        guard !uiPreview, scenePhase == .active, autoStartUSB, !host.busy,
              editor == nil, !importing else { return }
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            do { try session.setCategory(.playAndRecord, mode: .measurement, options: []) }
            catch { return }
        }
        let ids = usbInputIDs(session) ?? []
        let routed = session.currentRoute.inputs.contains { $0.portType == .usbAudio }
            || session.currentRoute.outputs.contains { $0.portType == .usbAudio }
        if ids != lastUSBInputs {
            lastUSBInputs = ids
            nextUSBProbe = .distantPast
        }
        // Probe on launch, foreground resume, or route change even if iOS hides USB until activation.
        // Subsequent retries require USB evidence and are rate limited.
        guard needsUSBProbe || !ids.isEmpty || routed else { return }
        guard Date() >= nextUSBProbe else { return }
        needsUSBProbe = false
        nextUSBProbe = Date().addingTimeInterval(5)
        await host.start(inputChannel: inputChannel, bufferFrames: bufferFrames)
        nextUSBProbe = Date().addingTimeInterval(5)
    }

    private func retryAudio() {
        guard !host.busy else { return }
        nextUSBProbe = Date().addingTimeInterval(5)
        Task { await host.start(inputChannel: inputChannel, bufferFrames: bufferFrames) }
    }

    private func reconfigureHardware() {
        guard host.running else { return }
        host.stop()
        retryAudio()
    }

    private var transport: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "waveform")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(RigColor.accent)
                    if screen == .live {
                        Text(sceneTitle(sceneIndex))
                            .font(.headline.weight(.semibold))
                            .lineLimit(1)
                            .accessibilityLabel("Current scene, " + sceneTitle(sceneIndex))
                    } else {
                        Text("NAM")
                            .font(.system(.title3, design: .monospaced).weight(.heavy))
                    }
                }
                HStack(spacing: 5) {
                    Circle().fill(host.running ? RigColor.accent : (host.starting ? RigColor.amber : RigColor.secondary))
                        .frame(width: 6, height: 6)
                        .shadow(color: host.running ? RigColor.glow : (host.starting ? RigColor.amber.opacity(0.6) : .clear), radius: 4)
                    Text(host.running ? (host.routeName.isEmpty ? "USB active" : host.routeName) :
                         (host.starting ? "Connecting…" : "USB inactive"))
                        .font(.caption)
                        .foregroundStyle(RigColor.secondary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !host.busy {
                Button(action: retryAudio) {
                    Image(systemName: "arrow.clockwise").frame(minWidth: 24)
                }
                .buttonStyle(RigButtonStyle())
                .accessibilityLabel("Connect USB audio")
            }
            Button {
                host.setOutput(db: host.outputDb, muted: !host.muted)
            } label: {
                Image(systemName: host.muted ? "speaker.slash.fill" : "speaker.wave.2")
                    .frame(minWidth: 24)
            }
            .buttonStyle(RigButtonStyle(selected: host.muted, tint: RigColor.amber))
            .accessibilityLabel(host.muted ? "Unmute output" : "Mute output")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .frame(maxWidth: 960)
    }

    private var meters: some View {
        RigPanel {
            HStack(spacing: 14) {
                RigMeter(label: "INPUT", peak: host.stats.input_peak, running: host.running)
                RigMeter(label: "OUTPUT", peak: host.stats.output_peak, running: host.running)
            }
            HStack(spacing: 10) {
                Text("Master").font(.caption.weight(.medium))
                Slider(value: outputBinding, in: -60...0, step: 1)
                    .accessibilityLabel("Master output")
                Text("\(host.outputDb, specifier: "%.0f") dB")
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 48, alignment: .trailing)
            }
            if host.running {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        audioMetrics
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        audioMetrics
                    }
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(RigColor.secondary)
            }
            if host.stats.deadline_misses > 0 || host.stats.render_errors > 0 {
                if host.running {
                    Button { screen = .setup } label: {
                        Label("Audio timing or render errors", systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(RigColor.amber)
                            .frame(minHeight: 44, alignment: .leading)
                    }.buttonStyle(.plain)
                }
            }

        }
    }

    @ViewBuilder private var audioMetrics: some View {
        Text("\(host.sampleRate / 1000, specifier: "%.1f") kHz · \(host.stats.frames) fr")
        Text("\(host.bufferDuration * 1000, specifier: "%.2f") ms buffer")
        Text("DSP \(host.stats.load_percent, specifier: "%.0f")%")
            .foregroundStyle(host.stats.load_percent >= 80 ? RigColor.amber : RigColor.secondary)
    }

    private func sceneTitle(_ index: Int) -> String {
        let name = preset.scenes[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultName = "Scene \(index + 1)"
        if name.isEmpty || name == defaultName { return defaultName }
        return "\(index + 1) · " + name
    }

    private var presetHeader: some View {
        HStack(spacing: 10) {
            Button { screen = .library } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(preset.name)
                            .font(.title3.weight(.semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(RigColor.secondary)
                    }
                    Text(sceneTitle(sceneIndex))
                        .font(.caption)
                        .foregroundStyle(RigColor.accent)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Preset " + preset.name + ", " + preset.scenes[sceneIndex].name)
            .accessibilityHint("Opens presets")
            Button { savePreset() } label: {
                Image(systemName: "square.and.arrow.down").frame(minWidth: 24)
            }
            .buttonStyle(RigButtonStyle())
            .accessibilityLabel("Save preset")
        }
    }

    private var gateRow: some View {
        Button { openEditor(.gate) } label: {
            chainEndpoint(icon: "waveform.path", name: "Noise gate",
                          value: gateMode == 2 ? "Bypass" : "\(gateName) · \(Int(gateThreshold)) dB",
                          active: gateMode != 2)
        }.buttonStyle(.plain)
    }

    private var cabinetRow: some View {
        Button { openEditor(.cabinet) } label: {
            chainEndpoint(icon: "speaker.wave.2", name: "Cabinet IR",
                          value: assetTitle(host.irAssetName, fallback: "Off"),
                          active: host.irAssetName != nil)
        }.buttonStyle(.plain)
    }

    private func chainEndpoint(icon: String, name: String, value: String, active: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(active ? RigColor.accent : RigColor.secondary)
                .frame(width: 23)
            Text(name).font(.subheadline.weight(.medium))
            Spacer(minLength: 4)
            Text(value).font(.caption).foregroundStyle(RigColor.secondary).lineLimit(1)
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                .foregroundStyle(RigColor.secondary)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(RigColor.control, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    @ViewBuilder private func modelCard(_ index: Int, live: Bool = false) -> some View {
        if let file = host.assetNames[index] {
            occupiedModelCard(index, file: file, live: live)
        } else {
            emptyModelCard(index)
        }
    }

    private func occupiedModelCard(_ index: Int, file: String, live: Bool) -> some View {
        let enabled = settings[index].enabled
        let name = assetTitle(file, fallback: file)
        let kind = file.lowercased().hasSuffix(".wav") ? "IR" : "NAM"
        let state = enabled ? "On" : "Bypass"
        let title = "Slot \(index + 1) · \(kind) · \(state)"
        let tint = enabled ? RigColor.accent : RigColor.secondary
        return HStack(spacing: 0) {
            Button {
                if live { settings[index].enabled.toggle() }
                else { openEditor(.model(index)) }
            } label: {
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                        Text(name).font(.subheadline.weight(.semibold))
                            .lineLimit(2).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if live {
                        Image(systemName: "power").foregroundStyle(tint)
                    }
                }
                .padding(.leading, 10)
                .padding(.trailing, live ? 10 : 0)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Slot \(index + 1), " + name)
            .accessibilityValue(state)
            .accessibilityHint(live ? "Toggles bypass" : "Edit capture and gain")
            if !live {
                Button { settings[index].enabled.toggle() } label: {
                    Image(systemName: "power")
                        .foregroundStyle(tint)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(enabled ? "Bypass slot \(index + 1)" : "Enable slot \(index + 1)")
            }
        }
        .disabled(host.starting)
        .background(
            LinearGradient(colors: [RigColor.controlTop, RigColor.controlBottom],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 9)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(enabled ? RigColor.accent.opacity(0.75) : RigColor.border)
                .allowsHitTesting(false)
        }
        .shadow(color: enabled ? RigColor.glow.opacity(0.55) : .clear, radius: 6)
    }

    private func emptyModelCard(_ index: Int) -> some View {
        Button { openEditor(.model(index)) } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus").font(.subheadline.weight(.medium))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Slot \(index + 1)").font(.caption2.weight(.medium))
                    Text("Add NAM / IR").font(.subheadline.weight(.medium))
                }
            }
            .foregroundStyle(RigColor.secondary)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay {
            RoundedRectangle(cornerRadius: 9)
                .strokeBorder(RigColor.secondary.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .allowsHitTesting(false)
        }
        .disabled(host.starting)
        .accessibilityLabel("Add NAM or IR to slot \(index + 1)")
    }

    @ViewBuilder private func reorderableModel(_ index: Int) -> some View {
        if host.starting {
            modelCard(index)
        } else {
            // Validate the actual drop payload, not a stale source index or another app's text.
            modelCard(index)
                .draggable("\(dragToken.uuidString):\(index)")
                .dropDestination(for: String.self) { items, _ in
                    guard !host.starting, items.count == 1, let item = items.first else { return false }
                    let fields = item.split(separator: ":")
                    guard fields.count == 2, fields[0] == dragToken.uuidString,
                          let source = Int(fields[1]), settings.indices.contains(source), source != index else { return false }
                    guard swapSlots(source, index) else { return false }
                    dragToken = UUID()
                    return true
                }
        }
    }

    private var modelColumns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : (horizontalSizeClass == .regular ? 4 : 2)
        return Array(repeating: GridItem(.flexible(), spacing: 8), count: count)
    }

    private var chain: some View {
        RigPanel {
            RigSectionTitle(title: "Signal chain", detail: "\(host.assetNames.compactMap { $0 }.count)/4")
            gateRow
            LazyVGrid(columns: modelColumns, spacing: 8) {
                ForEach(0..<4, id: \.self) { i in reorderableModel(i) }
            }
            cabinetRow
        }
    }

    private func sceneGrid(live: Bool) -> some View {
        let minimum: CGFloat = dynamicTypeSize.isAccessibilitySize ? 135 : (live ? 135 : 70)
        let columns = !live && !dynamicTypeSize.isAccessibilitySize ? Array(repeating: GridItem(.flexible(), spacing: 7), count: 4) : [GridItem(.adaptive(minimum: minimum), spacing: 7)]
        return LazyVGrid(columns: columns, spacing: 7) {
            ForEach(0..<8, id: \.self) { i in
                let selected = sceneIndex == i
                Button { selectScene(i) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) {
                            Text(String(format: "%02d", i + 1))
                                .font((live ? Font.title2 : Font.caption2).monospacedDigit().weight(.semibold))
                                .foregroundStyle(selected ? RigColor.background : RigColor.secondary)
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "checkmark").font(.caption2.weight(.bold))
                            }
                        }
                        Text(preset.scenes[i].name)
                            .font(live ? .subheadline.weight(.semibold) : .caption.weight(.medium))
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .foregroundStyle(selected ? RigColor.background : RigColor.ink)
                    .padding(live ? 12 : 7)
                    .frame(minHeight: live ? 72 : 49, alignment: .leading)
                    .background(selected ? RigColor.accent : RigColor.control, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? RigColor.accent : RigColor.border, lineWidth: 1) }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(host.starting)
                .accessibilityLabel("Scene \(i+1), " + preset.scenes[i].name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityHint("Select scene")
            }
        }
    }

    private var scenes: some View {
        RigPanel {
            RigSectionTitle(title: "Scenes", detail: "\(sceneIndex + 1)/8")
            sceneGrid(live: false)
            HStack(spacing: 8) {
                TextField("Scene name", text: $preset.scenes[sceneIndex].name)
                    .font(.subheadline)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Edit current scene name")
                Menu {
                    ForEach(0..<8, id: \.self) { i in
                        if i != sceneIndex { Button("Scene \(i+1): " + preset.scenes[i].name) { copyScene(to: i) } }
                    }
                } label: {
                    Image(systemName: "doc.on.doc").frame(minWidth: 24)
                }
                .buttonStyle(RigButtonStyle())
                .accessibilityLabel("Copy current rig to another scene")
            }
        }
    }

    private var rigPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            presetHeader
            statusText
            chain
            meters
            scenes
        }
    }

    private var livePage: some View {
        let wide = horizontalSizeClass == .regular || verticalSizeClass == .compact
        let split = wide && !dynamicTypeSize.isAccessibilitySize
        let layout = split ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
                           : AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
        return VStack(alignment: .leading, spacing: 12) {
            statusText
            layout {
                RigPanel {
                    RigSectionTitle(title: preset.name, detail: "Scenes")
                    sceneGrid(live: true)
                }
                VStack(alignment: .leading, spacing: 12) {
                    RigPanel {
                        RigSectionTitle(title: "Captures")
                        Text("Gate: " + gateName + " · IR: " + assetTitle(host.irAssetName, fallback: "Off"))
                            .font(.caption)
                            .foregroundStyle(RigColor.secondary)
                            .lineLimit(2)
                        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: count), spacing: 8) {
                            ForEach(0..<4, id: \.self) { i in modelCard(i, live: true) }
                        }
                    }
                    meters
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder private var statusText: some View {
        if !presetStatus.isEmpty {
            Text(presetStatus)
                .font(.caption)
                .foregroundStyle(RigColor.amber)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openEditor(_ target: Editor) {
        libraryError = ""
        assetQuery = ""
        libraryNames = []
        switch target {
        case .gate: break
        case .model, .cabinet: refreshLibrary(target)
        }
        editor = target
    }

    private func refreshLibrary(_ target: Editor) {
        do {
            let wav = try host.libraryAssets(ext: "wav")
            let nam: [String] = target.slot == nil ? [] : (try host.libraryAssets(ext: "nam"))
            libraryNames = (nam + wav).sorted {
                (AudioHost.displayName($0) ?? $0).localizedStandardCompare(AudioHost.displayName($1) ?? $1) == .orderedAscending
            }
        }
        catch {
            libraryNames = []
            libraryError = error.localizedDescription
        }
    }

    private func importResult(_ result: Result<[URL], Error>, target: Editor) {
        let wasEmpty = target.slot.map { host.assetNames[$0] == nil } ?? (host.irAssetName == nil)
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            host.importFile(url, slot: target.slot)
            if host.message.hasPrefix("Imported ") {
                if let slot = target.slot { settings[slot].asset = host.assetNames[slot] }
                libraryError = ""
                if wasEmpty { editor = nil }
                else { refreshLibrary(target) }
            } else {
                libraryError = host.message
            }
        case .failure(let error):
            libraryError = error.localizedDescription
        }
    }

    private func assetPicker(_ target: Editor) -> some View {
        let current: String?
        if let index = target.slot { current = host.assetNames[index] } else { current = host.irAssetName }
        let isModel = target.slot != nil
        let results = libraryNames.filter {
            assetQuery.isEmpty || (AudioHost.displayName($0) ?? $0).localizedCaseInsensitiveContains(assetQuery)
        }
        return RigPanel {
            RigSectionTitle(title: isModel ? "NAM & IR library" : "IR library")
            if !libraryError.isEmpty {
                Text(libraryError).font(.caption).foregroundStyle(RigColor.danger)
            }
            Button { importing = true } label: {
                Label(isModel ? "Import NAM or WAV" : "Import WAV", systemImage: "plus")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(RigButtonStyle(selected: true))
            .disabled(host.starting)
            if !libraryNames.isEmpty {
                searchField("Search local files", text: $assetQuery)
            }
            if results.isEmpty {
                Text(libraryNames.isEmpty ? "No files imported yet." : "No matching files.")
                    .font(.caption)
                    .foregroundStyle(RigColor.secondary)
            }
            ForEach(results, id: \.self) { name in
                Button {
                    do {
                        try host.selectLibraryAsset(name, slot: target.slot)
                        if let index = target.slot { settings[index].asset = name }
                        libraryError = ""
                        if current == nil { editor = nil }
                    } catch { libraryError = error.localizedDescription }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: name.lowercased().hasSuffix(".wav") ? "speaker.wave.2" : "waveform")
                            .foregroundStyle(RigColor.secondary)
                        Text(AudioHost.displayName(name) ?? name)
                            .font(.subheadline)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        if current == name { Image(systemName: "checkmark").foregroundStyle(RigColor.accent) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(host.starting)
            }
            if current != nil {
                Button(role: .destructive) {
                    if host.removeAsset(slot: target.slot) {
                        if let index = target.slot { settings[index] = SlotSettings() }
                    } else { libraryError = host.message }
                } label: {
                    Label(isModel ? "Remove capture" : "Remove IR", systemImage: "trash")
                        .foregroundStyle(RigColor.danger)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RigButtonStyle())
                .disabled(host.starting)
            }
        }
    }

    private var gateControls: some View {
        RigPanel {
            RigSectionTitle(title: "Mode")
            HStack(spacing: 6) {
                ForEach([0, 1, 2], id: \.self) { mode in
                    Button { gateMode = mode } label: {
                        Text(["Soft", "Hard", "Bypass"][mode])
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RigButtonStyle(selected: gateMode == mode))
                    .accessibilityAddTraits(gateMode == mode ? .isSelected : [])
                }
            }
            HStack {
                Text("Threshold").font(.subheadline)
                Spacer()
                Text("\(gateThreshold, specifier: "%.0f") dB")
                    .font(.subheadline.monospacedDigit())
            }
            Slider(value: $gateThreshold, in: -80 ... -20, step: 1)
                .accessibilityLabel("Gate threshold")
                .disabled(gateMode == 2)
            Text(gateMode == 0 ? "Gentler attenuation for natural sustain." :
                    (gateMode == 1 ? "Faster, firmer attenuation for tight rhythm." : "Input passes through without gating."))
                .font(.caption)
                .foregroundStyle(RigColor.secondary)
        }
        .disabled(host.starting)
    }

    private func modelControls(_ index: Int) -> some View {
        RigPanel {
            RigSectionTitle(title: assetTitle(host.assetNames[index], fallback: "Empty slot"))
            Toggle("Enabled", isOn: $settings[index].enabled)
                .font(.subheadline)
                .disabled(host.starting || host.assetNames[index] == nil)
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    GainDial(name: "Input", value: $settings[index].inputDb, range: -24...12)
                    GainDial(name: "Output", value: $settings[index].outputDb, range: -24...12)
                    Button {
                        settings[index].inputDb = 0
                        settings[index].bassDb = 0
                        settings[index].middleDb = 0
                        settings[index].trebleDb = 0
                        settings[index].outputDb = 0
                    } label: {
                        Image(systemName: "arrow.counterclockwise").frame(minWidth: 24)
                    }
                    .buttonStyle(RigButtonStyle())
                    .accessibilityLabel("Reset input, EQ and output")
                }
                HStack(spacing: 12) {
                    GainDial(name: "Bass", value: $settings[index].bassDb, range: -12...12)
                    GainDial(name: "Middle", value: $settings[index].middleDb, range: -12...12)
                    GainDial(name: "Treble", value: $settings[index].trebleDb, range: -12...12)
                }
            }
            .disabled(host.starting || host.assetNames[index] == nil)
            Text("Drag to adjust · Double-tap to reset")
                .font(.caption2)
                .foregroundStyle(RigColor.secondary)
            HStack(spacing: 8) {
                Button {
                    if swapSlots(index, index - 1) { openEditor(.model(index - 1)) }
                } label: {
                    Label("Earlier", systemImage: "arrow.left").frame(maxWidth: .infinity)
                }
                .buttonStyle(RigButtonStyle())
                .disabled(host.starting || index == 0)
                Button {
                    if swapSlots(index, index + 1) { openEditor(.model(index + 1)) }
                } label: {
                    Label("Later", systemImage: "arrow.right").frame(maxWidth: .infinity)
                }
                .buttonStyle(RigButtonStyle())
                .disabled(host.starting || index == 3)
            }
        }
    }

    private func editorSheet(_ target: Editor) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(target.title).font(.title3.weight(.semibold))
                Spacer()
                Button { editor = nil } label: {
                    Image(systemName: "xmark").frame(minWidth: 24)
                }
                .buttonStyle(RigButtonStyle())
                .accessibilityLabel("Close editor")
            }
            .padding(14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch target {
                    case .gate:
                        gateControls
                    case .model(let index):
                        if uiPreview || host.assetNames[index] != nil {
                            modelControls(index)
                        }
                        assetPicker(target)
                    case .cabinet:
                        RigPanel {
                            RigSectionTitle(title: assetTitle(host.irAssetName, fallback: "Cabinet bypassed"))
                        }
                        assetPicker(target)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(RigColor.background)
        .foregroundStyle(RigColor.ink)
        .tint(RigColor.accent)
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: false) {
            importResult($0, target: target)
        }
    }

    private func searchField(_ prompt: String, text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(RigColor.secondary)
            TextField(prompt, text: text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !text.wrappedValue.isEmpty {
                Button { text.wrappedValue = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(RigColor.secondary)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(RigColor.control, in: RoundedRectangle(cornerRadius: 8))
    }

    private var presetPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            RigPanel {
                RigSectionTitle(title: "Current preset")
                TextField("Preset name", text: $preset.name)
                    .font(.subheadline)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Preset name")
                HStack(spacing: 8) {
                    Button { savePreset() } label: {
                        Text("Save").frame(maxWidth: .infinity)
                    }.buttonStyle(RigButtonStyle(selected: true))
                    Button { preset.id = UUID(); savePreset() } label: {
                        Text("Save as new").frame(maxWidth: .infinity)
                    }.buttonStyle(RigButtonStyle())
                }
                statusText
            }
            RigPanel {
                RigSectionTitle(title: "Saved presets", detail: "\(savedPresets.count)")
                searchField("Search presets", text: $presetQuery)
                if savedPresets.isEmpty {
                    Text("Save your current rig to start a preset library.")
                        .font(.caption).foregroundStyle(RigColor.secondary)
                }
                ForEach(savedPresets.filter { presetQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(presetQuery) }) { saved in
                    Button { if loadPreset(saved.id) { screen = .rig } } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "square.stack").foregroundStyle(RigColor.secondary)
                            Text(saved.name).font(.subheadline).lineLimit(2)
                            Spacer()
                            Image(systemName: saved.id == preset.id ? "checkmark" : "chevron.right")
                                .font(.caption)
                                .foregroundStyle(saved.id == preset.id ? RigColor.accent : RigColor.secondary)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(host.starting)
                }
            }
        }
    }

    private var audioSettings: some View {
        RigPanel {
            RigSectionTitle(title: "Audio interface")
            Toggle("Auto-connect USB", isOn: $autoStartUSB)
                .font(.subheadline)
            Text("Connect your USB interface to play automatically. Models, IRs and scenes can be edited while playing.")
                .font(.caption).foregroundStyle(RigColor.secondary)
            HStack(spacing: 8) {
                Button {
                    if host.running {
                        autoStartUSB = false
                        host.stop()
                    } else {
                        retryAudio()
                    }
                } label: {
                    Text(host.running ? "Disconnect USB" : (host.starting ? "Connecting…" : "Connect USB"))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(RigButtonStyle(selected: !host.running))
                .disabled(host.starting)
            }
            Picker("USB input", selection: $inputChannel) {
                ForEach(0..<max(2, Int(host.stats.input_channels)), id: \.self) { i in Text("Input \(i+1)").tag(i) }
            }
            .pickerStyle(.menu)
            .disabled(host.starting)
            Picker("Requested buffer", selection: $bufferFrames) {
                ForEach([32,64,128,256,512], id: \.self) { value in Text("\(value) frames").tag(value) }
            }
            .pickerStyle(.menu)
            .disabled(host.starting)
            Text("Changing hardware input or buffer automatically reconnects the audio interface.")
                .font(.caption)
                .foregroundStyle(RigColor.secondary)
            if !host.diagnostic.isEmpty {
                Divider().overlay(RigColor.border)
                Text("Last audio diagnostic").font(.subheadline.weight(.semibold))
                Text(host.diagnostic)
                    .foregroundStyle(RigColor.secondary)
                    .textSelection(.enabled)
            }
            if host.running {
                Divider().overlay(RigColor.border)
                Text(host.routeName).font(.subheadline.weight(.semibold))
                Text("\(host.stats.input_channels) in / \(host.stats.output_channels) out · \(host.stats.frames) callback frames")
                Text("Deadline misses: \(host.stats.deadline_misses) / \(host.stats.callbacks)")
                Text("Render errors: \(host.stats.render_errors)")
                Text("Full-scale samples before master: \(host.stats.clipped_samples)")
                if host.rateConversionLatencyMs > 0 {
                    Text("Rate conversion: +\(host.rateConversionLatencyMs, specifier: "%.2f") ms estimated DSP delay")
                }
                if host.stats.last_error != 0 {
                    Text("Last OSStatus: \(host.stats.last_error)").foregroundStyle(RigColor.danger)
                }
            }
        }
        .font(.caption.monospacedDigit())
    }

    private func toggleMIDI() {
        if midiConnected {
            midi.onMessage = nil
            midi.stop()
            learning = nil
            midiConnected = false
            midiStatus = "Disconnected"
        } else {
            do {
                midi.onMessage = { message in receiveMIDI(message) }
                try midi.start()
                midiConnected = true
                midiStatus = "Listening for MIDI"
            } catch {
                midi.onMessage = nil
                midiStatus = error.localizedDescription
            }
        }
    }

    private func learn(_ target: MIDITarget) {
        learning = target
        midiStatus = "Move MIDI control"
    }

    private var midiSettings: some View {
        RigPanel {
            RigSectionTitle(title: "MIDI", detail: "\(bindings.count) mappings")
            Text(midiStatus)
                .font(.caption)
                .foregroundStyle(learning != nil ? RigColor.amber : RigColor.secondary)
            Picker("Program change channel", selection: $pcChannel) {
                Text("Omni").tag(-1)
                ForEach(0..<16, id: \.self) { i in Text("Channel \(i+1)").tag(i) }
            }.pickerStyle(.menu)
            HStack(spacing: 8) {
                Button(action: toggleMIDI) {
                    Text(midiConnected ? "Disconnect" : "Connect").frame(maxWidth: .infinity)
                }
                .buttonStyle(RigButtonStyle(selected: !midiConnected))
                Menu {
                    ForEach(0..<4, id: \.self) { i in
                        Button("Slot \(i+1) bypass") { learn(.slotBypass(i)) }
                        Button("Slot \(i+1) input gain") { learn(.slotInputGain(i)) }
                        Button("Slot \(i+1) output gain") { learn(.slotOutputGain(i)) }
                    }
                    ForEach(0..<8, id: \.self) { i in
                        Button("Scene \(i+1)") { learn(.scene(i)) }
                    }
                } label: {
                    Text("MIDI learn").frame(maxWidth: .infinity)
                }
                .buttonStyle(RigButtonStyle())
                .disabled(!midiConnected)
            }
            if learning != nil {
                Button("Cancel learn") { learning = nil; midiStatus = "Listening for MIDI" }
                    .buttonStyle(RigButtonStyle())
            }
            if !bindings.isEmpty {
                Button(role: .destructive) {
                    bindings = []
                    learning = nil
                    UserDefaults.standard.removeObject(forKey: "midi.bindings.v1")
                    midiStatus = midiConnected ? "Listening for MIDI" : "Disconnected"
                } label: {
                    Label("Clear mappings", systemImage: "trash")
                        .foregroundStyle(RigColor.danger)
                }
                .buttonStyle(RigButtonStyle())
            }
        }
        .font(.subheadline)
    }

    private var setupPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            meters
            audioSettings
            midiSettings
        }
    }

    private var navigation: some View {
        HStack(spacing: 4) {
            ForEach(Screen.allCases, id: \.self) { page in
                Button {
                    screen = page
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: page.icon)
                            .font(.system(size: 17, weight: .semibold))
                        Text(page.rawValue)
                            .font(.caption2.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(screen == page ? RigColor.accent : RigColor.secondary)
                    .background(screen == page ? RigColor.accent.opacity(0.09) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(screen == page ? .isSelected : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(maxWidth: 960)
    }

    var body: some View {
        VStack(spacing: 0) {
            transport
            if !host.message.isEmpty && host.message != "Stopped" && host.message != "USB audio active" {
                Text(host.message)
                    .font(.caption)
                    .foregroundStyle(RigColor.secondary)
                    .frame(maxWidth: 932, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                    .accessibilityLabel("Audio status: " + host.message)
            }
            Divider().overlay(RigColor.border)
            ScrollView {
                Group {
                    switch screen {
                    case .rig: rigPage
                    case .live: livePage
                    case .library: presetPage
                    case .setup: setupPage
                    }
                }
                .frame(maxWidth: 932)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .id(screen)
            }
            .scrollDismissesKeyboard(.interactively)
            Divider().overlay(RigColor.border)
            navigation
        }
        .background(
            ZStack {
                RigColor.background
                RadialGradient(
                    colors: [Color.white.opacity(0.06), Color.clear],
                    center: .top,
                    startRadius: 20,
                    endRadius: 420
                )
            }
            .ignoresSafeArea()
        )
        .foregroundStyle(RigColor.ink)
        .tint(RigColor.accent)
        .preferredColorScheme(.dark)
        .onAppear {
            refreshPresets()
            if let data = UserDefaults.standard.data(forKey: "midi.bindings.v1"),
               let saved = try? JSONDecoder().decode([MIDIBinding].self, from: data) { bindings = saved }
            if let arg = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--ui-tab=") }) {
                switch String(arg.dropFirst("--ui-tab=".count)) {
                case "rig": screen = .rig
                case "live": screen = .live
                case "library": screen = .library
                case "setup": screen = .setup
                case "editor": screen = .rig; editor = .model(0)
                default: break
                }
            }
        }
        .task {
            while !Task.isCancelled {
                await autoConnectUSB()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
        .task(id: host.running && scenePhase == .active) {
            // Stop UI-only metering in the background, not the RemoteIO engine.
            while host.running && scenePhase == .active && !Task.isCancelled {
                host.pollStats()
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
        }
        .onDisappear {
            midi.onMessage = nil
            midi.stop()
            midiConnected = false
            host.stop()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active, !host.busy {
                needsUSBProbe = true
                nextUSBProbe = .distantPast
                Task { await autoConnectUSB() }
            }
        }
        .onChange(of: host.routeRevision) { _, _ in
            if !host.busy {
                needsUSBProbe = true
                nextUSBProbe = .distantPast
                Task { await autoConnectUSB() }
            }
        }
        .onChange(of: autoStartUSB) { _, enabled in
            if enabled, !host.busy {
                needsUSBProbe = true
                nextUSBProbe = .distantPast
                Task { await autoConnectUSB() }
            }
        }
        .onChange(of: inputChannel) { _, _ in reconfigureHardware() }
        .onChange(of: bufferFrames) { _, _ in reconfigureHardware() }
        .onChange(of: gateMode) { _, _ in host.configureGate(mode: gateMode, threshold: gateThreshold) }
        .onChange(of: gateThreshold) { _, _ in host.configureGate(mode: gateMode, threshold: gateThreshold) }
        .onChange(of: settings) { _, new in host.configureScene(new) }
        .onChange(of: host.assetNames) { _, _ in dragToken = UUID() }
        .onChange(of: sceneIndex) { _, _ in dragToken = UUID() }
        .sheet(item: $editor) { target in editorSheet(target) }
    }
}


