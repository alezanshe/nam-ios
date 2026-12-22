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
    private func selectScene(_ index: Int) {
        guard preset.scenes.indices.contains(index) else { return }
        preset.scenes[sceneIndex].slots = settings
        sceneIndex = index
        preset.selectedScene = index
        settings = preset.scenes[index].slots
    }
    private func savePreset() {
        do {
            preset.scenes[sceneIndex].slots = settings
            preset.selectedScene = sceneIndex
            let store = try PresetStore()
            try store.save(preset)
            savedIDs = try store.list()
            presetStatus = "Saved"
        } catch { presetStatus = error.localizedDescription }
    }
    private func loadPreset(_ id: UUID) {
        do {
            preset = try PresetStore().load(id)
            sceneIndex = preset.selectedScene
            settings = preset.scenes[sceneIndex].slots
            presetStatus = "Control preset loaded"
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
                        Button("Load " + id.uuidString.prefix(8)) { loadPreset(id) }
                    }
                    Text(presetStatus).font(.caption)
                }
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
            .onAppear { savedIDs = (try? PresetStore().list()) ?? [] }
            .onChange(of: settings) { old, new in
                for i in new.indices where old[i] != new[i] { host.configureSlot(i, settings: new[i]) }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                if case let .success(urls) = result, let url = urls.first {
                    host.importFile(url, slot: slot)
                    if host.message.hasPrefix("Imported ") {
                        if let slot { labels[slot] = url.lastPathComponent }
                        else { irLabel = url.lastPathComponent }
                    }
                }
            }
        }
    }
}
