import Carbon
import Foundation

/// Which input source a deck's keycaps follow: the one you picked, the built-in keyboard's own keycaps, or the one
/// you type with. Apple's built-in keyboards report their keycaps' language; other keyboards, like the Raise, don't.
@MainActor enum DeckLabels {
    static func layout(_ layout: Layout, settings: DeckSettings) -> Layout {
        // A free deck (no shape of its own) is typed on the keyboard in use.
        guard let shape = layout.type.flatMap(KeyboardShape.init(rawValue:)) ?? KeyboardShape(keyboardType: Int(LMGetKbdType())) else { return layout }
        let source = settings.labels ?? (layout.type == nil ? nil : builtInSource(for: shape)) ?? KeyLabels.currentInputSourceID
        let labels = KeyLabels.labels(inputSourceID: source, keyboard: shape)
        return labels.isEmpty ? layout : layout.relabeled(labels)
    }

    /// The input source matching the built-in keyboard's keycaps ("German" → com.apple.keylayout.German),
    /// for decks of its shape.
    static func builtInSource(for shape: KeyboardShape) -> String? {
        guard let builtIn = keyboards.first(where: \.isBuiltIn), builtIn.shape == shape, let language = builtIn.language else { return nil }
        return Input.enabled().first { $0.id.hasSuffix("." + language) || $0.name == language }?.id
    }

    // ponytail: read once a minute; keyboards come and go rarely, and every ⌘Space asks.
    private static var cache: (keyboards: [ConnectedKeyboard], at: Date)?
    private static var keyboards: [ConnectedKeyboard] {
        if let cache, Date().timeIntervalSince(cache.at) < 60 { return cache.keyboards }
        let keyboards = Keyboards.connected()
        cache = (keyboards, Date())
        return keyboards
    }
}
