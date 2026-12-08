import SwiftUI

enum DisplayStyle {
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua {
            return NSColor(srgbRed: 0.48, green: 0.80, blue: 0.78, alpha: 1)
        }
        return NSColor(srgbRed: 0.08, green: 0.40, blue: 0.40, alpha: 1)
    })
}

// The aspect ratio follows the selected display. The grayscale steps echo the comparison card.
struct MonitorGlyph: View {
    let portrait: Bool
    var body: some View {
        Canvas { context, size in
            let width = portrait ? size.width * 0.50 : size.width * 0.90
            let height = size.height * (portrait ? 0.78 : 0.60)
            let rect = CGRect(x: (size.width - width) / 2, y: (size.height - height - 4) / 2,
                              width: width, height: height)
            let outline = Path(roundedRect: rect, cornerRadius: 2)
            context.stroke(outline, with: .color(DisplayStyle.accent), lineWidth: 1.5)
            let inside = rect.insetBy(dx: 2, dy: 2)
            for i in 0..<3 {
                let strip = CGRect(x: inside.minX + inside.width * CGFloat(i) / 3, y: inside.minY,
                                   width: inside.width / 3, height: inside.height)
                context.fill(Path(strip), with: .color(.primary.opacity(0.06 + Double(i) * 0.10)))
            }
            var stand = Path()
            stand.move(to: CGPoint(x: rect.midX, y: rect.maxY))
            stand.addLine(to: CGPoint(x: rect.midX, y: rect.maxY + 3))
            stand.move(to: CGPoint(x: rect.midX - width * 0.20, y: rect.maxY + 3))
            stand.addLine(to: CGPoint(x: rect.midX + width * 0.20, y: rect.maxY + 3))
            context.stroke(stand, with: .color(DisplayStyle.accent), lineWidth: 1.5)
        }.accessibilityHidden(true)
    }
}

struct DisplayRole: View {
    let screen: ScreenInfo
    let role: String
    var body: some View {
        HStack(spacing: 8) {
            MonitorGlyph(portrait: screen.portrait).frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(role).font(.caption).foregroundStyle(.secondary)
                Text(screen.name).font(.callout.weight(.medium)).lineLimit(1)
            }
        }.help(screen.title).accessibilityElement(children: .combine)
    }
}

struct SwatchName: View {
    let name: String
    let color: Color
    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color)
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.primary.opacity(0.22)) }
                .frame(width: 12, height: 12).accessibilityHidden(true)
            Text(name)
        }
    }
}

/// Keep one-percent keyboard and VoiceOver steps without drawing a hundred tick marks.
struct FineSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let label: String

    var body: some View {
        Slider(value: Binding(get: { value }, set: store), in: range)
            .accessibilityLabel(label)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: store(value + 0.01)
                case .decrement: store(value - 0.01)
                @unknown default: break
                }
            }
            .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { key in
                store(value + (key.key == .rightArrow ? 0.01 : -0.01))
                return .handled
            }
    }

    private func store(_ proposed: Double) {
        let next = min(range.upperBound, max(range.lowerBound, (proposed * 100).rounded() / 100))
        if next != value { value = next }
    }
}
