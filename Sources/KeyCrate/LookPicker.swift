import SwiftUI

/// One small deck per look, to pick from. A deck's own page offers General's look first (`nil`).
struct LookPicker: View {
    @Binding var look: Look?
    let appearance: Appearance
    var general: Look? // set on a deck's page
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                if let general { card(nil, shows: general, title: "Like General") }
                ForEach(Look.allCases, id: \.self) { card($0, shows: $0, title: $0.title) }
            }
            if solid {
                Text("macOS draws Glass solid while Reduce transparency is on, in System Settings → Accessibility → Display.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func card(_ value: Look?, shows: Look, title: String) -> some View {
        let picked = look == value
        let frame = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { look = value } label: {
            VStack(spacing: 6) {
                LookSample(look: shows, appearance: appearance)
                    .clipShape(frame)
                    .overlay(frame.strokeBorder(picked ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: picked ? 3 : 1))
                Text(title).fontWeight(picked ? .semibold : .regular)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

/// 9 × 4 keys in one look, over a colorful ground, so glass has something to show through.
private struct LookSample: View {
    let look: Look
    let appearance: Appearance

    // A deck of 9 key columns is this many key sizes wide, and 4 rows this high (DeckMetrics' gaps, pads and margins).
    private static let width = 11.33
    private static let height = 5.77
    private static let layout = Layout.grid(name: "", columns: 9, rows: 4)
    private static let actions: [Int: KeyAction] = {
        var config = Config()
        config.keys = ["w": KeyAction(action: .volumeUp), "s": KeyAction(action: .volumeDown), "e": KeyAction(action: .mute),
                       "r": KeyAction(action: .shell, title: "Display off"), "f": KeyAction(action: .text, target: "🎉"),
                       "a": KeyAction(action: .input), "t": KeyAction(action: .open, target: "/System/Library/CoreServices/Finder.app"),
                       "d": KeyAction(action: .open, target: "/System/Applications/Calendar.app"), "g": KeyAction(action: .open, target: "/Applications/Safari.app")]
        return config.actions(in: layout)
    }()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Ground()
                DeckView(layout: Self.layout, actions: Self.actions, unit: geo.size.width / Self.width, look: look, appearance: appearance,
                         system: SystemState(volume: 0.6))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .aspectRatio(Self.width / Self.height, contentMode: .fit)
        .allowsHitTesting(false) // a click picks the look
    }
}

/// Something like a wallpaper.
private struct Ground: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)),
                         with: .linearGradient(Gradient(colors: [Color(red: 1, green: 0.67, blue: 0.3), Color(red: 0.93, green: 0.35, blue: 0.5),
                                                                 Color(red: 0.45, green: 0.35, blue: 0.95), Color(red: 0.15, green: 0.7, blue: 0.85)]),
                                               startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
            for (x, y, r, color) in [(0.08, 0.2, 0.18, Color.yellow), (0.3, 0.85, 0.22, .green), (0.55, 0.1, 0.12, .white),
                                     (0.7, 0.8, 0.2, .pink), (0.92, 0.25, 0.24, .indigo)] {
                let d = r * size.height * 2
                context.fill(Path(ellipseIn: CGRect(x: x * size.width - d / 2, y: y * size.height - d / 2, width: d, height: d)),
                             with: .color(color.opacity(0.75)))
            }
        }
    }
}
