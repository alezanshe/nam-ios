import Foundation

@main
struct StateTests {
    static func main() throws {
        var preset = RigPreset(name: "Test")
        try preset.validate()
        preset.scenes[0].slots[2].asset = "test.nam"
        preset.scenes[0].slots[2].outputDb = -3
        preset.selectedScene = 7
        let restored = try JSONDecoder().decode(RigPreset.self, from: JSONEncoder().encode(preset))
        try restored.validate()
        precondition(restored.scenes == preset.scenes && restored.selectedScene == 7)
        var invalid = preset
        invalid.scenes[0].slots[0].asset = "../escape.nam"
        do { try invalid.validate(); fatalError("Traversal accepted") } catch PresetError.invalid {}
        invalid = preset
        invalid.scenes[0].slots[0].inputDb = 99
        do { try invalid.validate(); fatalError("Invalid gain accepted") } catch PresetError.invalid {}
        precondition(MIDIMessage(word: 0x20B3077F) == .controlChange(channel: 3, controller: 7, value: 127))
        precondition(MIDIMessage(word: 0x20C20700) == .programChange(channel: 2, program: 7))
        precondition(MIDIMessage(word: 0x40903C00) == nil)
        let binding = MIDIBinding(channel: 3, controller: 7, target: .slotOutputGain(2))
        precondition(binding.matches(.controlChange(channel: 3, controller: 7, value: 64)))
        precondition(!binding.matches(.controlChange(channel: 2, controller: 7, value: 64)))
        print("Swift state tests passed")
    }
}
