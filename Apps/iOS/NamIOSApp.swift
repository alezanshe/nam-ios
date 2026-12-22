import SwiftUI

@main
struct NamIOSApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(spacing: 16) {
                Text("NAM iOS").font(.largeTitle.bold())
                Text("Audio engine prototype")
                ForEach(1...4, id: \.self) { slot in
                    HStack {
                        Text("NAM \(slot)")
                        Spacer()
                        Text("Empty").foregroundStyle(.secondary)
                    }.padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                Text("Audio processing not yet connected")
                    .font(.caption)
            }.padding()
        }
    }
}
