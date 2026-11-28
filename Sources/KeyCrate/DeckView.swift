import AppKit
import SwiftUI

/// Root of the deck panel: the keyboard, plus a toast when there is something to say.
/// In silent mode: one slot, empty until you press the key you know.
struct PanelView: View {
    let deck: Deck
    let openSettings: () -> Void

    var body: some View {
        if deck.showsShelf {
            DeckView(layout: shelf, actions: deck.actions, unit: deck.unit * 1.5, system: deck.system,
                     extensions: deck.extensions, live: deck.live, solo: true)
        } else {
            keyboard
        }
    }

    /// The pressed key fitted to the one slot, or an empty slot.
    private var shelf: Layout {
        var key = deck.pressed.flatMap { code in deck.layout.keys.first { $0.code == code } } ?? Key()
        key.width = nil
        key.gap = nil
        return Layout(name: "", rows: [[key]])
    }

    private var keyboard: some View {
        DeckView(layout: deck.layout, actions: deck.actions, unit: deck.unit, hideUnassigned: deck.hideUnassigned,
                 system: deck.system, extensions: deck.extensions, live: deck.live)
            .overlay(alignment: .topTrailing) {
                Button(action: openSettings) {
                    Image(systemName: "gearshape.fill").font(.system(size: deck.unit * 0.2))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .padding(deck.unit * 0.1)
                .help("Settings (⌘,)")
            }
            .overlay(alignment: .bottom) {
                if let message = deck.message {
                    Text(message)
                        .font(.callout)
                        .lineLimit(2)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.thickMaterial, in: Capsule())
                        .padding(8)
                }
            }
    }
}

/// A keyboard on screen. The deck panel shows it; Settings passes `onTap` to pick keys.
struct DeckView: View {
    let layout: Layout
    let actions: [Int: KeyAction]
    let unit: CGFloat
    var hideUnassigned = false
    var system = SystemState()
    var extensions: [String: Extension] = [:]
    var live: [String: Live] = [:]
    var solo = false               // one key on its own (silent mode's shelf)
    var selected: Int? = nil
    var onTap: ((Key) -> Void)? = nil

    private var gap: CGFloat { unit / 9 }

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: gap) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                        slot(key).padding(.leading, CGFloat(key.gap ?? 0) * (unit + gap))
                    }
                }
            }
        }
        .padding(unit * 0.3)
        .background {
            // Without the panel, only the assigned keys remain: the deck takes the shape of what you use.
            if !hideUnassigned {
                RoundedRectangle(cornerRadius: unit / 3, style: .continuous).fill(.regularMaterial)
            }
        }
    }

    @ViewBuilder private func slot(_ key: Key) -> some View {
        let width = CGFloat(key.width ?? 1) * (unit + gap) - gap
        if let stack = key.stack {
            let spacing = gap / 2
            VStack(spacing: spacing) {
                ForEach(Array(stack.enumerated()), id: \.offset) { _, key in
                    cap(key, width: width, height: (unit - spacing * CGFloat(stack.count - 1)) / CGFloat(stack.count))
                }
            }
        } else {
            cap(key, width: width, height: unit)
        }
    }

    @ViewBuilder private func cap(_ key: Key, width: CGFloat, height: CGFloat) -> some View {
        let action = key.code.flatMap { actions[$0] }
        if hideUnassigned, action == nil {
            Color.clear.frame(width: width, height: height)
        } else {
            KeyCap(key: key, action: action, width: width, height: height, unit: unit, gap: gap,
                   floating: hideUnassigned, system: system,
                   extensionAction: action?.extensionRef.flatMap { extensions[$0.id]?.action($0.action) },
                   live: key.label.flatMap { live[$0.lowercased()] },
                   selected: selected != nil && key.code == selected, solo: solo)
                .onTapGesture { onTap?(key) }
        }
    }
}

struct KeyCap: View {
    let key: Key
    let action: KeyAction?
    let width: CGFloat
    let height: CGFloat
    let unit: CGFloat
    let gap: CGFloat
    let floating: Bool
    let system: SystemState
    let extensionAction: Extension.Action?
    let live: Live?
    let selected: Bool
    var solo = false               // a volume key on its own holds the whole slider

    private var radius: CGFloat { unit * 0.13 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: unit * 0.15, style: .continuous)
        ZStack(alignment: .topLeading) {
            if action == nil {
                shape.fill(.primary.opacity(0.05))
            } else {
                shape.fill(Color(nsColor: .controlBackgroundColor)) // assigned keys read as lit caps
            }
            if let action, action.action == .volumeUp || action.action == .volumeDown {
                slider(upper: action.action == .volumeUp)
            }
            if let level = live?.level { // an extension's meter, e.g. CPU load
                Rectangle()
                    .fill(Color.accentColor.opacity(0.28))
                    .frame(height: height * min(1, max(0, level)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            if let label = key.label {
                Text(label)
                    .font(.system(size: unit * 0.19, weight: .medium))
                    .foregroundStyle(action == nil ? .tertiary : .secondary)
                    .padding(.horizontal, unit * 0.11)
                    .padding(.vertical, unit * 0.07)
            }
            if let action {
                content(action).frame(maxWidth: .infinity, maxHeight: .infinity).padding(.top, unit * 0.15)
            }
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .overlay { if selected { shape.stroke(Color.accentColor, lineWidth: 2) } }
        .shadow(color: .black.opacity(action == nil ? 0 : floating ? 0.35 : 0.18), radius: floating ? 4 : 1, y: 1)
    }

    /// The volume-down key is the bottom half of one slider, volume-up the top half,
    /// as if the two keys were stacked. Returns the level's height above this key's bottom edge;
    /// at 50% the bubble sits on the seam, half on each key. A key on its own (`solo`) is a plain meter.
    static func sliderLevel(_ volume: Float, upper: Bool, solo: Bool = false, height: CGFloat, gap: CGFloat, radius: CGFloat) -> CGFloat {
        if solo { return CGFloat(volume) * height }
        let level = radius + CGFloat(volume) * (2 * height + gap - 2 * radius)
        return upper ? level - height - gap : level
    }

    private func slider(upper: Bool) -> some View {
        let level = Self.sliderLevel(system.volume, upper: upper, solo: solo, height: height, gap: gap, radius: radius)
        let tint = system.muted ? Color.secondary : Color.accentColor
        return ZStack {
            Rectangle()
                .fill(tint.opacity(0.28))
                .frame(height: min(height, max(0, level)))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            if !solo { // on a key of its own, the bubble would sit on the icon
                Circle()
                    .fill(tint)
                    .frame(width: 2 * radius, height: 2 * radius)
                    .position(x: width / 2, y: height - level)
            }
        }
    }

    private func content(_ action: KeyAction) -> some View {
        VStack(spacing: unit * 0.05) {
            icon(action)
            if let title = action.action == .ext ? live?.title ?? action.title ?? extensionAction?.name : action.title ?? defaultTitle(action) {
                Text(title).font(.system(size: unit * 0.17)).lineLimit(1).padding(.horizontal, 3)
            }
        }
    }

    @ViewBuilder private func icon(_ action: KeyAction) -> some View {
        let size = unit * 0.44
        if action.action == .open, let target = action.target, let url = Actions.url(for: target), url.isFileURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: symbol(action)).font(.system(size: unit * 0.3, weight: .medium)).frame(height: size)
        }
    }

    private func symbol(_ action: KeyAction) -> String {
        switch action.action {
        case .open: "link"
        case .volumeUp: "speaker.wave.3.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .mute: system.muted ? "speaker.slash.fill" : "speaker.fill"
        case .input: "globe"
        case .shell: "terminal"
        case .ext: live?.symbol ?? extensionAction?.symbol ?? "puzzlepiece.extension"
        }
    }

    private func defaultTitle(_ action: KeyAction) -> String? {
        switch action.action {
        case .open: action.target.flatMap { Actions.url(for: $0) }.map { $0.isFileURL ? $0.deletingPathExtension().lastPathComponent : ($0.host() ?? $0.absoluteString) }
        case .volumeUp, .volumeDown: action.action == .volumeUp || solo ? "\(Int((system.volume * 100).rounded()))%" : nil
        case .mute: system.muted ? "Muted" : nil
        case .input: system.inputName
        case .shell, .ext: nil
        }
    }
}
