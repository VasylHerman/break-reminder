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

    private func shutDown() {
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
        // Pads drop the link in standby. Ask again: it connects when the pad is back.
        status = .waiting
        central.connect(gone)
    }
}

extension WalkingPadMonitor: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for service in peripheral.services ?? [] where service.uuid == FTMS.service {
            peripheral.discoverCharacteristics([FTMS.treadmillData], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for characteristic in service.characteristics ?? [] where characteristic.uuid == FTMS.treadmillData {
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == FTMS.treadmillData, let data = characteristic.value,
              let parsed = FTMS.parseTreadmillData(data) else { return }
        reading = parsed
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
