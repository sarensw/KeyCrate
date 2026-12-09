import Carbon
import Foundation
import tb

private let log = tb.Logger(subsystem: "app.KeyCrate", category: "labels")

/// The physical shape of a keyboard. Some layouts type other characters on a JIS keyboard, or on the ISO key
/// next to left Shift. The raw values are the `type` strings of the layout files.
enum KeyboardShape: String, CaseIterable {
    case ansi, iso, jis

    /// A keyboard type of this shape, for `UCKeyTranslate`.
    // ponytail: one type per shape. Every type from 30 up types what 40/41/42 type, on each of the 264 layouts of
    // macOS 27. The first matches in 0...255 don't: 1 (ANSI) differs for Danish, 4 (ISO) for Arabic.
    // Pass the keyboard's own type (com.apple.keyboardtype.plist) instead if a layout ever tells newer types apart.
    var keyboardType: UInt32 {
        switch self {
        case .ansi: 40
        case .iso: 41
        case .jis: 42
        }
    }

    /// The shape of a keyboard type, the number `LMGetKbdType` and com.apple.keyboardtype.plist give.
    /// `KBGetLayoutType` is a table lookup, safe on any thread.
    init?(keyboardType: Int) {
        switch Int(KBGetLayoutType(Int16(truncatingIfNeeded: keyboardType))) {
        case kKeyboardANSI: self = .ansi
        case kKeyboardISO: self = .iso
        case kKeyboardJIS: self = .jis
        default: return nil
        }
    }
}

/// What each key types under an input source, for the legends on the deck's keycaps.
/// Main actor: HIToolbox aborts an app that calls Text Input Sources from two threads.
@MainActor enum KeyLabels {
    /// The keyboard layout in use. With an input method selected (Japanese, Pinyin), the layout it types with.
    /// While you type without Latin letters (Hiragana, Russian, Greek), the Latin layout macOS types ASCII with:
    /// keys are named by their legends, and with kana legends none of your keys would show.
    static var currentInputSourceID: String {
        let source = latin(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
            ? TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
            : TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let id = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(id).takeUnretainedValue() as String
    }

    /// Whether it types Latin letters (macOS: "ASCII-capable").
    static func latin(_ source: TISInputSource) -> Bool {
        TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable)
            .map { CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque($0).takeUnretainedValue()) } ?? false
    }

    /// Legends by virtual key code: what each key types without modifiers, letters capitalized. Keys that type
    /// nothing visible (modifiers, arrows, F-keys, space, return) are left out, so the layout file's glyphs stay.
    /// Empty if no installed keyboard layout has this ID.
    static func labels(inputSourceID: String, keyboard: KeyboardShape) -> [Int: String] {
        let filter = [kTISPropertyInputSourceID as String: inputSourceID] as CFDictionary
        guard let source = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource])?.first,
              let layoutData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            log.error("no key layout id=\(inputSourceID, privacy: .public)")
            return [:]
        }
        let data = Unmanaged<CFData>.fromOpaque(layoutData).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes in
            guard let layout = bytes.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return [:] }
            var labels: [Int: String] = [:]
            for code in 0..<128 {
                var deadKeyState: UInt32 = 0
                var chars = [UniChar](repeating: 0, count: 8)
                var length = 0
                // Without dead keys, a dead key gives its accent: German ^ and ´.
                guard UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDisplay), 0, keyboard.keyboardType,
                                     OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeyState, chars.count, &length, &chars) == noErr
                else { continue }
                let text = String(utf16CodeUnits: chars, count: length)
                guard !text.isEmpty, !text.unicodeScalars.contains(where: invisible.contains) else { continue }
                // ß would become "SS". Letters without a capital of their own (ß, ς) stay as typed.
                let upper = text.uppercased()
                labels[code] = upper.lowercased() == text ? upper : text
            }
            log.debug("labels id=\(inputSourceID, privacy: .public) keyboard=\(keyboard.rawValue, privacy: .public) keys=\(labels.count, privacy: .public)")
            return labels
        }
    }

    /// The legends of the layout in use.
    static func labels(keyboard: KeyboardShape) -> [Int: String] {
        labels(inputSourceID: currentInputSourceID, keyboard: keyboard)
    }

    private static let invisible = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
}
