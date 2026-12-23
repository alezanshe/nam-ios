import SwiftUI
import Foundation

// A small, consistent instrument-panel palette. No reliance on OS list/tab styles.
enum RigColor {
    static let background = Color(red: 0.045, green: 0.052, blue: 0.064)
    static let panel = Color(red: 0.086, green: 0.098, blue: 0.115)
    static let control = Color(red: 0.125, green: 0.144, blue: 0.164)
    static let border = Color(red: 0.19, green: 0.214, blue: 0.238)
    static let ink = Color(red: 0.94, green: 0.95, blue: 0.96)
    static let secondary = Color(red: 0.64, green: 0.68, blue: 0.73)
    static let accent = Color(red: 0.33, green: 0.82, blue: 0.75)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.34)
    static let danger = Color(red: 1.0, green: 0.40, blue: 0.38)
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
            .background(RigColor.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(RigColor.border, lineWidth: 1)
            }
    }
}

struct RigSectionTitle: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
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
            .background(selected ? tint : RigColor.control, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(selected ? tint : RigColor.border, lineWidth: 1)
            }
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
        guard running, db >= threshold else { return RigColor.control }
        if index >= 19 { return RigColor.danger }
        if index >= 16 { return RigColor.amber }
        return RigColor.accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text(label).font(.caption2.weight(.semibold))
                Spacer(minLength: 0)
                Text(running ? String(format: "%.0f dB", db) : "— dB")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(db >= 0 ? RigColor.danger : RigColor.secondary)
            }
            HStack(spacing: 2) {
                ForEach(0..<20, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(segmentColor(i)).frame(height: 7)
                }
            }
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
            Text(name).font(.caption.weight(.medium)).foregroundStyle(RigColor.secondary)
            ZStack {
                Circle().trim(from: 0, to: 0.75)
                    .stroke(RigColor.border, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle().trim(from: 0, to: 0.75 * fraction)
                    .stroke(RigColor.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .fill(LinearGradient(colors: [RigColor.control, RigColor.background],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { Circle().strokeBorder(RigColor.border, lineWidth: 1) }
                    .padding(7)
                Capsule().fill(RigColor.ink).frame(width: 2, height: 10)
                    .offset(y: -15)
                    .rotationEffect(.degrees(-135 + 270 * fraction))
            }
            .frame(width: 58, height: 58)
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
