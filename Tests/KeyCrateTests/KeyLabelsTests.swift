import Testing
@testable import KeyCrate

// The legends measured on a MacBook with a German ISO keyboard. Skipped where a layout isn't installed.
private let us = "com.apple.keylayout.US", german = "com.apple.keylayout.German"

private func installed(_ id: String) -> ConditionTrait {
    .enabled("\(id) not installed") { await !KeyLabels.labels(inputSourceID: id, keyboard: .ansi).isEmpty }
}

@Test(installed(us)) @MainActor
func usLegendsOnISO() {
    let labels = KeyLabels.labels(inputSourceID: us, keyboard: .iso)
    // ISO: § left of 1 (code 10), ` next to left Shift (code 50).
    let measured = [10: "§", 16: "Y", 6: "Z", 33: "[", 30: "]", 41: ";", 39: "'", 42: "\\", 50: "`", 27: "-", 24: "=", 44: "/"]
    #expect(labels.filter { measured[$0.key] != nil } == measured)
    // space, return, tab, delete, esc, F1, ←, ⇧ type nothing visible: the layout file's glyphs stay.
    #expect([49, 36, 48, 51, 53, 122, 123, 56].allSatisfy { labels[$0] == nil })
}

@Test(installed(german)) @MainActor
func germanLegendsOnISO() {
    let labels = KeyLabels.labels(inputSourceID: german, keyboard: .iso)
    let measured = [10: "^", 16: "Z", 6: "Y", 33: "Ü", 30: "+", 41: "Ö", 39: "Ä", 42: "#", 50: "<", 27: "ß", 24: "´", 44: "-"]
    #expect(labels.filter { measured[$0.key] != nil } == measured)
}

@Test(installed(us)) @MainActor
func jisKeyboardsTypeOtherLegends() {
    let jis = KeyLabels.labels(inputSourceID: us, keyboard: .jis)
    #expect(jis[93] == "¥" && jis[33] == "@" && KeyLabels.labels(inputSourceID: us, keyboard: .ansi)[33] == "[")
}

@Test @MainActor
func labelsFollowTheInputSource() {
    #expect(!KeyLabels.labels(keyboard: .ansi).isEmpty) // the layout in use
    #expect(KeyLabels.labels(inputSourceID: "com.example.none", keyboard: .ansi).isEmpty)
}

@Test func keyboardShapesRoundTrip() {
    for shape in KeyboardShape.allCases { #expect(KeyboardShape(keyboardType: Int(shape.keyboardType)) == shape) }
    #expect(KeyboardShape(keyboardType: 43) == .ansi) // the Dygma Raise's entry in com.apple.keyboardtype.plist
    #expect(KeyboardShape(keyboardType: 0) == nil)
}
