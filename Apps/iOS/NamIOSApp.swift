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
