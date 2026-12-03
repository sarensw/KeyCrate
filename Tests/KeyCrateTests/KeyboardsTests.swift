import Testing
@testable import KeyCrate

@Test func connectedKeyboardsAreListedOnceAndNamed() {
    let keyboards = Keyboards.connected() // also logs one info line per keyboard
    #expect(Set(keyboards).count == keyboards.count)
    #expect(keyboards.allSatisfy { !$0.name.isEmpty })
    // A Mac's own keyboard says its shape, so Settings needn't ask.
    #expect(keyboards.filter(\.isBuiltIn).allSatisfy { $0.shape != nil })
}
