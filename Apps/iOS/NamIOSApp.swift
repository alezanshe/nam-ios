import SwiftUI
import UniformTypeIdentifiers

@main
struct NamIOSApp: App {
    var body: some Scene {
        WindowGroup { RigView() }
    }
}


private struct GainDial: View {
    let name: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    @State private var dragStart: Float?
    private var fraction: Double { Double(min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound)))) }
    private func adjust(_ amount: Float) {
        value = min(range.upperBound, max(range.lowerBound, value + amount))
    }
    var body: some View {
        VStack(spacing: 5) {
            Text(name.uppercased()).font(.caption2.bold()).foregroundStyle(.secondary)
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.gray.opacity(0.35), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().fill(Color.gray.opacity(0.22)).padding(10)
                Capsule().fill(Color.primary).frame(width: 3, height: 13)
                    .offset(y: -19)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
            }
            .frame(width: 68, height: 68)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { gesture in
                    if dragStart == nil { dragStart = value }
                    let delta = Float(-gesture.translation.height + gesture.translation.width) / 140
                    let next = (dragStart ?? value) + delta * (range.upperBound - range.lowerBound)
                    value = min(range.upperBound, max(range.lowerBound, (next * 2).rounded() / 2))
                }
                .onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { value = min(range.upperBound, max(range.lowerBound, 0)) }
            Text("\(value, specifier: "%.1f") dB").font(.caption.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(Text("\(value, specifier: "%.1f") decibels"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(0.5)
            case .decrement: adjust(-0.5)
            @unknown default: break
            }
        }
    }
}

struct RigView: View {
    @StateObject private var host = AudioHost()
    @State private var importing = false
    private enum Screen: String, CaseIterable { case live = "Live", rig = "Rig", library = "Presets", setup = "Setup" }
    @State private var screen: Screen = .live
    @State private var stageMode = false
    @State private var draggedSlot: Int?
    @State private var presetQuery = ""
    @State private var assetQuery = ""
    @State private var libraryNames: [String] = []
    @State private var showingLibrary = false
    @State private var libraryError = ""
    @AppStorage("audio.inputChannel") private var inputChannel = 0
    @AppStorage("audio.bufferFrames") private var bufferFrames = 128
    @AppStorage("midi.pcChannel") private var pcChannel = -1
    @State private var slot: Int?
    @State private var labels = Array(repeating: "Empty", count: 4)
    @State private var irLabel = "Off"
    @State private var settings = Array(repeating: SlotSettings(), count: 4)
    @State private var preset = RigPreset(name: "Default Rig")
    @State private var sceneIndex = 0
    @State private var presetStatus = ""
    @State private var savedPresets: [RigPreset] = []
    @State private var midi = MIDIHost()
    @State private var midiStatus = "Disconnected"
    @State private var bindings: [MIDIBinding] = []
    @State private var learning: MIDITarget?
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
    private func swapSlots(_ a: Int, _ b: Int) {
        guard !host.busy else { return }
        host.swapSlots(a,b)
        labels.swapAt(a,b)
        settings.swapAt(a,b)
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
        if !host.running {
            do {
                try host.restoreAssets(next.slots.map(\.asset), irName: next.irAsset)
                labels = host.assetNames.map { AudioHost.displayName($0) ?? "Empty" }
                irLabel = AudioHost.displayName(host.irAssetName) ?? "Off"
                gateMode = next.gateMode; gateThreshold = next.gateThreshold
                host.configureGate(mode: gateMode, threshold: gateThreshold)
            } catch { presetStatus = error.localizedDescription; return }
        } else if next.slots.map(\.asset) != host.assetNames || next.irAsset != host.irAssetName || next.gateMode != gateMode || next.gateThreshold != gateThreshold {
            presetStatus = "Stop audio to change scene topology or gate"
            return
        }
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
    private func loadPreset(_ id: UUID) {
        do {
            let next = try PresetStore().load(id)
            let scene = next.scenes[next.selectedScene]
            try host.restoreAssets(scene.slots.map(\.asset), irName: scene.irAsset)
            preset = next
            labels = host.assetNames.map { AudioHost.displayName($0) ?? "Empty" }
            irLabel = AudioHost.displayName(host.irAssetName) ?? "Off"
            sceneIndex = preset.selectedScene
            settings = preset.scenes[sceneIndex].slots
            gateMode = scene.gateMode; gateThreshold = scene.gateThreshold
            host.configureGate(mode: gateMode, threshold: gateThreshold)
            presetStatus = "Preset loaded"
        } catch { presetStatus = error.localizedDescription }
    }
    private func meter(_ name: String, peak: Float) -> some View {
        let db = 20 * log10(max(peak, 0.00001))
        return HStack {
            Text(name).frame(width: 50, alignment: .leading)
            ProgressView(value: Double(min(1, max(0, (db + 60) / 60))))
                .tint(db > -1 ? .red : .green)
            Text("\(max(-60, db), specifier: "%.1f") dB").font(.caption.monospacedDigit())
        }
    }

    private var audioSection: some View {
        Section("Audio") {
            Button(host.busy ? "Stop audio" : "Start USB audio") {
                if host.busy { host.stop() }
                else { Task { await host.start(inputChannel: inputChannel, bufferFrames: bufferFrames) } }
            }
            Text(host.message).font(.caption)
            Picker("USB input", selection: $inputChannel) {
                ForEach(0..<2, id: \.self) { i in Text("Input \(i+1)").tag(i) }
            }.disabled(host.busy)
            Picker("Requested buffer", selection: $bufferFrames) {
                ForEach([32,64,128,256,512], id: \.self) { n in Text("\(n) frames").tag(n) }
            }.disabled(host.busy)
            Toggle("Mute output", isOn: Binding(get: { host.muted }, set: { host.setOutput(db: host.outputDb, muted: $0) }))
            HStack {
                Text("Master")
                Slider(value: Binding(get: { host.outputDb }, set: { host.setOutput(db: $0, muted: host.muted) }), in: -60...0, step: 1)
                Text("\(host.outputDb, specifier: "%.0f") dB").monospacedDigit()
            }
            if host.running {
                Text(host.routeName)
                Text("\(Int(host.sampleRate)) Hz · \(host.bufferDuration * 1000, specifier: "%.2f") ms I/O buffer")
                if host.rateConversionLatencyMs > 0 {
                    Text("Rate conversion: +\(host.rateConversionLatencyMs, specifier: "%.2f") ms estimated DSP delay")
                        .font(.caption)
                }
                Text("\(host.stats.input_channels) in / \(host.stats.output_channels) out · \(host.stats.frames) callback frames")
                    .font(.caption)
                meter("In", peak: host.stats.input_peak)
                meter("Out", peak: host.stats.output_peak)
                Text("Callback load: \(host.stats.load_percent, specifier: "%.0f")%")
                Text("Deadline misses: \(host.stats.deadline_misses) / \(host.stats.callbacks) · Errors: \(host.stats.render_errors)")
                    .font(.caption)
                Text("Full-scale samples before master: \(host.stats.clipped_samples)").font(.caption)
                if host.stats.last_error != 0 { Text("Last OSStatus: \(host.stats.last_error)").foregroundStyle(.red) }
            }
        }
    }

    private var midiSection: some View {
        Section("MIDI") {
            Text(midiStatus)
            Picker("Program change channel", selection: $pcChannel) {
                Text("Omni").tag(-1)
                ForEach(0..<16, id: \.self) { n in Text("Channel \(n+1)").tag(n) }
            }
            Button("Connect MIDI") {
                do {
                    midi.onMessage = { message in receiveMIDI(message) }
                    try midi.start()
                    midiStatus = "Listening for MIDI"
                } catch { midiStatus = error.localizedDescription }
            }
            Menu("MIDI Learn") {
                ForEach(0..<4, id: \.self) { i in
                    Button("Slot \(i+1) bypass") { learning = .slotBypass(i); midiStatus = "Move MIDI control" }
                    Button("Slot \(i+1) input gain") { learning = .slotInputGain(i); midiStatus = "Move MIDI control" }
                    Button("Slot \(i+1) output gain") { learning = .slotOutputGain(i); midiStatus = "Move MIDI control" }
                }
                ForEach(0..<8, id: \.self) { i in
                    Button("Scene \(i+1)") { learning = .scene(i); midiStatus = "Move MIDI control" }
                }
            }
            if learning != nil { Button("Cancel learn") { learning = nil; midiStatus = "Listening for MIDI" } }
            Button("Clear MIDI mappings", role: .destructive) {
                bindings = []; learning = nil
                UserDefaults.standard.removeObject(forKey: "midi.bindings.v1")
            }
            Button("Disconnect MIDI") {
                midi.onMessage = nil
                midi.stop()
                learning = nil
                midiStatus = "Disconnected"
            }
        }
    }

    private var scenesSection: some View {
        Section("Scenes") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                ForEach(0..<8, id: \.self) { i in
                    Button { selectScene(i) } label: {
                        Text(preset.scenes[i].name).font(.caption.bold()).lineLimit(2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                        .buttonStyle(.bordered)
                        .tint(sceneIndex == i ? Color.accentColor : Color.gray)
                        .accessibilityAddTraits(sceneIndex == i ? .isSelected : [])
                }
            }
        }
    }

    private var sceneEditingSection: some View {
        Section("Scene editing") {
            TextField("Scene name", text: $preset.scenes[sceneIndex].name)
            Menu("Copy current rig to…") {
                ForEach(0..<8, id: \.self) { i in
                    if i != sceneIndex { Button(preset.scenes[i].name) { copyScene(to: i) } }
                }
            }
        }
    }

    private var presetsSection: some View {
        Section("Control presets") {
            TextField("Preset name", text: $preset.name)
            Button("Save controls") { savePreset() }
            Button("Save as new preset") { preset.id = UUID(); savePreset() }
            TextField("Search presets", text: $presetQuery)
                .autocorrectionDisabled()
            ForEach(savedPresets.filter { presetQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(presetQuery) }) { saved in
                Button(saved.name) { loadPreset(saved.id) }.disabled(host.busy)
            }
            Text(presetStatus).font(.caption)
        }
    }

    private var gateSection: some View {
        Section("Noise gate") {
            Picker("Mode", selection: $gateMode) {
                Text("Soft").tag(0)
                Text("Hard").tag(1)
                Text("Bypass").tag(2)
            }.pickerStyle(.segmented)
            Slider(value: $gateThreshold, in: -80 ... -20, step: 1)
            Text("Threshold: \(gateThreshold, specifier: "%.0f") dB")
        }.disabled(host.busy)
    }


    private func openLibrary(slot index: Int?) {
        guard !host.busy else { return }
        slot = index
        assetQuery = ""
        libraryError = ""
        do { libraryNames = try host.libraryAssets(ext: index == nil ? "wav" : "nam") }
        catch { libraryNames = []; libraryError = error.localizedDescription }
        showingLibrary = true
    }

    private var assetLibrary: some View {
        NavigationStack {
            List {
                if !libraryError.isEmpty { Text(libraryError).foregroundStyle(.red) }
                if libraryNames.isEmpty { Text("No imported assets yet").foregroundStyle(.secondary) }
                ForEach(libraryNames.filter { assetQuery.isEmpty || (AudioHost.displayName($0) ?? $0).localizedCaseInsensitiveContains(assetQuery) }, id: \.self) { name in
                    Button {
                        do {
                            try host.selectLibraryAsset(name, slot: slot)
                            if let slot {
                                labels[slot] = AudioHost.displayName(name) ?? name
                                settings[slot].asset = name
                            } else { irLabel = AudioHost.displayName(name) ?? name }
                            showingLibrary = false
                        } catch { libraryError = error.localizedDescription }
                    } label: {
                        Label(AudioHost.displayName(name) ?? name, systemImage: slot == nil ? "speaker.wave.2" : "waveform")
                    }.disabled(host.busy)
                }
            }
            .searchable(text: $assetQuery, prompt: "Search local assets")
            .navigationTitle(slot == nil ? "IR library" : "NAM library")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showingLibrary = false } } }
        }
    }

    private var chainSection: some View {
        Section("NAM chain") {
            ForEach(0..<4, id: \.self) { i in
                Button {
                    slot = i; importing = true
                } label: {
                    HStack {
                        Text("NAM \(i+1)")
                        Spacer()
                        Text(labels[i]).foregroundStyle(.secondary)
                    }
                }.disabled(host.busy)
                Button("Choose from NAM library") { openLibrary(slot: i) }.disabled(host.busy)
                HStack {
                    Button("Move up") { if i > 0 { swapSlots(i,i-1) } }.disabled(host.busy || i == 0)
                    Button("Move down") { if i < 3 { swapSlots(i,i+1) } }.disabled(host.busy || i == 3)
                }.buttonStyle(.borderless)
                if host.assetNames[i] != nil {
                    Button("Remove model", role: .destructive) {
                        host.removeAsset(slot: i)
                        labels[i] = "Empty"
                        settings[i] = SlotSettings()
                    }.disabled(host.busy)
                }
                Toggle("Enabled", isOn: $settings[i].enabled)
                HStack(spacing: 32) {
                    GainDial(name: "Input", value: $settings[i].inputDb, range: -24...12)
                    GainDial(name: "Output", value: $settings[i].outputDb, range: -24...12)
                    Spacer(minLength: 0)
                    Button("Reset") {
                        settings[i].inputDb = 0
                        settings[i].outputDb = 0
                    }.buttonStyle(.borderless)
                }
                .disabled(host.starting)
            }
        }
    }

    private var irSection: some View {
        Section("Cabinet IR") {
            Button {
                slot = nil; importing = true
            } label: {
                HStack { Text("Import WAV"); Spacer(); Text(irLabel) }
            }.disabled(host.busy)
            Button("Choose from IR library") { openLibrary(slot: nil) }.disabled(host.busy)
            if host.irAssetName != nil {
                Button("Remove IR", role: .destructive) {
                    host.removeAsset(slot: nil); irLabel = "Off"
                }.disabled(host.busy)
            }
        }
    }



    private var routingSection: some View {
        Section("Signal flow") {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.right.circle").accessibilityLabel("USB input")
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text("GATE").font(.caption2.bold())
                    ForEach(0..<4, id: \.self) { i in
                        Image(systemName: "arrow.right").foregroundStyle(.secondary)
                        routingTile(i)
                    }
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Text("IR").font(.caption2.bold())
                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                    Image(systemName: "speaker.wave.2").accessibilityLabel("USB output")
                }.padding(.vertical, 8)
            }
            Text(host.busy ? "Stop audio to reorder models." : "Drag a NAM block onto another to swap positions.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func routingTile(_ i: Int) -> some View {
        let tile = VStack(spacing: 5) {
            Text("NAM \(i + 1)").font(.caption.bold())
            Text(labels[i]).font(.caption2).lineLimit(2)
            Image(systemName: host.assetNames[i] == nil ? "minus.circle" : (settings[i].enabled ? "power.circle.fill" : "power.circle"))
                .foregroundStyle(host.assetNames[i] != nil && settings[i].enabled ? Color.green : Color.secondary)
        }
        .frame(width: 82, height: 72)
        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityLabel("NAM \(i + 1), \(labels[i])")
        return Group {
            if host.busy {
                tile
            } else {
                tile
                    .onDrag {
                        draggedSlot = i
                        return NSItemProvider(object: "nam-slot-\(i)" as NSString)
                    }
                    .onDrop(of: [.plainText], isTargeted: nil) { providers in
                        guard !host.busy, let source = draggedSlot, source != i,
                              (0..<4).contains(source), !providers.isEmpty else { return false }
                        draggedSlot = nil
                        swapSlots(source, i)
                        return true
                    }
            }
        }
    }

    private var stageSection: some View {
        Section {
            Text(preset.name).font(.title.bold())
            Text(preset.scenes[sceneIndex].name).font(.largeTitle.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 12) {
                ForEach(0..<8, id: \.self) { i in
                    Button { selectScene(i) } label: {
                        VStack(spacing: 8) {
                            Text("\(i + 1)").font(.title.bold().monospacedDigit())
                            Text(preset.scenes[i].name).font(.headline).lineLimit(2)
                        }.frame(maxWidth: .infinity, minHeight: 100)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(sceneIndex == i ? Color.accentColor : Color.gray)
                    .accessibilityAddTraits(sceneIndex == i ? .isSelected : [])
                    .disabled(host.starting)
                }
            }
            Button {
                host.setOutput(db: host.outputDb, muted: !host.muted)
            } label: {
                Label(host.muted ? "UNMUTE" : "MUTE", systemImage: host.muted ? "speaker.slash.fill" : "speaker.wave.2")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 56)
            }.buttonStyle(.borderedProminent).tint(host.muted ? Color.orange : Color.gray)
            Text(host.message).font(.caption)
            if !presetStatus.isEmpty { Text(presetStatus).foregroundStyle(.orange) }
        }
    }

    private var liveSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(host.running ? "USB ACTIVE" : (host.starting ? "STARTING" : "STOPPED"),
                          systemImage: host.running ? "waveform" : "power")
                        .font(.caption.bold())
                        .foregroundStyle(host.running ? Color.green : Color.secondary)
                    Spacer()
                    Button(host.busy ? "Stop" : "Start") {
                        if host.busy { host.stop() }
                        else { Task { await host.start(inputChannel: inputChannel, bufferFrames: bufferFrames) } }
                    }.buttonStyle(.borderedProminent)
                }
                Text(preset.name).font(.largeTitle.bold()).lineLimit(2)
                Text(preset.scenes[sceneIndex].name).font(.title3).foregroundStyle(.secondary)
                Text(host.message).font(.caption)
                if host.running {
                    meter("In", peak: host.stats.input_peak)
                    meter("Out", peak: host.stats.output_peak)
                    Text("\(Int(host.sampleRate)) Hz · \(host.stats.frames) frames · DSP \(host.stats.load_percent, specifier: "%.0f")%")
                        .font(.caption.monospacedDigit())
                    if host.stats.deadline_misses > 0 || host.stats.render_errors > 0 {
                        Label("Audio timing or render errors — see Setup", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Button {
                    host.setOutput(db: host.outputDb, muted: !host.muted)
                } label: {
                    Label(host.muted ? "Unmute" : "Mute output", systemImage: host.muted ? "speaker.slash.fill" : "speaker.wave.2")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }.buttonStyle(.borderedProminent).tint(host.muted ? Color.orange : Color.gray)
            }
        }
        Section("Signal chain") {
            Label(["Soft gate", "Hard gate", "Gate bypass"][gateMode], systemImage: "waveform.path")
                .font(.caption)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135))], spacing: 10) {
                ForEach(0..<4, id: \.self) { i in
                    Button {
                        settings[i].enabled.toggle()
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("NAM \(i+1)").font(.caption.bold())
                                Spacer()
                                Image(systemName: "power.circle.fill")
                                    .foregroundStyle(settings[i].enabled && host.assetNames[i] != nil ? Color.green : Color.secondary)
                            }
                            Text(labels[i]).font(.subheadline.bold()).lineLimit(2)
                            Text(host.assetNames[i] == nil ? "EMPTY" : (settings[i].enabled ? "ACTIVE" : "BYPASSED"))
                                .font(.caption2.monospaced())
                        }
                        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
                        .padding(10)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                        .disabled(host.assetNames[i] == nil || host.starting)
                        .accessibilityLabel("NAM \(i+1), \(labels[i])")
                        .accessibilityValue(settings[i].enabled ? "Enabled" : "Bypassed")
                }
            }
            Label(irLabel, systemImage: "speaker.wave.2").font(.caption)
        }
        Section("Master") {
            Slider(value: Binding(get: { host.outputDb }, set: { host.setOutput(db: $0, muted: host.muted) }), in: -60...0, step: 1)
                .accessibilityLabel("Master output")
            Text("\(host.outputDb, specifier: "%.0f") dB").monospacedDigit()
            if !presetStatus.isEmpty { Text(presetStatus).font(.caption).foregroundStyle(.orange) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if stageMode {
                    stageSection
                } else {
                Picker("Screen", selection: $screen) {
                    ForEach(Screen.allCases, id: \.self) { page in Text(page.rawValue).tag(page) }
                }.pickerStyle(.segmented)
                switch screen {
                case .live:
                    liveSection
                    scenesSection
                case .rig:
                    routingSection
                    gateSection
                    chainSection
                    irSection
                    sceneEditingSection
                case .library:
                    presetsSection
                case .setup:
                    audioSection
                    midiSection
                }
                }
            }
            .navigationTitle("NAM iOS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(stageMode ? "Exit stage" : "Stage") { stageMode.toggle() }
                }
            }
            .preferredColorScheme(.dark)
            .onAppear {
                refreshPresets()
                if let data = UserDefaults.standard.data(forKey: "midi.bindings.v1"), let saved = try? JSONDecoder().decode([MIDIBinding].self, from: data) { bindings = saved }
            }
            .task(id: host.running) {
                while host.running && !Task.isCancelled {
                    host.pollStats()
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
            }
            .onDisappear { midi.onMessage = nil; midi.stop(); host.stop() }
            .onChange(of: gateMode) { _, _ in host.configureGate(mode: gateMode, threshold: gateThreshold) }
            .onChange(of: gateThreshold) { _, _ in host.configureGate(mode: gateMode, threshold: gateThreshold) }
            .onChange(of: settings) { _, new in
                host.configureScene(new)
            }
            .sheet(isPresented: $showingLibrary) { assetLibrary }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                if case let .success(urls) = result, let url = urls.first {
                    host.importFile(url, slot: slot)
                    if host.message.hasPrefix("Imported ") {
                        if let slot {
                            labels[slot] = url.lastPathComponent
                            settings[slot].asset = host.assetNames[slot]
                        } else { irLabel = url.lastPathComponent }
                    }
                }
            }
        }
    }
}
