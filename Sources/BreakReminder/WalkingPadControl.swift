import AppKit
import Carbon.HIToolbox
import CoreBluetooth
import Foundation

// MARK: - FTMS control point

extension FTMS {
    /// Fitness Machine Control Point: where commands are written; the answers come back as indications.
    static let controlPoint = CBUUID(string: "2AD9")
    /// Supported Speed Range: minimum, maximum and step in 0.01 km/h.
    static let speedRange = CBUUID(string: "2AD4")

    enum Command: Equatable {
        case requestControl
        case start
        case stop
        case setSpeed(kmh: Double)

        /// Bytes as written to the control point (Bluetooth FTMS 1.0, section 4.16).
        var bytes: [UInt8] {
            switch self {
            case .requestControl: return [0x00]
            case .start: return [0x07]                     // start or resume
            case .stop: return [0x08, 0x01]                // 0x01 stop, 0x02 pause
            case .setSpeed(let kmh):
                let value = UInt16((max(0, min(kmh, 655.35)) * 100).rounded())
                return [0x02, UInt8(value & 0xff), UInt8(value >> 8)]
            }
        }

        var opcode: UInt8 { bytes[0] }
    }

    enum ResultCode: UInt8 {
        case success = 0x01, notSupported, invalidParameter, operationFailed, controlNotPermitted

        var message: String {
            switch self {
            case .success: return "Done"
            case .notSupported: return "The pad does not support that command"
            case .invalidParameter: return "The pad rejected that speed"
            case .operationFailed: return "The pad could not do that now"
            case .controlNotPermitted: return "The pad does not allow control right now"
            }
        }
    }

    /// An indication from the control point: `0x80, request opcode, result`.
    static func parseResponse(_ data: Data) -> (opcode: UInt8, result: ResultCode?)? {
        let bytes = [UInt8](data)
        guard bytes.count >= 3, bytes[0] == 0x80 else { return nil }
        return (bytes[1], ResultCode(rawValue: bytes[2]))
    }

    struct SpeedRange: Equatable {
        var min: Double
        var max: Double
        var step: Double
    }

    /// Supported Speed Range: three little-endian 16-bit values in 0.01 km/h.
    static func parseSpeedRange(_ data: Data) -> SpeedRange? {
        let bytes = [UInt8](data)
        guard bytes.count >= 6 else { return nil }
        func value(_ i: Int) -> Double { Double(Int(bytes[i]) | Int(bytes[i + 1]) << 8) / 100 }
        return SpeedRange(min: value(0), max: value(2), step: value(4))
    }

    /// The speed to ask for after a faster or slower press: one step from the current speed, kept inside
    /// what the pad supports and below the user's own maximum, and snapped to the pad's step.
    static func targetSpeed(current: Double, delta: Double, range: SpeedRange?, userMax: Double) -> Double {
        let low = range?.min ?? 1.0
        let high = min(range?.max ?? 6.0, userMax)
        var speed = current + delta
        if let step = range?.step, step > 0 {
            speed = (speed / step).rounded() * step
        }
        return min(max(speed, low), max(low, high))
    }
}

// MARK: - Shortcuts

/// What a hotkey does.
enum PadAction: String, CaseIterable, Identifiable {
    case toggle, faster, slower

    var id: String { rawValue }
    /// Carbon hotkey id.
    var hotKeyID: UInt32 {
        switch self {
        case .toggle: return 1
        case .faster: return 2
        case .slower: return 3
        }
    }

    var title: String {
        switch self {
        case .toggle: return "Start or stop the belt"
        case .faster: return "Faster"
        case .slower: return "Slower"
        }
    }

    var defaultShortcut: Shortcut {
        let all = UInt32(controlKey | optionKey | cmdKey)
        switch self {
        case .toggle: return Shortcut(keyCode: UInt32(kVK_Space), modifiers: all, label: "Space")
        case .faster: return Shortcut(keyCode: UInt32(kVK_UpArrow), modifiers: all, label: "↑")
        case .slower: return Shortcut(keyCode: UInt32(kVK_DownArrow), modifiers: all, label: "↓")
        }
    }
}

/// A key with Carbon modifier flags (cmdKey, optionKey, controlKey, shiftKey).
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    /// The key as shown, captured when it was recorded so it matches the user's keyboard layout.
    var label: String

    /// A global hotkey without ⌃ ⌥ or ⌘ would swallow ordinary typing.
    var isValid: Bool { modifiers & UInt32(controlKey | optionKey | cmdKey) != 0 && !label.isEmpty }

    var display: String {
        var text = ""
        if modifiers & UInt32(controlKey) != 0 { text += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { text += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { text += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { text += "⌘" }
        return text + label
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        return result
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_ForwardDelete: "⌦",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    /// The shortcut for a key press, or nil when it cannot be a global hotkey.
    static func from(event: NSEvent) -> Shortcut? {
        let label = specialKeys[Int(event.keyCode)] ?? (event.charactersIgnoringModifiers ?? "").uppercased()
        let shortcut = Shortcut(keyCode: UInt32(event.keyCode), modifiers: carbonModifiers(event.modifierFlags), label: label)
        return shortcut.isValid ? shortcut : nil
    }
}

extension Settings {
    private static var shortcutStore: [String: Shortcut] {
        get {
            guard let data = UserDefaults.standard.data(forKey: Key.walkingPadShortcuts),
                  let stored = try? JSONDecoder().decode([String: Shortcut].self, from: data) else { return [:] }
            return stored
        }
        set {
            if newValue.isEmpty { UserDefaults.standard.removeObject(forKey: Key.walkingPadShortcuts) }
            else if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: Key.walkingPadShortcuts) }
        }
    }

    /// The shortcut for an action: the default until changed, nil when the user cleared it.
    static func shortcut(for action: PadAction) -> Shortcut? {
        guard let stored = shortcutStore[action.rawValue] else { return action.defaultShortcut }
        return stored.isValid ? stored : nil
    }

    /// nil clears the shortcut (kept as an invalid entry so the default does not come back).
    static func setShortcut(_ shortcut: Shortcut?, for action: PadAction) {
        var store = shortcutStore
        store[action.rawValue] = shortcut ?? Shortcut(keyCode: 0, modifiers: 0, label: "")
        shortcutStore = store
    }

    static func resetShortcuts() {
        shortcutStore = [:]
    }
}

// MARK: - Global hotkeys

/// Registers system-wide hotkeys through Carbon. They need no Accessibility or Input Monitoring permission.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var handlers: [UInt32: () -> Void] = [:]
    private var installed = false

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            DispatchQueue.main.async { HotKeyCenter.shared.handlers[id.id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// False when another app already owns the combination.
    @discardableResult
    func register(id: UInt32, shortcut: Shortcut, handler: @escaping () -> Void) -> Bool {
        installHandlerIfNeeded()
        unregister(id: id)
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4252_4D44), id: id)     // 'BRMD'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        refs[id] = ref
        handlers[id] = handler
        return true
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
    }
}

/// Keeps the hotkeys in step with the settings: registered while the walking pad is on, re-registered when
/// a shortcut changes, and paused while the settings pane records a new one.
final class WalkingPadHotKeys: ObservableObject {
    static let shared = WalkingPadHotKeys()

    /// Actions whose shortcut another app already uses.
    @Published private(set) var conflicts: Set<PadAction> = []

    private var applied: String?
    private var suspended = false
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(settingsChanged), name: UserDefaults.didChangeNotification, object: nil
        )
        reconcile()
    }

    @objc private func settingsChanged() {
        if Thread.isMainThread { reconcile() } else { DispatchQueue.main.async { self.reconcile() } }
    }

    /// While recording, our own hotkeys must not swallow the keys being pressed.
    func suspend(_ value: Bool) {
        suspended = value
        reconcile()
    }

    private func reconcile() {
        let active = Settings.walkingPadEnabled && !suspended
        let signature = active
            ? PadAction.allCases.map { Settings.shortcut(for: $0)?.display ?? "-" }.joined(separator: "|")
            : "off"
        guard signature != applied else { return }
        applied = signature

        var failed: Set<PadAction> = []
        for action in PadAction.allCases {
            HotKeyCenter.shared.unregister(id: action.hotKeyID)
            guard active, let shortcut = Settings.shortcut(for: action) else { continue }
            let ok = HotKeyCenter.shared.register(id: action.hotKeyID, shortcut: shortcut) {
                WalkingPadMonitor.shared.perform(action)
            }
            if !ok { failed.insert(action) }
        }
        if !suspended, conflicts != failed { conflicts = failed }
    }
}

// MARK: - On-screen readout

/// A small rounded label near the top of the screen that confirms a hotkey and fades away.
final class PadReadout {
    static let shared = PadReadout()

    private var panel: NSPanel?
    private var label: NSTextField?
    private var hideWork: DispatchWorkItem?

    func show(_ text: String) {
        DispatchQueue.main.async { self.present(text) }
    }

    private func present(_ text: String) {
        if panel == nil {
            let label = NSTextField(labelWithString: "")
            label.font = .systemFont(ofSize: 20, weight: .medium)
            label.textColor = .labelColor
            label.alignment = .center
            let effect = NSVisualEffectView()
            effect.material = .hudWindow
            effect.blendingMode = .behindWindow
            effect.state = .active
            effect.wantsLayer = true
            effect.layer?.cornerRadius = 14
            effect.layer?.masksToBounds = true
            effect.addSubview(label)
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            panel.contentView = effect
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .statusBar
            panel.ignoresMouseEvents = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            self.panel = panel
            self.label = label
        }
        guard let panel, let label else { return }
        label.stringValue = text
        label.sizeToFit()
        let size = NSSize(width: label.frame.width + 40, height: label.frame.height + 24)
        label.frame.origin = NSPoint(x: 20, y: 12)
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 40,
                                  width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; self?.panel?.animator().alphaValue = 0 },
                                                 completionHandler: { self?.panel?.orderOut(nil) })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3, execute: work)
    }
}
