import AppKit
import Combine
import CoreBluetooth
import Foundation

/// One Treadmill Data notification from a Fitness Machine Service (FTMS) device.
struct TreadmillReading: Equatable {
    var speedKmh: Double
    var distanceMeters: Int?
    var elapsedSeconds: Int?

    var isWalking: Bool { speedKmh > 0 }
}

/// The Bluetooth SIG Fitness Machine Service, which walking pads and treadmills of many brands speak.
enum FTMS {
    static let service = CBUUID(string: "1826")
    /// Treadmill Data: notifies about once a second with speed, distance and elapsed time.
    static let treadmillData = CBUUID(string: "2ACD")

    /// Decodes a Treadmill Data packet (Bluetooth FTMS 1.0, section 4.9).
    ///
    /// The packet is a 16-bit flags field followed by the fields the flags announce, little-endian, in
    /// a fixed order. Bit 0 is inverted: when it is set the packet is a "more data" continuation that
    /// carries no speed, so there is nothing to read. Returns nil for those and for truncated packets.
    static func parseTreadmillData(_ data: Data) -> TreadmillReading? {
        let bytes = [UInt8](data)
        guard bytes.count >= 4 else { return nil }
        let flags = Int(bytes[0]) | Int(bytes[1]) << 8
        guard flags & 0x0001 == 0 else { return nil }

        var offset = 2
        func take(_ count: Int) -> ArraySlice<UInt8>? {
            guard offset + count <= bytes.count else { return nil }
            defer { offset += count }
            return bytes[offset..<offset + count]
        }
        func number(_ slice: ArraySlice<UInt8>) -> Int {
            slice.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        }

        guard let speed = take(2) else { return nil }
        var reading = TreadmillReading(speedKmh: Double(number(speed)) / 100)

        // Every field the flags announce sits between the ones we read, so each one has to be skipped
        // in order. Sizes in bytes: average speed 2, distance 3, inclination and ramp angle 4,
        // elevation gain 4, instantaneous pace 1, average pace 1, energy 5, heart rate 1, METs 1.
        if flags & 0x0002 != 0 { _ = take(2) }
        if flags & 0x0004 != 0, let distance = take(3) { reading.distanceMeters = number(distance) }
        if flags & 0x0008 != 0 { _ = take(4) }
        if flags & 0x0010 != 0 { _ = take(4) }
        if flags & 0x0020 != 0 { _ = take(1) }
        if flags & 0x0040 != 0 { _ = take(1) }
        if flags & 0x0080 != 0 { _ = take(5) }
        if flags & 0x0100 != 0 { _ = take(1) }
        if flags & 0x0200 != 0 { _ = take(1) }
        if flags & 0x0400 != 0, let elapsed = take(2) { reading.elapsedSeconds = number(elapsed) }
        return reading
    }
}

/// One stretch of walking on the pad, from the first moving reading to the last.
struct WalkingSession: Equatable {
    var start: Date
    var end: Date
    var meters: Double
    /// Time the belt was moving; shorter than `end - start` when the belt paused inside the session.
    var seconds: TimeInterval
}

/// Turns the pad's once-a-second readings into walking sessions.
///
/// A session starts with the first moving reading and ends once the belt has been still, or the pad gone,
/// for longer than `gap`, so a short pause to answer a message stays in one session. Distance is the sum of
/// the growth of the pad's own counter, which survives the pad resetting it between workouts; a pad without
/// a distance counter is integrated from speed instead.
struct WalkingSessionRecorder {
    /// A pause shorter than this stays inside the session.
    static let gap: TimeInterval = 60
    /// Sessions shorter than this are belt tests, not walks.
    static let minimumSeconds: TimeInterval = 30
    /// Longest step credited between two readings, so a stalled app does not invent time.
    static let maxStep: TimeInterval = 5

    private(set) var current: WalkingSession?
    private var lastDistance: Int?
    private var lastWalkingAt: Date?

    /// Feeds one reading (nil: no data). Returns a session that this reading finished, if any.
    mutating func add(_ reading: TreadmillReading?, at now: Date) -> WalkingSession? {
        guard let reading else { return expire(now: now) }
        guard reading.isWalking else {
            lastDistance = reading.distanceMeters      // a new baseline for when the belt starts again
            return expire(now: now)
        }
        var finished: WalkingSession?
        if let current, now.timeIntervalSince(current.end) > Self.gap {
            finished = close(current)
            self.current = nil
        }
        if current == nil {
            // The first reading is the baseline: what the pad counted before it is not ours.
            current = WalkingSession(start: now, end: now, meters: 0, seconds: 0)
            lastDistance = reading.distanceMeters
            lastWalkingAt = now
            return finished
        }
        let step = min(max(0, now.timeIntervalSince(lastWalkingAt ?? now)), Self.maxStep)
        if let distance = reading.distanceMeters, let last = lastDistance {
            current?.meters += Double(distance >= last ? distance - last : distance)   // below: the pad reset
        } else {
            current?.meters += reading.speedKmh / 3.6 * step
        }
        lastDistance = reading.distanceMeters
        current?.seconds += step
        current?.end = now
        lastWalkingAt = now
        return finished
    }

    /// Closes the session if nothing has moved for longer than the gap.
    mutating func expire(now: Date) -> WalkingSession? {
        guard let current, now.timeIntervalSince(current.end) > Self.gap else { return nil }
        self.current = nil
        return close(current)
    }

    /// Closes the session now, for quitting the app or switching the pad off.
    mutating func flush() -> WalkingSession? {
        guard let current else { return nil }
        self.current = nil
        return close(current)
    }

    private func close(_ session: WalkingSession) -> WalkingSession? {
        session.seconds >= Self.minimumSeconds ? session : nil
    }
}

/// What the pad says about the user right now.
enum PadActivity: Equatable {
    /// Not connected: off, out of range, in standby, or the feature is disabled.
    case absent
    /// Connected, belt stopped.
    case onPad
    /// Connected, belt moving.
    case walking
}

/// Connects to one walking pad over Bluetooth LE and reports whether the belt is moving.
///
/// Off by default: the Bluetooth permission prompt appears only when the user turns the feature on.
/// Nothing is connected to until the user has picked a pad, so a neighbour's treadmill is never touched.
/// A pad accepts one connection at a time, so while this is connected the vendor's phone app cannot be.
final class WalkingPadMonitor: NSObject, ObservableObject {
    static let shared = WalkingPadMonitor()

    enum Status: Equatable {
        case off
        case bluetoothOff
        case unauthorized
        case searching
        case waiting
        case connected
    }

    struct Pad: Identifiable, Equatable {
        let id: UUID
        let name: String
    }

    @Published private(set) var status: Status = .off
    @Published private(set) var reading: TreadmillReading?
    @Published private(set) var nearby: [Pad] = []
    /// The pad's supported speeds, once read. Nil until then or for pads that do not report it.
    @Published private(set) var speedRange: FTMS.SpeedRange?
    /// True once the pad's control point was found, so commands can be sent.
    @Published private(set) var canControl = false

    var activity: PadActivity {
        Self.activity(status: status, reading: reading)
    }

    static func activity(status: Status, reading: TreadmillReading?) -> PadActivity {
        guard status == .connected else { return .absent }
        return reading?.isWalking == true ? .walking : .onPad
    }

    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var discovered: [UUID: CBPeripheral] = [:]
    private var recorder = WalkingSessionRecorder()
    private var controlPoint: CBCharacteristic?
    private var hasControl = false
    private var commandQueue: [FTMS.Command] = []
    private var inFlight: FTMS.Command?
    private var commandTimeout: DispatchWorkItem?
    /// The last speed asked for, so two quick presses add up before the pad has reported the first.
    private var requestedSpeed: (kmh: Double, at: Date)?
    /// Called with each finished walking session, for the history.
    var onSession: ((WalkingSession) -> Void)?
    private var appliedEnabled = false
    private var appliedID: String?
    private var started = false

    /// Starts following the settings. Cheap to call again; creates no Bluetooth object while disabled.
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

    // MARK: Settings

    private func reconcile() {
        let enabled = Settings.walkingPadEnabled
        let id = Settings.walkingPadID
        guard enabled != appliedEnabled || id != appliedID else { return }
        appliedEnabled = enabled
        appliedID = id

        guard enabled else {
            shutDown()
            return
        }
        if central == nil {
            central = CBCentralManager(delegate: self, queue: nil)   // asks for permission the first time
        } else {
            begin()
        }
    }

    /// The session in progress, for the Stats pane. Not in the history until it ends.
    var liveSession: WalkingSession? { recorder.current }

    /// Closes a session whose belt has been still for a while. Called from the app's poll.
    func expireSession(now: Date = Date()) {
        if let session = recorder.expire(now: now) { onSession?(session) }
    }

    /// Closes the session in progress, on quit.
    func flushSession() {
        if let session = recorder.flush() { onSession?(session) }
    }

    private func resetControl() {
        commandTimeout?.cancel()
        commandQueue = []
        inFlight = nil
        hasControl = false
        controlPoint = nil
        requestedSpeed = nil
        canControl = false
    }

    private func shutDown() {
        flushSession()
        resetControl()
        speedRange = nil
        central?.stopScan()
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        central = nil
        discovered = [:]
        nearby = []
        reading = nil
        status = .off
    }

    /// Connects to the chosen pad, or searches for pads to choose from.
    private func begin() {
        guard let central, central.state == .poweredOn else { return }
        if let old = peripheral, old.identifier.uuidString != Settings.walkingPadID {
            central.cancelPeripheralConnection(old)
            peripheral = nil
            reading = nil
        }
        if let id = Settings.walkingPadID, let uuid = UUID(uuidString: id) {
            central.stopScan()
            let known = central.retrievePeripherals(withIdentifiers: [uuid]).first ?? discovered[uuid]
            if let known {
                connect(known)
            } else {
                // The system forgot the pad (Bluetooth reset): look for it again by scanning.
                status = .searching
                central.scanForPeripherals(withServices: [FTMS.service])
            }
        } else {
            status = .searching
            central.scanForPeripherals(withServices: [FTMS.service])
        }
    }

    /// A connect request does not time out: it completes whenever the pad wakes up and comes in range.
    private func connect(_ pad: CBPeripheral) {
        peripheral = pad
        pad.delegate = self
        status = pad.state == .connected ? .connected : .waiting
        if pad.state == .disconnected { central?.connect(pad) }
        if pad.state == .connected { pad.discoverServices([FTMS.service]) }
    }

    // MARK: Control

    /// A reminder can offer to start the belt only when the pad is here and takes commands.
    var canSuggestWalk: Bool { status == .connected && canControl && activity != .walking }

    /// Runs a hotkey action. Every outcome is shown on screen, since a key press has no other feedback.
    func perform(_ action: PadAction) {
        guard status == .connected, canControl else {
            PadReadout.shared.show(status == .connected ? "This pad does not accept commands" : "Walking pad not connected")
            return
        }
        switch action {
        case .toggle:
            send([activity == .walking ? .stop : .start])
        case .faster, .slower:
            guard activity == .walking, let speed = reading?.speedKmh else {
                PadReadout.shared.show("Start the belt first")
                return
            }
            let base = requestedSpeed.flatMap { Date().timeIntervalSince($0.at) < 3 ? $0.kmh : nil } ?? speed
            let step = Settings.walkingPadSpeedStep
            let target = FTMS.targetSpeed(current: base, delta: action == .faster ? step : -step,
                                          range: speedRange, userMax: Settings.walkingPadMaxSpeed)
            guard abs(target - base) > 0.001 else {
                PadReadout.shared.show(action == .faster ? "Already at the top speed" : "Already at the lowest speed")
                return
            }
            requestedSpeed = (target, Date())
            send([.setSpeed(kmh: target)])
        }
    }

    private func send(_ commands: [FTMS.Command]) {
        commandQueue.append(contentsOf: commands)
        pumpCommands()
    }

    /// One command at a time: the pad answers each before the next is sent. Control is requested first.
    private func pumpCommands() {
        guard inFlight == nil, let next = commandQueue.first, let peripheral, let controlPoint else { return }
        let command: FTMS.Command
        if !hasControl, next != .requestControl {
            command = .requestControl
        } else {
            command = commandQueue.removeFirst()
        }
        inFlight = command
        peripheral.writeValue(Data(command.bytes), for: controlPoint, type: .withResponse)
        commandTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in self?.failCommand("The pad did not answer") }
        commandTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: timeout)
    }

    private func handleResponse(_ data: Data) {
        guard let response = FTMS.parseResponse(data), let command = inFlight, response.opcode == command.opcode else { return }
        commandTimeout?.cancel()
        guard response.result == .success else {
            if response.result == .controlNotPermitted { hasControl = false }
            failCommand(response.result?.message ?? "The pad refused that")
            return
        }
        inFlight = nil
        switch command {
        case .requestControl: hasControl = true
        case .start: PadReadout.shared.show("Walking pad started")
        case .stop: PadReadout.shared.show("Walking pad stopped"); requestedSpeed = nil
        case .setSpeed(let kmh): PadReadout.shared.show(String(format: "%.1f km/h", kmh))
        }
        pumpCommands()
    }

    private func failCommand(_ message: String) {
        commandTimeout?.cancel()
        commandQueue = []
        inFlight = nil
        requestedSpeed = nil
        PadReadout.shared.show(message)
    }

    /// Chooses a pad from the nearby list.
    func select(_ pad: Pad) {
        Settings.walkingPadID = pad.id.uuidString
        Settings.walkingPadName = pad.name
        // settingsChanged reconnects.
    }

    func forget() {
        Settings.walkingPadID = nil
        Settings.walkingPadName = ""
    }

    var statusText: String {
        switch status {
        case .off: return "Off"
        case .bluetoothOff: return "Bluetooth is off"
        case .unauthorized: return "Bluetooth access is denied"
        case .searching: return "Searching for pads…"
        case .waiting: return "Waiting for the pad. Turn it on or wake it."
        case .connected:
            guard let reading else { return "Connected" }
            return reading.isWalking ? "Walking" : "On the pad, belt stopped"
        }
    }
}

extension WalkingPadMonitor: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            begin()
        case .unauthorized:
            reading = nil
            status = .unauthorized
        default:
            reading = nil
            status = .bluetoothOff
        }
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover found: CBPeripheral,
        advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? found.name ?? "Walking pad"
        discovered[found.identifier] = found
        let pad = Pad(id: found.identifier, name: name)
        if let index = nearby.firstIndex(where: { $0.id == pad.id }) {
            nearby[index] = pad
        } else {
            nearby.append(pad)
            nearby.sort { $0.name < $1.name }
        }
        // Searching again for a chosen pad the system had forgotten.
        if found.identifier.uuidString == Settings.walkingPadID {
            central.stopScan()
            connect(found)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        guard connected.identifier == peripheral?.identifier else { return }
        status = .connected
        connected.discoverServices([FTMS.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) {
        guard failed.identifier == peripheral?.identifier else { return }
        status = .waiting
        central.connect(failed)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral gone: CBPeripheral, error: Error?) {
        guard gone.identifier == peripheral?.identifier else { return }
        reading = nil
        resetControl()
        // Pads drop the link in standby. Ask again: it connects when the pad is back.
        status = .waiting
        central.connect(gone)
    }
}

extension WalkingPadMonitor: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] where service.uuid == FTMS.service {
            peripheral.discoverCharacteristics([FTMS.treadmillData, FTMS.controlPoint, FTMS.speedRange], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case FTMS.treadmillData:
                peripheral.setNotifyValue(true, for: characteristic)
            case FTMS.controlPoint:
                // Answers to commands arrive as indications, so subscribe before writing anything.
                controlPoint = characteristic
                canControl = characteristic.properties.contains(.write)
                peripheral.setNotifyValue(true, for: characteristic)
            case FTMS.speedRange:
                peripheral.readValue(for: characteristic)
            default:
                break
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        switch characteristic.uuid {
        case FTMS.treadmillData:
            guard let parsed = FTMS.parseTreadmillData(data) else { return }
            reading = parsed
            if let session = recorder.add(parsed, at: Date()) { onSession?(session) }
        case FTMS.speedRange:
            speedRange = FTMS.parseSpeedRange(data)
        case FTMS.controlPoint:
            handleResponse(data)
        default:
            break
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if characteristic.uuid == FTMS.controlPoint, let error { failCommand("Could not reach the pad (\(error.localizedDescription))") }
    }
}

/// The menu bar glyph shown while the walking pad reports a moving belt: an SF Symbol walking figure.
enum WalkerGlyph {
    /// Same ink as the heart's level, so the item keeps its weight in the menu bar.
    static let opacity: CGFloat = ScoreHeart.levelOpacity

    /// The figure centered on a square canvas, tinted with `color`. Dynamic colors resolve when the image
    /// is drawn, so it follows the menu bar appearance like the heart does.
    static func canvas(_ size: CGFloat, pointSize: CGFloat, color: NSColor) -> NSImage {
        let symbol = NSImage(systemSymbolName: "figure.walk", accessibilityDescription: "Walking")?
            .withSymbolConfiguration(.init(pointSize: pointSize, weight: .semibold))
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let symbol else { return true }
            let scale = min(rect.width / symbol.size.width, rect.height / symbol.size.height, 1)
            let w = symbol.size.width * scale, h = symbol.size.height * scale
            symbol.draw(in: NSRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h))
            color.withAlphaComponent(opacity).setFill()
            rect.fill(using: .sourceAtop)
            return true
        }
        image.isTemplate = false
        return image
    }
}
