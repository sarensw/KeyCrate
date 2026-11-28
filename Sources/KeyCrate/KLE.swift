import Carbon.HIToolbox
import Foundation

/// Layouts from keyboard-layout-editor.com, as its "Download JSON" saves them: rows of legends, each key led by
/// objects that move it (x, y) or size it (w, h, and x2, y2, w2, h2 for a second rectangle like the ISO Enter).
/// Rotated keys are left out.
enum KLE {
    /// `labels`: what each key code types, to find the key a legend names (KeyLabels for the input source in use).
    static func layout(_ data: Data, name: String, labels: [Int: String]) throws -> Layout {
        guard let items = try? JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw ConfigError(description: "Not a layout: KeyCrate reads its own files and keyboard-layout-editor.com's \"Download JSON\".")
        }
        var layout = Layout(name: name, rows: [])
        var y = 0.0
        var used = Set<Int>()
        for item in items {
            if let meta = item as? [String: Any] { // the keyboard's own name and notes
                if let title = meta["name"] as? String, !title.isEmpty { layout.name = title }
                continue
            }
            guard let row = item as? [Any] else { continue }
            var x = 0.0
            var next: [String: Double] = [:] // sizes for the next key only
            for entry in row {
                if let props = entry as? [String: Any] {
                    for (key, value) in props { if let number = value as? NSNumber { next[key] = number.doubleValue } }
                    x += next.removeValue(forKey: "x") ?? 0
                    y += next.removeValue(forKey: "y") ?? 0
                    continue
                }
                guard let legends = entry as? String else { continue }
                // "!\n1": the shifted legend on top, the key's own below it.
                let legend = legends.split(separator: "\n").last.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
                let w = next["w"] ?? 1
                var key = code(for: legend, wide: w >= 4, labels: labels, used: used) ?? layout.nextFreeKey() ?? Key()
                if let code = key.code { used.insert(code) }
                key.width = w == 1 ? nil : w
                key.height = next["h"].flatMap { $0 == 1 ? nil : $0 }
                if let w2 = next["w2"] {
                    key.w2 = w2
                    key.h2 = next["h2"] ?? 1
                    key.x2 = next["x2"] ?? 0
                    key.y2 = next["y2"] ?? 0
                }
                layout.placed.append(PlacedKey(key: key, x: x, y: y))
                x += w
                next = [:]
            }
            y += 1
        }
        guard !layout.placed.isEmpty else { throw ConfigError(description: "The file has no keys.") }
        return layout.normalized()
    }

    /// The key a legend names: a letter, digit or sign the keyboard types, or a key's name like Esc, Tab or Shift.
    static func code(for legend: String, wide: Bool, labels: [Int: String], used: Set<Int>) -> Key? {
        let name = legend.lowercased()
        // The second Shift, Control, Option or Command is the one on the right.
        let named = named[name].map { used.contains($0) ? right[$0] ?? $0 : $0 }
        let code = (name.isEmpty && wide ? kVK_Space : nil)
            ?? named
            ?? labels.first { $0.value.lowercased() == name && !used.contains($0.key) }?.key
            ?? Layout.triggerRows.joined().first { $0.label.lowercased() == name }?.code
        guard let code, !used.contains(code) else { return nil }
        return Key(label: legend.isEmpty ? (code == kVK_Space ? nil : legend) : legend, code: code)
    }

    static let right = [kVK_Shift: kVK_RightShift, kVK_Control: kVK_RightControl, kVK_Option: kVK_RightOption, kVK_Command: kVK_RightCommand]

    static let named: [String: Int] = [
        "esc": kVK_Escape, "escape": kVK_Escape, "tab": kVK_Tab, "caps lock": kVK_CapsLock, "caps": kVK_CapsLock,
        "shift": kVK_Shift, "ctrl": kVK_Control, "control": kVK_Control, "alt": kVK_Option, "option": kVK_Option,
        "opt": kVK_Option, "cmd": kVK_Command, "command": kVK_Command, "win": kVK_Command, "super": kVK_Command,
        "space": kVK_Space, "enter": kVK_Return, "return": kVK_Return, "backspace": kVK_Delete, "bksp": kVK_Delete,
        "delete": kVK_ForwardDelete, "del": kVK_ForwardDelete, "home": kVK_Home, "end": kVK_End,
        "pgup": kVK_PageUp, "page up": kVK_PageUp, "pgdn": kVK_PageDown, "page down": kVK_PageDown,
        "↑": kVK_UpArrow, "↓": kVK_DownArrow, "←": kVK_LeftArrow, "→": kVK_RightArrow,
        "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow, "fn": kVK_Function,
        "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
        "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
        "~": kVK_ANSI_Grave, "`": kVK_ANSI_Grave,
    ]
}
