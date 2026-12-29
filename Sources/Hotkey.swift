import AppKit

enum TalkKey: String, CaseIterable {
    case rightOption, rightCommand, fn
    var title: String {
        switch self {
        case .rightOption: "Right Option"
        case .rightCommand: "Right Command"
        case .fn: "Fn (Globe)"
        }
    }
    var code: UInt16 { switch self { case .rightOption: 61; case .rightCommand: 54; case .fn: 63 } }
    /// The bits that say which side a modifier is on: ours, and both. Fn has none.
    var sides: (mine: UInt, both: UInt) { switch self { case .rightOption: (0x40, 0x60); case .rightCommand: (0x10, 0x18); case .fn: (0, 0) } }
    /// Whether the key is physically down now. Fn is read as a flag, as it is not a normal key on every keyboard.
    var isDown: Bool {
        self == .fn ? CGEventSource.flagsState(.hidSystemState).contains(.maskSecondaryFn) : CGEventSource.keyState(.hidSystemState, key: code)
    }
    var flag: NSEvent.ModifierFlags { switch self { case .rightOption: .option; case .rightCommand: .command; case .fn: .function } }
}

/// Hold the key to talk. Tap it twice to talk hands-free, and once more to stop. Esc cancels.
final class Hotkey {
    var key: TalkKey
    var onStart: () -> Void = {}
    var onStop: () -> Void = {}
    var onCancel: () -> Void = {}

    private enum State { case idle, holding(since: TimeInterval), tapped(at: TimeInterval), handsFree, ignoring }
    private var state = State.idle
    private var seenDown = false, missed = 0
    private var monitors: [Any] = []
    private var poll: Timer?, fnDown = false
    private var tap: CFMachPort?, nextTry = 0.0
    private static let tap = 0.3

    init(key: TalkKey) { self.key = key }

    /// macOS only delivers other apps' keys once Accessibility is allowed, so call this again after that.
    func listen() {
        monitors.forEach(NSEvent.removeMonitor)
        let types: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        monitors = [
            NSEvent.addGlobalMonitorForEvents(matching: types) { [weak self] in self?.handle($0) },
            NSEvent.addLocalMonitorForEvents(matching: types) { [weak self] in self?.handle($0); return $0 },
        ].compactMap { $0 }
        // Fn is read ahead of other dictation apps, which may keep it to themselves. Until that is allowed (Input
        // Monitoring), it is read from the keyboard's state, which works when no other app takes it.
        poll?.invalidate()
        poll = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.pollFn() }
        RunLoop.main.add(poll!, forMode: .common)
    }

    /// Arrow, page and F keys also set the Fn flag, so they don't count.
    private static let fnLookalikes: [CGKeyCode] = [123, 124, 125, 126, 115, 116, 117, 119, 121, 122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]

    private func pollFn() {
        guard key == .fn, !tapFn() else { return }
        let down = key.isDown
        guard down != fnDown else { return }
        if down, Self.fnLookalikes.contains(where: { CGEventSource.keyState(.hidSystemState, key: $0) }) { return }
        setFn(down)
    }

    private func setFn(_ down: Bool) {
        guard down != fnDown else { return }
        fnDown = down
        change(down: down, at: ProcessInfo.processInfo.systemUptime)
    }

    /// Listens to modifier keys only, in front of other apps' listeners. It never blocks or changes a key.
    /// Returns whether it is running.
    private func tapFn() -> Bool {
        if let tap { return CGEvent.tapIsEnabled(tap: tap) }
        let now = ProcessInfo.processInfo.systemUptime
        guard now > nextTry else { return false }
        nextTry = now + 2
        guard CGPreflightListenEventAccess() else { return false }
        let me = Unmanaged.passUnretained(self).toOpaque()   // the hotkey lives as long as the app
        tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .listenOnly,
                                eventsOfInterest: 1 << CGEventType.flagsChanged.rawValue, callback: { _, type, event, me in
            let hotkey = Unmanaged<Hotkey>.fromOpaque(me!).takeUnretainedValue()
            if type == .tapDisabledByTimeout, let tap = hotkey.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            if type == .flagsChanged, hotkey.key == .fn, event.getIntegerValueField(.keyboardEventKeycode) == 63 {
                hotkey.setFn(event.flags.contains(.maskSecondaryFn))
            }
            return Unmanaged.passUnretained(event)
        }, userInfo: me)
        Log.add("Fn listener: \(tap == nil ? "refused" : "running")")
        guard let tap else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    /// Whether the talk key is still held, as far as we can tell.
    var isHeld: Bool { key == .fn && tap != nil ? fnDown : key.isDown }

    /// The recording ended for another reason, such as an error or the time limit.
    func reset() { state = .idle; fnDown = false }

    func handle(_ e: NSEvent) {
        if e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Paste.mark { return }   // our own Command-V
        if e.type == .keyDown { return keyDown(e.keyCode) }
        guard key != .fn, e.keyCode == key.code else { return }
        // With the left key held too, the plain flag stays on when ours goes up.
        let sides = e.modifierFlags.rawValue & key.sides.both
        change(down: e.modifierFlags.contains(key.flag) && (sides == 0 || sides & key.sides.mine != 0), at: e.timestamp)
    }

    /// Called for each piece of sound. macOS can swallow a key-up, for example when the screen locks; without this the
    /// recording would go on. It only counts once the key has read as down, in case a keyboard never reports it.
    func checkHeld(_ down: Bool, at now: TimeInterval) {
        guard case .holding = state else { return }
        if down { seenDown = true; missed = 0 } else if seenDown {
            missed += 1
            if missed == 3 { change(down: false, at: now) }
        }
    }

    func change(down: Bool, at now: TimeInterval) {
        if down { seenDown = false; missed = 0 }
        switch (state, down) {
        case (.idle, true), (.ignoring, true):   // ignoring: its release never reached us
            state = .holding(since: now); onStart()
        case (.tapped(let at), true):
            if now - at < Self.tap { state = .handsFree } else { state = .holding(since: now) }
            onStart()
        case (.holding(let since), false):
            if now - since < Self.tap { state = .tapped(at: now); onCancel() } else { state = .idle; onStop() }
        case (.handsFree, true):
            state = .ignoring; onStop()   // stops on press; the release that follows does nothing
        case (.ignoring, false):
            state = .idle
        default: break
        }
    }

    func keyDown(_ code: UInt16) {
        switch state {
        case .holding: state = .ignoring; onCancel()          // it was a shortcut, such as Option-E
        case .handsFree where code == 53: state = .idle; onCancel()
        default: break
        }
    }
}
