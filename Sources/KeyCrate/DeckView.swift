import AppKit
import SwiftUI

/// Root of the deck panel: the deck, plus a toast when there is something to say.
/// In silent mode the panel only takes your key press; the shelf shows in a window of its own.
struct PanelView: View {
    let deck: Deck
    let openSettings: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if deck.showsShelf {
            ShelfView(deck: deck).opacity(0) // sizes the panel; the shelf window shows it
        } else {
            keyboard
        }
    }

    private var keyboard: some View {
        let m = DeckMetrics(unit: deck.unit)
        let dark = deck.appearance == .dark || (deck.appearance == .system && scheme == .dark)
        return DeckView(layout: deck.layout, actions: deck.actions, unit: deck.unit, look: deck.look, appearance: deck.appearance,
                        hideUnassigned: deck.hideUnassigned, hidden: deck.hidden, system: deck.system,
                        extensions: deck.extensions, live: deck.live, levels: deck.levels)
            .overlay(alignment: .top) {
                if let level = deck.level { // which level is open
                    Text([level.symbol, level.name].compactMap { $0 }.joined(separator: " "))
                        .font(.system(size: deck.unit * 0.18, weight: .semibold))
                        .padding(.horizontal, deck.unit * 0.2)
                        .padding(.vertical, deck.unit * 0.07)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.2)))
                        .padding(.top, m.margin - deck.unit * 0.2)
                }
            }
            .overlay(alignment: .topTrailing) {
                // A badge on the plate's top right corner, whatever the deck's shape. The opposite of the plate, with
                // an edge in the plate's tone, so it shows on the deck and on any desktop.
                Button(action: openSettings) {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: deck.unit * 0.27))
                        .foregroundStyle(dark ? Color.black : .white)
                        .frame(width: deck.unit * 0.5, height: deck.unit * 0.5)
                        .background(Circle().fill(dark ? Color.white : Color(hex: "#1D1D1F")!))
                        .overlay(Circle().strokeBorder(dark ? Color.black.opacity(0.85) : .white, lineWidth: 2))
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .focusable(false) // no focus ring: the deck's keys go to its actions
                .padding(.top, m.margin - deck.unit * 0.25)
                .padding(.trailing, m.margin - deck.unit * 0.25)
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
                        .padding(.bottom, m.margin)
                }
            }
    }
}

/// Silent mode: one key, empty until you press one you know. Its window never takes your typing, so after a press
/// the panel behind it can hand your typing back to your app while the key stays on screen.
struct ShelfView: View {
    let deck: Deck

    var body: some View {
        if deck.showsShelf {
            DeckView(layout: shelf, actions: deck.actions, unit: deck.unit * 1.5, look: deck.look, appearance: deck.appearance,
                     system: deck.system, extensions: deck.extensions, live: deck.live, solo: true, levels: deck.levels)
        }
    }

    /// The pressed key fitted to the one slot, or an empty slot.
    private var shelf: Layout {
        var key = deck.pressed.flatMap { code in deck.layout.keys.first { $0.code == code } } ?? Key()
        key.width = nil
        key.height = nil
        key.gap = nil
        key.w2 = nil
        return Layout(name: "", rows: [[key]])
    }
}

/// Sizes on screen, from the key size: gaps between keys, the plate around them, room for its shadow.
struct DeckMetrics {
    let unit: CGFloat
    let gap: CGFloat
    let pitch: CGFloat
    let pad: CGFloat
    let margin: CGFloat

    init(unit: CGFloat) {
        self.unit = unit
        gap = (unit / 9).rounded()
        pitch = unit + gap
        pad = (unit * 0.22).rounded()
        margin = (unit * 0.5).rounded()
    }

    func frame(_ key: PlacedKey) -> CGRect { frame(CGRect(x: key.x, y: key.y, width: key.w, height: key.h)) }

    /// A deck's size around these keys, with its plate and the room for its shadow.
    func size(of keys: [PlacedKey]) -> CGSize {
        let box = (keys.map { frame($0) } + keys.compactMap { $0.extra.map { frame($0) } }).reduce(CGRect.null) { $0.union($1) }
        return box.isNull ? .zero : CGSize(width: box.width + 2 * (pad + margin), height: box.height + 2 * (pad + margin))
    }

    /// The key size a deck gets on a screen: yours, or less when the deck would be bigger than the screen.
    static func unit(_ size: CGFloat, for keys: [PlacedKey], on screen: CGSize) -> CGFloat {
        let deck = DeckMetrics(unit: size).size(of: keys)
        return size * min(1, screen.width * 0.95 / deck.width, screen.height * 0.9 / deck.height)
    }

    /// Key units to points.
    func frame(_ r: CGRect) -> CGRect {
        CGRect(x: margin + pad + r.minX * pitch, y: margin + pad + r.minY * pitch, width: r.width * pitch - gap, height: r.height * pitch - gap)
    }

    /// The key at a point. Half the gap between two keys belongs to each; of keys on top of each other, the top one.
    func key(at point: CGPoint, of keys: [PlacedKey]) -> Int? {
        keys.indices.last { i in
            [frame(keys[i]), keys[i].extra.map { frame($0) } ?? .null].contains { $0.insetBy(dx: -gap / 2, dy: -gap / 2).contains(point) }
        }
    }
}

/// A deck on screen. The deck panel shows it; Settings passes `onTap` to pick keys.
struct DeckView: View {
    let layout: Layout
    let actions: [Int: KeyAction]
    let unit: CGFloat
    var look = Look.tile
    var appearance = Appearance.system
    var hideUnassigned = false
    var hidden: Set<String> = []
    var system = SystemState()
    var extensions: [String: Extension] = [:]
    var live: [String: Live] = [:]
    var solo = false               // one key on its own (silent mode's shelf)
    var dimmed: Set<String> = []   // Settings: hidden keys, faded instead of gone, so you can bring them back
    var levels: [Level] = []
    var selected: Int? = nil                       // Settings: the selected key, by its index in `layout.placed`
    var also: Set<Int> = []                        // Settings: more selected keys, edited together
    var onTap: ((Int) -> Void)? = nil
    var snap = 0.25                                // Settings: dragged keys land on multiples of this; 0 = anywhere
    var onMove: ((Int, CGPoint) -> Void)? = nil    // Settings: a key was dragged to this x, y in key units
    var onResize: ((Int, CGSize) -> Void)? = nil   // Settings: the selected key's corner was dragged to this size
    var onDrop: ((Int?, CGPoint, String) -> Void)? = nil // Settings: a palette item dropped on a key (its index) or between keys (x, y in key units)
    var movable: Set<Int> = []                     // Settings: keys whose action you can drag onto another key
    var onSwap: ((Int, Int) -> Void)? = nil        // Settings: the first key's action was dragged onto the second key
    var room = false                               // Settings: a key of room around your own deck, to drop or drag keys past its edge
    @Environment(\.colorScheme) var scheme
    @State private var drag: (index: Int, by: CGSize)?  // a key on the move, or, with `onSwap`, its action
    @State private var over: Int?                       // the key the dragged action would land on
    @State private var resize: (index: Int, by: CGSize)?

    var body: some View {
        let m = DeckMetrics(unit: unit)
        let dark = appearance == .dark || (appearance == .system && scheme == .dark)
        let shown = layout.placed.indices.filter { Self.isShown(layout.placed[$0], hidden: hidden, hideUnassigned: hideUnassigned, actions: actions) }
        let keys = shown.map { layout.placed[$0] }
        // Trimmed to the keys that show: hidden ones on the edge leave no empty space, so the deck stays centered.
        let placed = keys.map(m.frame) + keys.compactMap { $0.extra.map(m.frame) }
        let shift = CGPoint(x: (placed.map(\.minX).min() ?? 0) - m.margin - m.pad, y: (placed.map(\.minY).min() ?? 0) - m.margin - m.pad)
        let frames = keys.map { m.frame($0).offsetBy(dx: -shift.x, dy: -shift.y) }
        let extras = keys.map { $0.extra.map { m.frame($0).offsetBy(dx: -shift.x, dy: -shift.y) } }
        let all = frames + extras.compactMap { $0 }
        let width = (all.map(\.maxX).max() ?? 0) + m.pad + m.margin
        let height = (all.map(\.maxY).max() ?? 0) + m.pad + m.margin
        let hit = { (point: CGPoint) in m.key(at: CGPoint(x: point.x + shift.x, y: point.y + shift.y), of: keys) }
        // Where a dragged action lands: not where it is, and not on Esc or a modifier, which can't have one.
        let landing = { (point: CGPoint, from: Int) in hit(point).flatMap { $0 != from && keys[$0].key.isAssignable ? shown[$0] : nil } }
        ZStack(alignment: .topLeading) {
            Plate(path: Outline.path(all.map { $0.insetBy(dx: -m.pad, dy: -m.pad) }, radius: m.pad * 1.3),
                  look: look, dark: dark, unit: unit)
            ForEach(keys.indices, id: \.self) { i in
                let key = keys[i].key
                let frame = frames[i]
                // An L-shaped key (the ISO Enter) gets one face over both of its rectangles, in its own coordinates.
                let outline = extras[i].map {
                    Outline.path([frame, $0], radius: unit * 0.16).offsetBy(dx: -frame.minX, dy: -frame.minY)
                }
                let size = resize?.index == shown[i] ? m.frame(CGRect(origin: .zero, size: newSize(shown[i], m))).size : frame.size
                let cap = { (key: Key, action: KeyAction?, selected: Bool) in
                    KeyCap(key: key, action: action, size: size, unit: unit, gap: m.gap, look: action?.look ?? look, dark: dark, system: system,
                           extensionAction: (action?.extensionRef).flatMap { extensions[$0.id]?.action($0.action) },
                           // Live values belong to extension keys: on another level, the same letter does something else.
                           live: action?.action == .ext ? key.label.flatMap { live[$0.lowercased()] } : nil,
                           selected: selected, solo: solo, outline: outline,
                           level: action.flatMap { action in levels.first { $0.id == action.target && action.action == .level } })
                }
                let action = key.code.flatMap { actions[$0] }
                let moving = onSwap != nil && drag != nil
                let lifted = moving && drag?.index == shown[i], lands = moving && over == shown[i]
                // While its action is dragged, a key shows what it would get instead.
                let instead = lifted ? over.flatMap { movable.contains($0) ? layout.placed[$0].key.code : nil }.flatMap { actions[$0] } : action
                cap(key, instead, moving ? lands : selected == shown[i] || also.contains(shown[i]))
                    .opacity(key.label.map { dimmed.contains($0.lowercased()) } == true && !lands ? 0.3 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        if onResize != nil, selected == shown[i], also.isEmpty { // drag the corner to resize
                            Circle().fill(Color.accentColor)
                                .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
                                .frame(width: 11, height: 11)
                                .offset(x: 4, y: 4)
                                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                    .onChanged { resize = (shown[i], $0.translation) }
                                    .onEnded { _ in
                                        let to = newSize(shown[i], m)
                                        resize = nil
                                        onResize?(shown[i], to)
                                    })
                        }
                    }
                    .offset(x: frame.minX, y: frame.minY)
                    .offset(drag?.index == shown[i] && !lifted ? offset(to: target(shown[i], m), from: keys[i], m) : .zero)
                    .zIndex(drag?.index == shown[i] ? 1 : 0)
                    .onTapGesture { onTap?(shown[i]) }
                    .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("deck"))
                        .onChanged {
                            drag = (shown[i], $0.translation)
                            over = landing($0.location, i)
                        }
                        .onEnded {
                            let to = target(shown[i], m), other = landing($0.location, i)
                            drag = nil
                            onMove?(shown[i], to)
                            if let other { onSwap?(shown[i], other) }
                        }, including: onMove != nil || movable.contains(shown[i]) ? .all : .subviews)
                if lifted, let drag { // its action, under the pointer
                    cap(Key(), action, false)
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                        .opacity(0.85)
                        .offset(x: frame.minX + drag.by.width, y: frame.minY + drag.by.height)
                        .zIndex(2)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .coordinateSpace(.named("deck"))
        .padding(room ? m.pitch : 0)
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, location in // for the whole deck: a drop area on each key got no drops (macOS 27)
            guard let item = items.first, let onDrop else { return false }
            let step = snap > 0 ? snap : 0.01
            let edge = room ? m.pitch : 0
            // Between keys: where a new key goes, centered on the drop.
            func unit(_ points: CGFloat, _ shift: CGFloat) -> Double { (((points - edge + shift - m.margin - m.pad) / m.pitch - 0.5) / step).rounded() * step }
            onDrop(hit(CGPoint(x: location.x - edge, y: location.y - edge)).map { shown[$0] },
                   CGPoint(x: unit(location.x, shift.x), y: unit(location.y, shift.y)), item)
            return true
        }
    }

    /// Where the dragged key lands, in key units, on the snap steps.
    private func target(_ index: Int, _ m: DeckMetrics) -> CGPoint {
        let key = layout.placed[index]
        let by = drag?.index == index ? drag!.by : .zero
        func land(_ from: Double, _ points: CGFloat) -> Double {
            let to = from + points / m.pitch
            return snap > 0 ? (to / snap).rounded() * snap : (to * 100).rounded() / 100
        }
        return CGPoint(x: land(key.x, by.width), y: land(key.y, by.height))
    }

    /// The resized key's width and height, in key units, on the snap steps.
    private func newSize(_ index: Int, _ m: DeckMetrics) -> CGSize {
        let key = layout.placed[index]
        let by = resize?.index == index ? resize!.by : .zero
        let step = snap > 0 ? snap : 0.01
        func land(_ from: Double, _ points: CGFloat) -> Double { max(step, ((from + points / m.pitch) / step).rounded() * step) }
        return CGSize(width: land(key.w, by.width), height: land(key.h, by.height))
    }

    private func offset(to target: CGPoint, from key: PlacedKey, _ m: DeckMetrics) -> CGSize {
        CGSize(width: (target.x - key.x) * m.pitch, height: (target.y - key.y) * m.pitch)
    }

    static func isShown(_ placed: PlacedKey, hidden: Set<String>, hideUnassigned: Bool, actions: [Int: KeyAction]) -> Bool {
        if let label = placed.key.label?.lowercased(), hidden.contains(label) { return false }
        if hideUnassigned, placed.key.code.flatMap({ actions[$0] }) == nil { return false }
        return true
    }
}

/// The plate under the keys: one shape around all of them, holes left open.
private struct Plate: View {
    let path: Path
    let look: Look
    let dark: Bool
    let unit: CGFloat

    var body: some View {
        let shape = PathShape(path: path)
        if look == .glass, #available(macOS 26, *) { // Liquid Glass: the desktop shows through, blurred. It brings its own edge and shadow.
            ZStack {
                Color.clear.glassEffect(.regular, in: shape)
                // Plain dark glass is grey over white windows. A fill, not a glass tint: macOS drops the tint in a window
                // that isn't key, like Settings' preview, which has to show what the real deck shows.
                if dark { shape.fill(Color.black.opacity(0.4), style: FillStyle(eoFill: true)) }
            }
            .environment(\.colorScheme, dark ? .dark : .light) // the deck's appearance, not the system's
        } else {
            ZStack {
                if look == .glass {
                    VisualEffect(dark: dark).clipShape(shape, style: FillStyle(eoFill: true))
                }
                shape.fill(fill, style: FillStyle(eoFill: true))
            }
            .overlay(shape.stroke(dark ? Color.white.opacity(0.2) : Color.black.opacity(0.16), lineWidth: 1))
            .shadow(color: .black.opacity(dark ? 0.5 : 0.28), radius: unit * 0.35, y: unit * 0.18)
        }
    }

    private var fill: Color {
        switch look {
        case .tile: dark ? Color(hex: "#111215")! : Color(hex: "#E2E2E7")!
        case .keycap: dark ? Color(hex: "#1C1C1E")! : Color(hex: "#E5E5EA")!
        case .glass: dark ? Color.black.opacity(0.32) : Color.white.opacity(0.32)
        }
    }
}

private struct PathShape: Shape {
    let path: Path
    func path(in rect: CGRect) -> Path { path }
}

/// Blurs what's behind the window, for the Glass look before macOS 26.
private struct VisualEffect: NSViewRepresentable {
    let dark: Bool

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = dark ? .hudWindow : .popover
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua) // the deck's own appearance, not the system's
    }
}

struct KeyCap: View {
    let key: Key
    let action: KeyAction?
    let size: CGSize
    let unit: CGFloat
    let gap: CGFloat
    var look = Look.tile
    var dark = true
    var system = SystemState()
    var extensionAction: Extension.Action? = nil
    var live: Live? = nil
    var selected = false
    var solo = false               // a volume key on its own holds the whole slider
    var outline: Path? = nil       // an L-shaped key's face (the ISO Enter), reaching past its frame
    var level: Level? = nil        // what a level key opens: its symbol and name

    private var radius: CGFloat { unit * 0.13 }
    private var small: Bool { size.height < unit * 0.7 } // the MacBook's ↑ and ↓: the letter only

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: unit * 0.16, style: .continuous)
        let faceShape = outline.map { AnyShape(PathShape(path: $0)) } ?? AnyShape(shape)
        let picture = small ? Picture.none : picture
        let style = KeyStyle(action: action, look: look, dark: dark, plain: picture.fillsKey)
        ZStack(alignment: .topLeading) {
            if style.highlight {
                Rectangle().fill(Color.white.opacity(0.16)).frame(height: 1).frame(maxHeight: .infinity, alignment: .top)
            }
            if let action, action.action == .volumeUp || action.action == .volumeDown {
                slider(upper: action.action == .volumeUp, style: style)
            }
            if let level = live?.level { // an extension's meter, e.g. CPU load
                Rectangle()
                    .fill(style.meter)
                    .frame(height: size.height * min(1, max(0, level)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            face(picture, style: style)
            letter(onPicture: picture.fillsKey, style: style)
            if action?.action == .level, !small { // opens more keys
                Image(systemName: "chevron.right")
                    .font(.system(size: unit * 0.11, weight: .heavy))
                    .foregroundStyle(style.letter)
                    .frame(width: unit * 0.22, height: unit * 0.22)
                    .background(Color.white.opacity(0.18), in: Circle())
                    .padding(unit * 0.08)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
        .background(alignment: .topLeading) { faceShape.fill(style.fill) } // not clipped: an L reaches past the frame
        .overlay(alignment: .topLeading) {
            if picture.fillsKey { // an app icon or a picture still needs its edge on the plate
                shape.strokeBorder(dark ? Color.white.opacity(0.32) : Color.black.opacity(0.2), lineWidth: 1.5)
            } else if let border = style.border {
                faceShape.stroke(border, lineWidth: 1)
            }
        }
        .overlay { if selected { shape.inset(by: -3.5).stroke(Color.accentColor, lineWidth: 2.5) } }
        .shadow(color: .black.opacity(style.shadow), radius: 1, y: 1)
    }

    // MARK: - What the key shows

    enum Picture {
        case none
        case app(NSImage)       // the app's own icon, over the whole key
        case image(NSImage)     // your picture, over the whole key
        case symbol(String)
        case glyph(String)      // an emoji, big
        
        var fillsKey: Bool {
            switch self {
            case .app, .image: true
            case .none, .symbol, .glyph: false
            }
        }
    }

    private var picture: Picture {
        guard let action else { return .none }
        if action.icon == .image, let path = action.image,
           let image = NSImage(contentsOfFile: (path as NSString).expandingTildeInPath) {
            return .image(image)
        }
        if action.icon != .symbol, action.action == .open, let target = action.target,
           let url = Actions.url(for: target), url.isFileURL {
            // Resolved first: /Applications/Safari.app is a link now, and a link's icon carries an alias arrow.
            return .app(NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().path))
        }
        if action.action == .text, let text = action.target, text.count <= 2, action.symbol == nil {
            return .glyph(text)
        }
        if action.action == .level, action.symbol == nil, let mark = level?.symbol {
            return NSImage(systemSymbolName: mark, accessibilityDescription: nil) == nil ? .glyph(mark) : .symbol(mark)
        }
        return .symbol(action.symbol ?? symbol(action))
    }

    @ViewBuilder private func face(_ picture: Picture, style: KeyStyle) -> some View {
        let side = min(size.width, size.height)
        switch picture {
        case .none:
            EmptyView()
        case .app(let icon):
            // A macOS icon's body is 80.5% of the image, with corners rounder than a key's. On a square key, 1.34 covers
            // the whole key, so the key's own corners clip it (about 3.5% cropped at each edge). A wider or taller key
            // can't be covered without cutting the icon apart, so it shows the whole icon in its middle.
            let zoom = abs(size.width - size.height) < 1 ? 1.34 : 1
            Image(nsImage: icon).resizable().interpolation(.high)
                .frame(width: side * zoom, height: side * zoom)
                .frame(width: size.width, height: size.height)
            if action?.showTitle == true, let title { scrim(title) }
        case .image(let image):
            Image(nsImage: image).resizable().scaledToFill().frame(width: size.width, height: size.height)
            if action?.showTitle != false, let title = action?.title { scrim(title) }
        case .glyph(let text):
            VStack(spacing: unit * 0.04) {
                Text(text).font(.system(size: unit * (action?.showTitle != false && title != nil ? 0.34 : 0.46)))
                if action?.showTitle != false, let title {
                    Text(title)
                        .font(.system(size: unit * 0.15, weight: .semibold))
                        .foregroundStyle(style.title)
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, unit * 0.1)
        case .symbol(let name):
            VStack(spacing: unit * 0.05) {
                Image(systemName: name)
                    .font(.system(size: unit * 0.3, weight: .medium))
                    .foregroundStyle(style.glyph)
                    .frame(height: unit * 0.4)
                if action?.showTitle != false, let title {
                    Text(title)
                        .font(.system(size: unit * 0.15, weight: .semibold))
                        .foregroundStyle(style.title)
                        .lineLimit(1)
                        .padding(.horizontal, 3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.top, unit * 0.1)
        }
    }

    private func scrim(_ title: String) -> some View {
        Text(title)
            .font(.system(size: unit * 0.14, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .padding(.vertical, unit * 0.04)
            .background(Color.black.opacity(0.42))
            .frame(maxHeight: .infinity, alignment: .bottom)
    }

    @ViewBuilder private func letter(onPicture: Bool, style: KeyStyle) -> some View {
        if action?.showLetter != false, let label = key.label, label != "space" {
            Text(label)
                .font(.system(size: unit * (label.count > 2 ? 0.14 : 0.18), weight: .semibold))
                .foregroundStyle(onPicture ? Color.white : style.letter)
                .padding(.horizontal, onPicture ? unit * 0.06 : 0)
                .padding(.vertical, onPicture ? unit * 0.03 : 0)
                .background(onPicture ? Color.black.opacity(0.5) : .clear, in: RoundedRectangle(cornerRadius: unit * 0.08))
                .padding(.leading, unit * (onPicture ? 0.07 : 0.11))
                .padding(.top, unit * (onPicture ? 0.07 : 0.09))
        }
    }

    private var title: String? {
        guard let action else { return nil }
        if action.action == .ext { return live?.title ?? action.title ?? extensionAction?.name }
        return action.title ?? defaultTitle(action)
    }

    /// The volume-down key is the bottom half of one slider, volume-up the top half,
    /// as if the two keys were stacked. Returns the level's height above this key's bottom edge;
    /// the fill crosses the seam at 50%. A key on its own (`solo`) is a plain meter.
    static func sliderLevel(_ volume: Float, upper: Bool, solo: Bool = false, height: CGFloat, gap: CGFloat, radius: CGFloat) -> CGFloat {
        if solo { return CGFloat(volume) * height }
        let level = radius + CGFloat(volume) * (2 * height + gap - 2 * radius)
        return upper ? level - height - gap : level
    }

    /// The fill rises through volume down, then on into volume up: one slider over two keys.
    private func slider(upper: Bool, style: KeyStyle) -> some View {
        let level = Self.sliderLevel(system.volume, upper: upper, solo: solo, height: size.height, gap: gap, radius: radius)
        return Rectangle()
            .fill(system.muted ? Color.gray.opacity(0.25) : style.meter)
            .frame(height: min(size.height, max(0, level)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// A symbol for an app, file or link, for keys that show a symbol instead of the app's own icon.
    static func symbol(opening target: String?) -> String {
        guard let url = target.flatMap(Actions.url(for:)) else { return "link" }
        guard url.isFileURL else { return "link" }
        let known = ["Calendar": "calendar", "Safari": "safari", "Notes": "note.text", "Terminal": "terminal",
                     "Finder": "folder", "Mail": "envelope", "Music": "music.note", "Messages": "message",
                     "App Store": "bag", "Photos": "photo", "System Settings": "gearshape", "Reminders": "checklist",
                     "Maps": "map", "Xcode": "hammer", "Preview": "eye", "Calculator": "plusminus", "Weather": "cloud.sun"]
        let name = url.deletingPathExtension().lastPathComponent
        if let symbol = known[name] { return symbol }
        if url.pathExtension == "app" { return "app" }
        return url.hasDirectoryPath ? "folder" : "doc"
    }

    /// The folder with an arrow came with macOS 26.
    static let goToFolderSymbol = NSImage(systemSymbolName: "arrow.forward.folder", accessibilityDescription: nil) == nil ? "folder" : "arrow.forward.folder"

    private func symbol(_ action: KeyAction) -> String {
        switch action.action {
        case .open: Self.symbol(opening: action.target)
        case .goToFolder: Self.goToFolderSymbol
        case .volumeUp: "speaker.wave.3.fill"
        case .volumeDown: "speaker.wave.1.fill"
        case .mute: system.muted ? "speaker.slash.fill" : "speaker.fill"
        case .input: "globe"
        case .shell: "terminal"
        case .ext: live?.symbol ?? extensionAction?.symbol ?? "puzzlepiece.extension"
        case .level: "square.stack.3d.up"
        case .back: "arrow.left"
        case .nextLevel: "chevron.forward.2"
        case .previousLevel: "chevron.backward.2"
        case .text: "text.cursor"
        }
    }

    private func defaultTitle(_ action: KeyAction) -> String? {
        switch action.action {
        case .open: action.target.flatMap { Actions.url(for: $0) }.map { $0.isFileURL ? $0.deletingPathExtension().lastPathComponent : ($0.host() ?? $0.absoluteString) }
        case .goToFolder: "Go to…" // the whole name doesn't fit on a key
        case .volumeUp, .volumeDown: action.action == .volumeUp || solo ? "\(Int((system.volume * 100).rounded()))%" : nil
        case .mute: system.muted ? "Muted" : nil
        case .input: system.inputName
        case .shell, .ext: nil
        case .level: level?.name
        case .back: "Back"
        case .nextLevel: "Next"
        case .previousLevel: "Previous"
        case .text: (action.target?.count ?? 0) > 2 ? action.target : nil
        }
    }
}

/// A key's colors, from its look, light or dark, and its own color.
struct KeyStyle {
    var fill: Color
    var letter: Color
    var glyph: Color
    var title: Color
    var meter: Color
    var border: Color?
    var highlight = false
    var shadow = 0.0

    /// `plain`: the key shows an app icon or a picture, on a neutral face.
    init(action: KeyAction?, look: Look, dark: Bool, plain: Bool) {
        let hex = action.map { $0.color ?? Self.defaultColor($0) }
        let color = hex.flatMap(Color.init(hex:)) ?? .gray
        let lightColor = hex.map(Self.isLight) ?? false
        switch look {
        case .tile:
            if let action, !plain {
                fill = color
                letter = lightColor ? Color.black.opacity(0.6) : Color.white.opacity(0.78)
                glyph = action.color == nil && action.action == .open ? .white : (lightColor ? Color.black.opacity(0.85) : .white)
                title = lightColor ? Color.black.opacity(0.85) : .white
                border = !dark && lightColor ? Color.black.opacity(0.12) : nil
            } else if action != nil {
                fill = dark ? Color(hex: "#2C2D33")! : .white
                letter = dark ? Color.white.opacity(0.78) : Color.black.opacity(0.6)
                glyph = dark ? .white : .black
                title = dark ? .white : Color(hex: "#1D1D1F")!
            } else {
                fill = dark ? Color(hex: "#25262B")! : .white
                letter = dark ? Color(hex: "#8E8E93")! : Color(hex: "#6E6E73")!
                glyph = letter
                title = letter
            }
            meter = lightColor ? Color.black.opacity(0.08) : Color.white.opacity(0.17)
            highlight = dark && action != nil && !plain
            shadow = dark ? 0.45 : 0.18
        case .keycap:
            fill = action == nil ? (dark ? Color.white.opacity(0.06) : Color.black.opacity(0.055)) : (dark ? Color(hex: "#3A3A3C")! : .white)
            letter = action == nil ? (dark ? Color(hex: "#8E8E93")! : Color(hex: "#A1A1A6")!) : (dark ? Color(hex: "#AEAEB2")! : Color(hex: "#86868B")!)
            glyph = action?.color != nil ? color : (dark ? Color(hex: "#E5E5EA")! : Color(hex: "#3A3A3C")!)
            title = dark ? Color(hex: "#F5F5F7")! : Color(hex: "#1D1D1F")!
            meter = Color.accentColor.opacity(0.22)
            shadow = action == nil ? 0 : (dark ? 0.5 : 0.2)
        case .glass:
            if dark {
                fill = Color.white.opacity(action == nil ? 0.06 : 0.17)
                border = Color.white.opacity(action == nil ? 0.14 : 0.42)
            } else { // white keys don't show over white windows, or on the solid plate Reduce transparency makes
                fill = Color.black.opacity(action == nil ? 0.04 : 0.08)
                border = Color.black.opacity(action == nil ? 0.1 : 0.2)
            }
            letter = dark ? Color.white.opacity(action == nil ? 0.55 : 0.82) : Color.black.opacity(action == nil ? 0.5 : 0.62)
            glyph = dark ? Self.lighter(hex) : (lightColor ? Color(hex: "#1D1D1F")! : color)
            title = dark ? .white : Color(hex: "#1D1D1F")!
            meter = dark ? Color.white.opacity(0.16) : Color.black.opacity(0.07)
            shadow = 0
        }
    }

    /// Every action kind has a color, until you pick your own.
    static func defaultColor(_ action: KeyAction) -> String {
        switch action.action {
        case .open: action.target.flatMap(Actions.url(for:))?.isFileURL == false ? "#005BB5" : "#2C2C2E"
        case .volumeUp, .volumeDown: "#1E7F3B"
        case .mute: "#B44D00"
        case .input: "#3A3A3C"
        case .shell: "#2C2C2E"
        case .ext: "#7B3FC4"
        case .level, .text: "#3A3A3C"
        case .goToFolder, .back, .nextLevel, .previousLevel: "#005BB5"
        }
    }

    /// The color as a pastel: a glyph on dark glass. Greys go nearly white.
    static func lighter(_ hex: String?) -> Color {
        guard let (r, g, b) = hex.flatMap(Color.rgb) else { return .white }
        let c = NSColor(srgbRed: r, green: g, blue: b, alpha: 1)
        return c.saturationComponent < 0.15 ? Color(white: 0.9) : Color(hue: c.hueComponent, saturation: min(c.saturationComponent, 0.45), brightness: 1)
    }

    /// Light enough for dark text, like white or yellow keys.
    static func isLight(_ hex: String) -> Bool {
        guard let (r, g, b) = Color.rgb(hex) else { return false }
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6
    }
}

extension Color {
    /// "#RRGGBB" or "RRGGBB".
    init?(hex: String) {
        guard let (r, g, b) = Color.rgb(hex) else { return nil }
        self.init(red: r, green: g, blue: b)
    }

    static func rgb(_ hex: String) -> (Double, Double, Double)? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return (Double(value >> 16 & 0xFF) / 255, Double(value >> 8 & 0xFF) / 255, Double(value & 0xFF) / 255)
    }
}
