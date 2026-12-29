// Planted defects for the VM live-check harness (see VMHarness.swift). Each
// reverts one specific fix at its exact code site, so the matching live check
// must go red when it is planted. In a release build `isPlanted` is always
// false: the harness itself is compiled out.
enum HarnessPlant: String, CaseIterable {
    case exposeMessages = "expose-messages"
    case openWhileLocked = "open-while-locked"            // notification click opens before unlock
    case dropInterruptNotice = "drop-interrupt-notice"    // interrupted reply isn't reported
    case keepCodeCategory = "keep-code-category"          // locked banner keeps Copy Code (1.0b4 leak)
    case suppressCodePrompt = "suppress-code-prompt"      // in-conversation prompt never shows
    case chordNotPersisted = "chord-not-persisted"        // recorded global chord isn't saved
    case shortcutRaisesWindow = "shortcut-raises-window"  // locked shortcut raises Textem (1.0b4)
    case suppressAutoCopy = "suppress-auto-copy"           // receipt never reaches the clipboard

    var isPlanted: Bool {
        #if DEBUG
        return VMHarness.planted(self)
        #else
        return false
        #endif
    }
}
