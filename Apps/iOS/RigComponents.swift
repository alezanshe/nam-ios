import SwiftUI
import Foundation

// Machined black & brushed-gray hardware palette with crisp white LED illumination.
enum RigColor {
    static let background = Color(red: 0.035, green: 0.039, blue: 0.047)
    static let panel = Color(red: 0.075, green: 0.082, blue: 0.094)
    static let panelTop = Color(red: 0.105, green: 0.114, blue: 0.130)
    static let panelBottom = Color(red: 0.058, green: 0.064, blue: 0.075)
    static let control = Color(red: 0.115, green: 0.125, blue: 0.142)
    static let controlTop = Color(red: 0.155, green: 0.168, blue: 0.190)
    static let controlBottom = Color(red: 0.092, green: 0.100, blue: 0.115)
    static let border = Color(red: 0.21, green: 0.23, blue: 0.26)
    static let highlight = Color.white.opacity(0.11)
    static let ink = Color(red: 0.96, green: 0.97, blue: 0.98)
    static let secondary = Color(red: 0.58, green: 0.62, blue: 0.68)
    static let accent = Color(red: 0.95, green: 0.97, blue: 1.0)
    static let glow = Color.white.opacity(0.32)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.34)
    static let danger = Color(red: 1.0, green: 0.34, blue: 0.34)
}

struct RigPanel<Content: View>: View {
    let inset: CGFloat
    let content: Content

    init(inset: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [RigColor.panelTop, RigColor.panelBottom],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: 13)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .strokeBorder(
                        LinearGradient(colors: [RigColor.highlight, RigColor.border.opacity(0.55)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
            }
            .shadow(color: Color.black.opacity(0.45), radius: 10, x: 0, y: 4)
    }
}

struct RigSectionTitle: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .tracking(0.3)
            Spacer(minLength: 4)
            if let detail {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(RigColor.secondary)
            }
        }
        .accessibilityAddTraits(.isHeader)
    }
}

struct RigButtonStyle: ButtonStyle {
    var selected = false
    var tint = RigColor.accent
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(selected ? RigColor.background : RigColor.ink)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9).fill(tint)
                } else {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(LinearGradient(colors: [RigColor.controlTop, RigColor.controlBottom],
                                             startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(selected ? tint : RigColor.border.opacity(0.85), lineWidth: 1)
            }
            .shadow(color: selected ? tint.opacity(0.28) : Color.black.opacity(0.3),
                    radius: selected ? 8 : 3, x: 0, y: selected ? 0 : 2)
            .opacity(enabled ? (configuration.isPressed ? 0.74 : 1) : 0.43)
            .contentShape(Rectangle())
    }
}

struct RigMeter: View {
    let label: String
    let peak: Float
    let running: Bool

    private var db: Float {
        guard running, peak.isFinite, peak > 0 else { return -60 }
        return max(-60, 20 * log10(peak))
    }

    private func segmentColor(_ index: Int) -> Color {
        let threshold = -60 + Float(index + 1) * 3
        guard running, db >= threshold else { return RigColor.controlBottom }
        if index >= 19 { return RigColor.danger }
        if index >= 16 { return RigColor.amber }
        return RigColor.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(RigColor.secondary)
                Spacer(minLength: 0)
                Text(running ? String(format: "%.0f dB", db) : "— dB")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(db >= 0 ? RigColor.danger : RigColor.ink)
            }
            HStack(spacing: 2) {
                ForEach(0..<20, id: \.self) { i in
                    let lit = running && db >= (-60 + Float(i + 1) * 3)
                    let color = segmentColor(i)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(color)
                        .frame(height: 7)
                        .shadow(color: lit ? color.opacity(0.55) : .clear, radius: 3)
                }
            }
            .padding(3)
            .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 4))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label + " level")
        .accessibilityValue(running ? String(format: "%.0f decibels", db) : "Audio stopped")
    }
}

// Drag vertically or horizontally, double-tap to reset. Also works with VoiceOver.
struct GainDial: View {
    let name: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    @State private var dragStart: Float?

    private var fraction: Double {
        Double(min(1, max(0, (value - range.lowerBound) / (range.upperBound - range.lowerBound))))
    }
    private func adjust(_ amount: Float) {
        value = min(range.upperBound, max(range.lowerBound, value + amount))
    }
    var body: some View {
        VStack(spacing: 6) {
            Text(name)
                .font(.caption2.weight(.semibold))
                .tracking(0.5)
                .foregroundStyle(RigColor.secondary)
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(Color.black.opacity(0.65), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction)
                    .stroke(RigColor.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .shadow(color: RigColor.glow, radius: 4)
                Circle()
                    .fill(
                        AngularGradient(
                            colors: [
                                Color(red: 0.14, green: 0.15, blue: 0.17),
                                Color(red: 0.27, green: 0.29, blue: 0.33),
                                Color(red: 0.11, green: 0.12, blue: 0.14),
                                Color(red: 0.25, green: 0.27, blue: 0.31),
                                Color(red: 0.14, green: 0.15, blue: 0.17)
                            ],
                            center: .center
                        )
                    )
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.28), Color.black.opacity(0.65)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1
                        )
                    }
                    .shadow(color: Color.black.opacity(0.55), radius: 4, x: 0, y: 2)
                    .padding(7)
                Capsule()
                    .fill(RigColor.accent)
                    .frame(width: 2.5, height: 11)
                    .shadow(color: RigColor.glow, radius: 3)
                    .offset(y: -14)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
            }
            .frame(width: 60, height: 60)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2)
                .onChanged { gesture in
                    if dragStart == nil { dragStart = value }
                    let delta = Float(-gesture.translation.height + gesture.translation.width) / 140
                    let next = (dragStart ?? value) + delta * (range.upperBound - range.lowerBound)
                    value = min(range.upperBound, max(range.lowerBound, (next * 2).rounded() / 2))
                }
                .onEnded { _ in dragStart = nil })
            .onTapGesture(count: 2) { value = min(range.upperBound, max(range.lowerBound, 0)) }
            Text("\(value, specifier: "%+.1f") dB")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(RigColor.ink)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name + " gain")
        .accessibilityValue(Text("\(value, specifier: "%.1f") decibels"))
        .accessibilityHint("Swipe up or down to adjust")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: adjust(0.5)
            case .decrement: adjust(-0.5)
            @unknown default: break
            }
        }
    }
}
