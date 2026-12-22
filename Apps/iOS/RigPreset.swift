import Foundation

struct SlotSettings: Codable, Equatable {
    var asset: String?
    var enabled = true
    var inputDb: Float = 0
    var outputDb: Float = 0
}
struct RigScene: Codable, Equatable {
    var name: String
    var slots: [SlotSettings] = Array(repeating: SlotSettings(), count: 4)
    var gateMode = 2
    var gateThreshold: Float = -55
    var irAsset: String?
}
struct RigPreset: Codable, Identifiable {
    var id = UUID()
    var name: String
    var schemaVersion = 1
    var scenes = (1...8).map { RigScene(name: "Scene \($0)") }
    var selectedScene = 0

    func validate() throws {
        guard schemaVersion == 1, scenes.count == 8, scenes.indices.contains(selectedScene),
              scenes.allSatisfy({ scene in
                  scene.slots.count == 4 && (0...2).contains(scene.gateMode) &&
                  (-80...(-20)).contains(scene.gateThreshold) && scene.slots.allSatisfy {
                      (-24...12).contains($0.inputDb) && (-24...12).contains($0.outputDb) &&
                      Self.safeAsset($0.asset)
                  } && Self.safeAsset(scene.irAsset)
              }) else { throw PresetError.invalid }
    }
    private static func safeAsset(_ asset: String?) -> Bool {
        guard let asset else { return true }
        return !asset.isEmpty && asset != "." && asset != ".." && !asset.contains("/") && !asset.contains("\\")
    }
}
enum PresetError: Error { case invalid }

struct PresetStore {
    let directory: URL
    init() throws {
        directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Presets", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    func save(_ preset: RigPreset) throws {
        try preset.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(preset).write(to: directory.appendingPathComponent(preset.id.uuidString).appendingPathExtension("json"), options: .atomic)
    }
    func load(_ id: UUID) throws -> RigPreset {
        let data = try Data(contentsOf: directory.appendingPathComponent(id.uuidString).appendingPathExtension("json"))
        let preset = try JSONDecoder().decode(RigPreset.self, from: data)
        try preset.validate()
        guard preset.id == id else { throw PresetError.invalid }
        return preset
    }
    func listPresets() throws -> [RigPreset] {
        try list().compactMap { try? load($0) }.sorted {
            if $0.name == $1.name { return $0.id.uuidString < $1.id.uuidString }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    func list() throws -> [UUID] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .compactMap { UUID(uuidString: $0.deletingPathExtension().lastPathComponent) }
    }
}
