import SwiftUI
import UniformTypeIdentifiers

@main
struct NamIOSApp: App {
    var body: some Scene {
        WindowGroup { RigView() }
    }
}

struct RigView: View {
    @StateObject private var host = AudioHost()
    @State private var importing = false
    @State private var slot: Int?
    @State private var labels = Array(repeating: "Empty", count: 4)
    @State private var irLabel = "Off"
    @State private var settings = Array(repeating: SlotSettings(), count: 4)
    @State private var preset = RigPreset(name: "Default Rig")
    @State private var sceneIndex = 0
    @State private var presetStatus = ""
    @State private var savedIDs: [UUID] = []
    @State private var midi = MIDIHost()
    @State private var midiStatus = "Disconnected"
    @State private var bindings: [MIDIBinding] = []
    @State private var learning: MIDITarget?
    private func receiveMIDI(_ message: MIDIMessage) {
        switch message {
        case let .programChange(_, program):
            if (0..<8).contains(program) { selectScene(program) }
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
        guard !host.running else { return }
        host.swapSlots(a,b)
        labels.swapAt(a,b)
        settings.swapAt(a,b)
        for i in preset.scenes.indices { preset.scenes[i].slots.swapAt(a,b) }
    }
    private func selectScene(_ index: Int) {
        guard preset.scenes.indices.contains(index) else { return }
        guard index != sceneIndex else { return }
        for i in settings.indices { settings[i].asset = host.assetNames[i] }
        preset.scenes[sceneIndex].slots = settings
        preset.scenes[sceneIndex].irAsset = host.irAssetName
        preset.scenes[sceneIndex].gateMode = gateMode
        preset.scenes[sceneIndex].gateThreshold = gateThreshold
        let next = preset.scenes[index]
        if !host.running {
            do {
                try host.restoreAssets(next.slots.map(\.asset), irName: next.irAsset)
                labels = host.assetNames.map { $0 ?? "Empty" }
                irLabel = host.irAssetName ?? "Off"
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
            for i in settings.indices { settings[i].asset = host.assetNames[i] }
            preset.scenes[sceneIndex].slots = settings
            preset.scenes[sceneIndex].irAsset = host.irAssetName
            preset.scenes[sceneIndex].gateMode = gateMode
            preset.scenes[sceneIndex].gateThreshold = gateThreshold
            preset.selectedScene = sceneIndex
            let store = try PresetStore()
            try store.save(preset)
            savedIDs = try store.list()
            presetStatus = "Saved"
        } catch { presetStatus = error.localizedDescription }
    }
    private func loadPreset(_ id: UUID) {
        do {
            let next = try PresetStore().load(id)
            let scene = next.scenes[next.selectedScene]
            try host.restoreAssets(scene.slots.map(\.asset), irName: scene.irAsset)
            preset = next
            labels = host.assetNames.map { $0 ?? "Empty" }
            irLabel = host.irAssetName ?? "Off"
            sceneIndex = preset.selectedScene
            settings = preset.scenes[sceneIndex].slots
            gateMode = scene.gateMode; gateThreshold = scene.gateThreshold
            host.configureGate(mode: gateMode, threshold: gateThreshold)
            presetStatus = "Preset loaded"
        } catch { presetStatus = error.localizedDescription }
    }
    var body: some View {
        NavigationStack {
            List {
                Section("Audio") {
                    Button(host.running ? "Stop audio" : "Start USB audio") {
                        if host.running { host.stop() }
                        else { Task { await host.start() } }
                    }
                    Text(host.message).font(.caption)
                    if host.running {
                        Text("\(Int(host.sampleRate)) Hz · \(host.bufferDuration * 1000, specifier: "%.2f") ms buffer")
                    }
                }
                Section("MIDI") {
                    Text(midiStatus)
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
                    Button("Disconnect MIDI") {
                        midi.onMessage = nil
                        midi.stop()
                        learning = nil
                        midiStatus = "Disconnected"
                    }
                }
                Section("Scenes") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4)) {
                        ForEach(0..<8, id: \.self) { i in
                            Button(preset.scenes[i].name) { selectScene(i) }
                                .buttonStyle(.bordered)
                                .tint(sceneIndex == i ? .accentColor : .secondary)
                        }
                    }
                }
                Section("Control presets") {
                    TextField("Preset name", text: $preset.name)
                    Button("Save controls") { savePreset() }
                    ForEach(savedIDs, id: \.self) { id in
                        Button("Load " + id.uuidString.prefix(8)) { loadPreset(id) }.disabled(host.running)
                    }
                    Text(presetStatus).font(.caption)
                }
                Section("Noise gate") {
                    Picker("Mode", selection: $gateMode) {
                        Text("Soft").tag(0)
                        Text("Hard").tag(1)
                        Text("Bypass").tag(2)
                    }.pickerStyle(.segmented)
                    Slider(value: $gateThreshold, in: -80 ... -20, step: 1)
                    Text("Threshold: \(gateThreshold, specifier: "%.0f") dB")
                }.disabled(host.running)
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
                        }.disabled(host.running)
                        HStack {
                            Button("Move up") { if i > 0 { swapSlots(i,i-1) } }.disabled(host.running || i == 0)
                            Button("Move down") { if i < 3 { swapSlots(i,i+1) } }.disabled(host.running || i == 3)
                        }.buttonStyle(.borderless)
                        Toggle("Enabled", isOn: $settings[i].enabled)
                        HStack {
                            Text("Input")
                            Slider(value: $settings[i].inputDb, in: -24...12, step: 0.5)
                            Text("\(settings[i].inputDb, specifier: "%.1f") dB").monospacedDigit()
                        }
                        HStack {
                            Text("Output")
                            Slider(value: $settings[i].outputDb, in: -24...12, step: 0.5)
                            Text("\(settings[i].outputDb, specifier: "%.1f") dB").monospacedDigit()
                        }
                    }
                }
                Section("Cabinet IR") {
                    Button {
                        slot = nil; importing = true
                    } label: {
                        HStack { Text("Import WAV"); Spacer(); Text(irLabel) }
                    }.disabled(host.running)
                }
            }
            .navigationTitle("NAM iOS")
            .onAppear {
                savedIDs = (try? PresetStore().list()) ?? []
                if let data = UserDefaults.standard.data(forKey: "midi.bindings.v1"), let saved = try? JSONDecoder().decode([MIDIBinding].self, from: data) { bindings = saved }
            }
            .onDisappear { midi.onMessage = nil; midi.stop(); host.stop() }
            .onChange(of: gateMode) { _, _ in host.configureGate(mode: gateMode, threshold: gateThreshold) }
            .onChange(of: gateThreshold) { _, _ in host.configureGate(mode: gateMode, threshold: gateThreshold) }
            .onChange(of: settings) { old, new in
                host.configureScene(new)
            }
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
