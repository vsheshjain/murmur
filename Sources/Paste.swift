import AppKit

/// Puts text where the cursor is: straight into the text box if the app allows it, else with Command-V, after which
/// your clipboard is put back.
@MainActor enum Paste {
    /// Marks our own Command-V, so the talk key does not take it for a shortcut you typed.
    nonisolated static let mark: Int64 = 0x4D75726D
    static var board = NSPasteboard.general   // the self-test uses its own
    private static var saved: [[NSPasteboard.PasteboardType: Data]]?   // your clipboard, while our text is on it
    private static var mine = 0

    enum Outcome { case written, pasted, notAllowed }

    static func deliver(_ text: String) -> Outcome {
        guard let front = NSWorkspace.shared.frontmostApplication else { insert(text); return .pasted }
        // With "Choose Apps" in System Settings, only the app's own element answers, not the system-wide one.
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var value: CFTypeRef?
        let found = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value)
        Log.add("focus in \(front.bundleIdentifier ?? "?"): \(found.rawValue)")
        if found == .apiDisabled { copy(text); return .notAllowed }
        if found == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            let field = value as! AXUIElement
            AXUIElementSetMessagingTimeout(field, 0.5)
            let before = place(field)
            let wrote = AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString)
            // Some apps say yes and do nothing, or say no and do it, so look at the text box itself.
            let after = place(field)
            Log.add("write: \(wrote.rawValue), changed: \(before != after)")
            if before != after { return .written }
        }
        insert(text)
        return .pasted
    }

    /// The text box's length and cursor position.
    private static func place(_ field: AXUIElement) -> [Int] {
        var count: CFTypeRef?, range: CFTypeRef?, r = CFRange(location: -1, length: -1)
        AXUIElementCopyAttributeValue(field, kAXNumberOfCharactersAttribute as CFString, &count)
        AXUIElementCopyAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, &range)
        if let range, CFGetTypeID(range) == AXValueGetTypeID() { AXValueGetValue(range as! AXValue, .cfRange, &r) }
        return [count as? Int ?? -1, r.location, r.length]
    }

    static func insert(_ text: String, press: @MainActor () -> Void = commandV) {
        // If the last paste has not been undone yet, the clipboard holds our text: keep what was saved then.
        if saved == nil || board.changeCount != mine {
            saved = (board.pasteboardItems ?? []).map { item in
                item.types.reduce(into: [:]) { $0[$1] = item.data(forType: $1) }
            }
        }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setString("", forType: .init("org.nspasteboard.TransientType"))   // clipboard managers skip it
        board.prepareForNewContents(with: .currentHostOnly)   // not to your other devices
        board.writeObjects([item])
        mine = board.changeCount
        press()
        let now = mine
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if mine == now { restore() } }
    }

    /// Puts your clipboard back, unless something newer was copied.
    static func restore() {
        guard let old = saved else { return }
        saved = nil
        guard board.changeCount == mine else { return }
        board.clearContents()
        board.writeObjects(old.map { types in
            let item = NSPasteboardItem()
            types.forEach { item.setData($1, forType: $0) }
            return item
        })
    }

    private static func commandV() {
        let source = CGEventSource(stateID: .privateState)   // ignores any modifier still held down
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: down)
            e?.flags = .maskCommand
            e?.setIntegerValueField(.eventSourceUserData, value: mark)
            e?.post(tap: .cgSessionEventTap)   // macOS 27.3 rejects the HID tap for an app limited to chosen apps
        }
    }

    static func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }
}
