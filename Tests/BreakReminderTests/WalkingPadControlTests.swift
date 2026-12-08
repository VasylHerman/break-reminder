import Carbon.HIToolbox
import XCTest
@testable import BreakReminder

final class WalkingPadControlTests: XCTestCase {
    // MARK: Protocol

    func testCommandBytes() {
        XCTAssertEqual(FTMS.Command.requestControl.bytes, [0x00])
        XCTAssertEqual(FTMS.Command.start.bytes, [0x07])
        XCTAssertEqual(FTMS.Command.stop.bytes, [0x08, 0x01])
        XCTAssertEqual(FTMS.Command.setSpeed(kmh: 2.5).bytes, [0x02, 0xFA, 0x00])      // 250 = 0x00FA
        XCTAssertEqual(FTMS.Command.setSpeed(kmh: 8.0).bytes, [0x02, 0x20, 0x03])      // 800 = 0x0320
        XCTAssertEqual(FTMS.Command.setSpeed(kmh: -1).bytes, [0x02, 0x00, 0x00])       // never negative
        XCTAssertEqual(FTMS.Command.setSpeed(kmh: 3.0).opcode, 0x02)
    }

    func testResponseParsing() throws {
        let ok = try XCTUnwrap(FTMS.parseResponse(Data([0x80, 0x07, 0x01])))
        XCTAssertEqual(ok.opcode, 0x07)
        XCTAssertEqual(ok.result, .success)
        let refused = try XCTUnwrap(FTMS.parseResponse(Data([0x80, 0x02, 0x05])))
        XCTAssertEqual(refused.result, .controlNotPermitted)
        XCTAssertNil(FTMS.parseResponse(Data([0x80, 0x02])))              // truncated
        XCTAssertNil(FTMS.parseResponse(Data([0x00, 0x02, 0x01])))        // not a response
        XCTAssertNil(try XCTUnwrap(FTMS.parseResponse(Data([0x80, 0x02, 0x7f]))).result)   // unknown code
    }

    func testSpeedRangeFromTheCapturedPad() throws {
        // Captured from the Tecofit CP-6380: 1.00 to 8.00 km/h in steps of 0.10.
        let range = try XCTUnwrap(FTMS.parseSpeedRange(Data([0x64, 0x00, 0x20, 0x03, 0x0a, 0x00])))
        XCTAssertEqual(range, FTMS.SpeedRange(min: 1.0, max: 8.0, step: 0.1))
        XCTAssertNil(FTMS.parseSpeedRange(Data([0x64, 0x00])))
    }

    func testTargetSpeedStaysInsideTheLimits() {
        let range = FTMS.SpeedRange(min: 1.0, max: 8.0, step: 0.1)
        XCTAssertEqual(FTMS.targetSpeed(current: 2.0, delta: 0.5, range: range, userMax: 6), 2.5, accuracy: 0.001)
        XCTAssertEqual(FTMS.targetSpeed(current: 5.8, delta: 0.5, range: range, userMax: 6), 6.0, accuracy: 0.001)   // user cap
        XCTAssertEqual(FTMS.targetSpeed(current: 7.9, delta: 0.5, range: range, userMax: 8), 8.0, accuracy: 0.001)   // pad cap
        XCTAssertEqual(FTMS.targetSpeed(current: 1.2, delta: -0.5, range: range, userMax: 6), 1.0, accuracy: 0.001)  // pad minimum
        XCTAssertEqual(FTMS.targetSpeed(current: 2.04, delta: 0.5, range: range, userMax: 6), 2.5, accuracy: 0.001)  // snaps to the step
        // Without a reported range the defaults are cautious.
        XCTAssertEqual(FTMS.targetSpeed(current: 5.8, delta: 1, range: nil, userMax: 8), 6.0, accuracy: 0.001)
    }

    // MARK: Shortcuts

    func testShortcutNeedsAModifier() {
        let all = UInt32(controlKey | optionKey | cmdKey)
        XCTAssertTrue(Shortcut(keyCode: 49, modifiers: all, label: "Space").isValid)
        XCTAssertTrue(Shortcut(keyCode: 0, modifiers: UInt32(cmdKey), label: "A").isValid)
        XCTAssertFalse(Shortcut(keyCode: 0, modifiers: UInt32(shiftKey), label: "A").isValid)   // shift alone types letters
        XCTAssertFalse(Shortcut(keyCode: 0, modifiers: 0, label: "A").isValid)
        XCTAssertFalse(Shortcut(keyCode: 0, modifiers: all, label: "").isValid)
    }

    func testShortcutDisplayAndModifierConversion() {
        let shortcut = PadAction.faster.defaultShortcut
        XCTAssertEqual(shortcut.display, "⌃⌥⌘↑")
        XCTAssertEqual(Shortcut(keyCode: 0, modifiers: UInt32(shiftKey | cmdKey), label: "K").display, "⇧⌘K")
        XCTAssertEqual(Shortcut.carbonModifiers([.control, .option, .command]), UInt32(controlKey | optionKey | cmdKey))
        XCTAssertEqual(Shortcut.carbonModifiers([.shift]), UInt32(shiftKey))
    }

    func testDefaultsAreDistinct() {
        let shortcuts = PadAction.allCases.map(\.defaultShortcut)
        XCTAssertEqual(Set(shortcuts.map { "\($0.keyCode)|\($0.modifiers)" }).count, shortcuts.count)
        XCTAssertEqual(Set(PadAction.allCases.map(\.hotKeyID)).count, PadAction.allCases.count)
    }

    func testShortcutSettingsKeepChangesAndClears() {
        let key = Settings.Key.walkingPadShortcuts
        let before = UserDefaults.standard.object(forKey: key)
        defer {
            if let before { UserDefaults.standard.set(before, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        }
        Settings.resetShortcuts()
        XCTAssertEqual(Settings.shortcut(for: .toggle), PadAction.toggle.defaultShortcut)

        let custom = Shortcut(keyCode: 35, modifiers: UInt32(controlKey | cmdKey), label: "P")
        Settings.setShortcut(custom, for: .toggle)
        XCTAssertEqual(Settings.shortcut(for: .toggle), custom)
        XCTAssertEqual(Settings.shortcut(for: .faster), PadAction.faster.defaultShortcut)    // others unchanged

        Settings.setShortcut(nil, for: .faster)
        XCTAssertNil(Settings.shortcut(for: .faster))                                         // cleared stays cleared
        Settings.resetShortcuts()
        XCTAssertEqual(Settings.shortcut(for: .faster), PadAction.faster.defaultShortcut)
    }

    func testSpeedSettingsAreClamped() {
        let keys = [Settings.Key.walkingPadMaxSpeed, Settings.Key.walkingPadSpeedStep]
        let before = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, before) {
                if let value { UserDefaults.standard.set(value, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
            }
        }
        Settings.walkingPadMaxSpeed = 20
        XCTAssertEqual(Settings.walkingPadMaxSpeed, 8)
        Settings.walkingPadSpeedStep = 0
        XCTAssertEqual(Settings.walkingPadSpeedStep, 0.1)
    }
}
