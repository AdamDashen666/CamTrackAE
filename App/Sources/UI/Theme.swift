import SwiftUI
import UIKit

/// Design tokens of the capture UI ("dark cockpit": white when all is well, amber for limited tracking,
/// red only while recording, green only for feature points).
enum Theme {
    static let ink = Color(red: 0.961, green: 0.965, blue: 0.973)
    static let ink2 = Color(red: 0.961, green: 0.965, blue: 0.973).opacity(0.68)
    static let ink3 = Color(red: 0.961, green: 0.965, blue: 0.973).opacity(0.42)
    static let hair = Color.white.opacity(0.13)
    static let tally = Color(red: 1.0, green: 0.231, blue: 0.188)
    static let caution = Color(red: 1.0, green: 0.690, blue: 0.125)
    static let danger = Color(red: 1.0, green: 0.271, blue: 0.227)
    static let points = Color(red: 0.188, green: 0.820, blue: 0.345)
    static let raised = Color(red: 0.110, green: 0.110, blue: 0.118)
    static let raised2 = Color(red: 0.173, green: 0.173, blue: 0.180)
    static let labelBackground = Color(red: 0.063, green: 0.071, blue: 0.086).opacity(0.62)

    /// Condensed system font (SF Pro Condensed) for numbers and HUD text.
    static func hud(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight).width(.condensed).monospacedDigit()
    }
}

/// iOS 26 Liquid Glass behind a control; older systems get a dark blurred material with a hairline edge.
struct GlassBackground<S: InsettableShape>: ViewModifier {
    let shape: S
    var interactive = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? Glass.regular.tint(Color.black.opacity(0.22)).interactive()
                                            : Glass.regular.tint(Color.black.opacity(0.22)), in: shape)
        } else {
            content
                .background(shape.fill(Color(red: 0.086, green: 0.094, blue: 0.11).opacity(0.42)))
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                .environment(\.colorScheme, .dark)
        }
    }
}

extension View {
    func glass<S: InsettableShape>(_ shape: S, interactive: Bool = false) -> some View {
        modifier(GlassBackground(shape: shape, interactive: interactive))
    }

    /// A rounded-rectangle glass panel.
    func glass(cornerRadius: CGFloat, interactive: Bool = false) -> some View {
        modifier(GlassBackground(shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), interactive: interactive))
    }
}

/// Every frame's tracking quality as a thin bar: white where tracking was normal, amber where it was limited.
struct TrackRibbon: View {
    let runs: [TrackRun]
    /// Frames the full width stands for (the bar fills from the left until there are more frames than this).
    var capacity: Int = 0
    var height: CGFloat = 6

    var body: some View {
        Canvas { context, size in
            let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
            context.clip(to: shape)
            context.fill(shape, with: .color(Color.white.opacity(0.12)))
            let total = runs.reduce(0) { $0 + $1.count }
            guard total > 0 else { return }
            let per = size.width / CGFloat(max(total, capacity))
            var x: CGFloat = 0
            for run in runs {
                let w = max(CGFloat(run.count) * per, 1.5)
                context.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)),
                             with: .color(run.limited ? Theme.caution : Theme.ink.opacity(0.82)))
                x += CGFloat(run.count) * per
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct SegmentItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    /// Accessibility identifier (also used by the UI tests).
    let id: String
}

/// Segmented control in the capture style: the selected segment is white with black text.
struct GlassSegments<Value: Hashable>: View {
    let items: [SegmentItem<Value>]
    @Binding var selection: Value
    var font: Font = .system(size: 14, weight: .medium)
    var light = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let selected = item.value == selection
                Button {
                    selection = item.value
                } label: {
                    Text(item.title)
                        .font(font)
                        .foregroundColor(selected ? .black : Theme.ink2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(selected ? Color.white.opacity(0.92) : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.id)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
    }
}

/// Small segmented control used in lists (settings rows).
struct RowSegments<Value: Hashable>: View {
    let items: [SegmentItem<Value>]
    let selection: Value
    let onSelect: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let selected = item.value == selection
                Button {
                    onSelect(item.value)
                } label: {
                    Text(item.title)
                        .font(Theme.hud(14, .medium))
                        .foregroundColor(selected ? .black : Theme.ink2)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? Color.white.opacity(0.92) : Color.clear))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(item.id)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.08)))
    }
}
