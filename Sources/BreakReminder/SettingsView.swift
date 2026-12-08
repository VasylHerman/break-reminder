import AppKit
import ServiceManagement
import Carbon.HIToolbox
import SwiftUI

/// Panes of the Settings window. Values are bound straight to UserDefaults through @AppStorage,
/// using the same keys as `Settings`, so the rest of the app sees changes immediately.

/// A form row with the label on the left, the value right-aligned, and a stepper after it.
struct StepperRow: View {
    let label: String
    let value: String
    @Binding var number: Int
    let range: ClosedRange<Int>
    var step = 1

    var body: some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(.secondary).monospacedDigit()
            Stepper("", value: $number, in: range, step: step).labelsHidden()
        }
    }
}

struct GeneralSettingsView: View {
    @AppStorage(Settings.Key.workLimit) private var workLimit = 25
    @AppStorage(Settings.Key.restThreshold) private var restThreshold = 5
    @AppStorage(Settings.Key.warnBefore) private var warnBefore = 5
    @AppStorage(Settings.Key.carryOverRest) private var carryOverRest = false
    @AppStorage(Settings.Key.checkForUpdates) private var checkForUpdates = true
    @AppStorage(Settings.Key.autoInstallUpdates) private var autoInstallUpdates = true
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var launchAtLoginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { enabled in setLaunchAtLogin(enabled) }
                    .onAppear { launchAtLogin = LoginItem.isEnabled }
                Text("To also restart the app after a crash, run it as a Homebrew service instead: "
                     + "brew services start break-reminder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let launchAtLoginError {
                    Text(launchAtLoginError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Updates") {
                Toggle("Check for updates daily", isOn: $checkForUpdates)
                Toggle("Install updates automatically while resting", isOn: $autoInstallUpdates)
                    .disabled(!checkForUpdates || !Updater.canInstallAutomatically)
                Text(Updater.installedWithHomebrew
                     ? "Updates install through Homebrew in seconds and the app restarts in the same state. Installed: \(Updater.currentVersion). \(lastCheckText)"
                     : "This copy was not installed with Homebrew, so updates open the release page instead. Installed: \(Updater.currentVersion). \(lastCheckText)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Timer") {
                StepperRow(label: "Work limit", value: "\(workLimit) min", number: $workLimit, range: 5...240, step: 5)
                StepperRow(label: "Rest counts after idle", value: "\(restThreshold) min", number: $restThreshold, range: 1...60)
                StepperRow(label: "Warn before limit",
                           value: warnBefore == 0 ? "Off" : "\(min(warnBefore, max(0, workLimit - 1))) min",
                           number: $warnBefore, range: 0...max(0, workLimit - 1))
                Toggle("Carry unfinished rest into the next block", isOn: $carryOverRest)
                Text("The counter turns orange when the warning starts and red once the limit is reached. "
                     + "Rest begins after the keyboard, mouse and trackpad have been idle for the rest threshold. "
                     + "The arc unwinds as you rest; with carry-over on, a longer block needs a longer rest "
                     + "and whatever was not recovered starts the next block.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var lastCheckText: String {
        guard let date = Settings.lastUpdateCheck else { return "Not checked yet." }
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return "Last checked \(f.string(from: date))."
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        // Setting the toggle back after a failure fires this again; nothing to do when it already matches.
        guard enabled != LoginItem.isEnabled else { return }
        do {
            try LoginItem.set(enabled: enabled)
            launchAtLoginError = nil
        } catch {
            launchAtLoginError = "Could not change login item: \(error.localizedDescription)"
            launchAtLogin = LoginItem.isEnabled
        }
    }
}

struct AppearanceSettingsView: View {
    @AppStorage(Settings.Key.workLimit) private var workLimit = 25
    @AppStorage(Settings.Key.warnBefore) private var warnBefore = 5
    @AppStorage(Settings.Key.theme) private var theme = Theme.quiet.rawValue
    @AppStorage(Settings.Key.outlineStyle) private var outlineStyle = OutlineStyle.spentFromBottom.rawValue
    @AppStorage(Settings.Key.counterStyle) private var counterStyle = CounterStyle.heart.rawValue
    @AppStorage(Settings.Key.showScore) private var showScore = false
    @AppStorage(Settings.Key.heartLevelStyle) private var heartLevelStyle = HeartLevelStyle.rises.rawValue
    @AppStorage(Settings.Key.warnBlink) private var warnBlink = true
    @AppStorage(Settings.Key.outlineSpan) private var outlineSpan = 50
    @AppStorage(Settings.Key.beatNormal) private var beatNormal = 10
    @AppStorage(Settings.Key.beatWarning) private var beatWarning = 40
    @AppStorage(Settings.Key.beatOver) private var beatOver = 80
    @AppStorage(Settings.Key.beatWhileWorking) private var beatWhileWorking = true
    @AppStorage(Settings.Key.beatBody) private var beatBody = true
    @AppStorage(Settings.Key.beatLevel) private var beatLevel = false
    @AppStorage(Settings.Key.beatArc) private var beatArc = false
    @State private var advancedExpanded = false

    private var currentCounter: CounterStyle { CounterStyle(rawValue: counterStyle) ?? .number }

    private var currentTheme: Theme { Theme(rawValue: theme) ?? .quiet }
    private var currentStyle: OutlineStyle { OutlineStyle(stored: outlineStyle) }

    var body: some View {
        Form {
            Section {
                MenuBarPreview(
                    theme: currentTheme,
                    style: currentStyle,
                    counterStyle: currentCounter,
                    span: Double(outlineSpan) / 100,
                    score: showScore || currentCounter == .heart ? previewScore : nil,
                    blink: warnBlink,
                    workLimit: workLimit,
                    warnBefore: warnBefore
                )
                .id(heartLevelStyle)     // choosing a style restarts the preview, so it begins with that style
            }
            Section("Theme") {
                Picker("Theme", selection: $theme) {
                    ForEach(Theme.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(currentTheme.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Menu bar item") {
                Picker("Show as", selection: $counterStyle) {
                    ForEach(CounterStyle.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Outline shows", selection: outlineMode) {
                    ForEach(OutlineStyle.Mode.allCases) { Text($0.label).tag($0) }
                }
                if currentCounter != .heart {
                    Toggle("Weekly score heart beside it", isOn: $showScore)
                }
                if currentCounter == .heart || showScore {
                    Picker("Heart level", selection: $heartLevelStyle) {
                        ForEach(HeartLevelStyle.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    Text(HeartLevelStyle(rawValue: heartLevelStyle) == .fades
                         ? "The whole heart is filled; it is dark at a full score and fades to gray as the score drops."
                         : "The level rises with the score, like the battery icon.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                DisclosureGroup("Advanced", isExpanded: $advancedExpanded) {
                    Picker("Direction", selection: outlineDirection) {
                        ForEach(OutlineStyle.Direction.allCases) { Text($0.label).tag($0) }
                    }
                    .disabled(currentStyle.mode == .off)
                    StepperRow(label: "A whole block covers", value: "\(outlineSpan)% of the outline",
                               number: $outlineSpan, range: 10...100, step: 5)
                        .disabled(currentStyle.mode == .off)
                    Toggle("Heartbeat", isOn: $warnBlink)
                    StepperRow(label: "Normal rate", value: "\(beatNormal) bpm", number: $beatNormal, range: 5...200, step: 5)
                        .disabled(!warnBlink)
                    StepperRow(label: "Warning rate", value: "\(beatWarning) bpm", number: $beatWarning, range: 5...200, step: 5)
                        .disabled(!warnBlink || warnBefore == 0)
                    StepperRow(label: "Over the limit", value: "\(beatOver) bpm", number: $beatOver, range: 5...200, step: 5)
                        .disabled(!warnBlink)
                    Toggle("Beat while working, not only in the warning", isOn: $beatWhileWorking)
                        .disabled(!warnBlink)
                    if currentCounter == .heart {
                        HStack {
                            Text("Beats")
                            Spacer()
                            Toggle("Body", isOn: $beatBody)
                            Toggle("Level", isOn: $beatLevel)
                            Toggle("Arc", isOn: $beatArc)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(!warnBlink)
                    }
                    Text("A lub-dub. In the warning the rate climbs from the normal rate to the warning rate as the "
                         + "limit nears, then holds at the over rate. With Reduce Motion on it steps instead of fading.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var caption: String {
        switch currentCounter {
        case .heart:
            return "A gauge of this week's on-time share, like the battery icon, with the arc showing the block. "
                + "No colors: the blink carries the warning. The arc is gone while you rest."
        case .hidden:
            return "A dot in the state color, with the outline as a ring around it. The exact time is in the menu and the tooltip."
        default:
            return showScore
                ? "The heart beside the minutes fills with this week's on-time share, shown once a break has been due."
                : "The outline wraps the minutes and turns red once the limit is reached."
        }
    }

    /// This week's real score when there is one, otherwise a sample so the heart is visible.
    private var previewScore: Double {
        Stats.summary(period: .week, history: History.shared, live: nil, blockStart: nil).adherence ?? 0.75
    }

    private var outlineMode: Binding<OutlineStyle.Mode> {
        Binding(
            get: { currentStyle.mode },
            set: { mode in
                let direction = currentStyle == .off ? .clockwise : currentStyle.direction
                outlineStyle = OutlineStyle.make(mode: mode, direction: direction).rawValue
            }
        )
    }

    private var outlineDirection: Binding<OutlineStyle.Direction> {
        Binding(
            get: { currentStyle.direction },
            set: { outlineStyle = OutlineStyle.make(mode: currentStyle.mode, direction: $0).rawValue }
        )
    }
}

struct ReminderSettingsView: View {
    @AppStorage(Settings.Key.remindEvery) private var remindEvery = 10
    @AppStorage(Settings.Key.sound) private var sound = Settings.defaultSound
    @AppStorage(Settings.Key.recoveredSound) private var recoveredSound = Settings.defaultRecoveredSound
    @AppStorage(Settings.Key.workLimit) private var workLimit = 25
    @AppStorage(Settings.Key.reminderTitle) private var title = ""
    @AppStorage(Settings.Key.activityWhy) private var activityWhy = true
    @State private var categories = Settings.activityCategories
    @State private var example: (title: String, body: String)?
    @AppStorage(Settings.Key.firmnessMode) private var firmnessMode = FirmnessMode.automatic.rawValue
    @AppStorage(Settings.Key.autoFirmness) private var autoFirmness = Firmness.normal.rawValue
    @State private var testSent = false

    private var currentMode: FirmnessMode { FirmnessMode(rawValue: firmnessMode) ?? .automatic }
    private var currentLevel: Firmness { currentMode.fixed ?? Firmness(rawValue: autoFirmness) ?? .normal }

    var body: some View {
        Form {
            Section("Firmness") {
                Picker("Firmness", selection: $firmnessMode) {
                    Text(FirmnessMode.automatic.label).tag(FirmnessMode.automatic.rawValue)
                    Divider()
                    ForEach(Firmness.allCases) { Text($0.label).tag($0.rawValue) }
                }
                HStack(alignment: .firstTextBaseline) {
                    Text(currentMode == .automatic ? "Now: \(currentLevel.label)" : currentLevel.label)
                    Text(currentLevel.summary)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if currentMode == .automatic {
                    Text("Automatic earns calm: 90% on time over the last 7 days means Gentle, 40 to 89 Normal, "
                         + "15 to 39 Firm. Below 15 the app steps down to Gentle and asks once whether to change "
                         + "the limit or pause. Re-evaluated daily once 5 breaks were due.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Reminder") {
                StepperRow(label: "Repeat while over the limit every", value: "\(remindEvery) min",
                           number: $remindEvery, range: 1...120)
                    .disabled(currentLevel == .gentle)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Prefix, optional")
                    TextField("", text: $title, prompt: Text("For example Break, Pause, or ♥"))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Activities")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), alignment: .leading, spacing: 4) {
                        ForEach(BreakActivities.Category.allCases) { category in
                            Toggle(category.label, isOn: Binding(
                                get: { categories.contains(category) },
                                set: { on in
                                    if on { categories.insert(category) } else { categories.remove(category) }
                                    Settings.activityCategories = categories
                                }
                            ))
                            .toggleStyle(.checkbox)
                        }
                    }
                    Toggle("Add the reason why it helps", isOn: $activityWhy)
                    Text("One activity per reminder, never the same as the last two. Outdoor ones only in daylight, coffee not after 16:00, "
                         + "Dance only while music plays. Repeats keep the activity and shorten the text.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let example {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(example.title).font(.callout.weight(.semibold))
                        Text(example.body).font(.callout).foregroundStyle(.secondary)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
                }
                Picker("Sound", selection: $sound) {
                    Text("Off").tag("")
                    Divider()
                    ForEach(Settings.availableSounds, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .onChange(of: sound) { name in preview(name) }
                Picker("When the rest is complete", selection: $recoveredSound) {
                    Text("Silent").tag("")
                    Divider()
                    ForEach(Settings.availableSounds, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .onChange(of: recoveredSound) { name in preview(name) }
                Text("A quiet chime once you have rested enough to go back. It plays only while you are away, "
                     + "never during a call or while reminders are paused.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Restore Default Text") {
                        title = ""
                        categories = Set(BreakActivities.Category.allCases)
                        Settings.activityCategories = categories
                    }
                    .controlSize(.small)
                    Spacer()
                    Button(testSent ? "Sent" : "Send Test Notification") {
                        example = Notifier.reminderText(minutes: workLimit, repeated: false)
                        if let example { Notifier.shared.send(title: example.title, body: example.body, sound: Settings.notificationSound) }
                        testSent = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { testSent = false }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        // "Reset All Settings" and the menu change these behind the pane's back.
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            let stored = Settings.activityCategories
            if stored != categories { categories = stored }
        }
    }

    private func preview(_ name: String) {
        guard !name.isEmpty else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }
}

struct SmartPauseSettingsView: View {
    @AppStorage(Settings.Key.smartPauseEnabled) private var enabled = true
    @AppStorage(Settings.Key.smartPauseCall) private var pauseCall = true
    @AppStorage(Settings.Key.smartPauseScreenShare) private var pauseShare = true
    @AppStorage(Settings.Key.smartPauseFullscreen) private var pauseFullscreen = false
    @AppStorage(Settings.Key.smartPauseGrace) private var grace = 0
    @State private var detected = SmartPause.detectAll()

    private let refresh = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Smart Pause").font(.headline)
                        Text("Hold reminders, sound and blink when a notification would get in the way. "
                             + "The counter and outline keep going.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
            Section("Hold reminders while") {
                TriggerRow(title: "Camera or microphone in use", detail: "Zoom, Meet, Teams, FaceTime, huddles.",
                           isOn: $pauseCall, detected: detected.call)
                TriggerRow(title: "Screen sharing or recording", detail: "Zoom share and macOS screen recording.",
                           isOn: $pauseShare, detected: detected.screenShare)
                TriggerRow(title: "Fullscreen app in front", detail: "Video, games, presentations. Also a fullscreen editor, so off by default.",
                           isOn: $pauseFullscreen, detected: detected.fullscreen)
            }
            .disabled(!enabled)
            Section {
                Text("Focus modes are not listed because macOS only reveals them to apps with Full Disk Access. "
                     + "Banners are already silenced by Focus itself.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("After a pause ends") {
                StepperRow(label: "Wait before the held reminder", value: grace == 0 ? "Right away" : "\(grace) min",
                           number: $grace, range: 0...15)
                Text("A break that came due during the pause is delivered when the pause ends, as \"Call over · …\", "
                     + "after this wait, unless a rest has started by then. It comes even at Gentle and whatever the "
                     + "repeat interval, because it is the block's own reminder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .disabled(!enabled)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .onReceive(refresh) { _ in if SettingsWindowController.isOpen { detected = SmartPause.detectAll() } }
    }
}

/// A trigger toggle with a live "detected now" indicator, so the feature can be verified rather than trusted.
private struct TriggerRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    let detected: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if detected {
                    Label("Now", systemImage: "circle.fill")
                        .font(.caption2)
                        .foregroundStyle(.green)
                        .labelStyle(.titleAndIcon)
                }
            }
        }
    }
}

/// Reports the natural height of a view, so a pane can size itself to its content.
private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private extension View {
    /// The pane takes the height of its content, up to what fits on the screen, and scrolls beyond that.
    /// The other panes are short enough to turn scrolling off; this one grows with the shortcuts section.
    func scrollsWhenTall() -> some View { modifier(ScrollsWhenTall()) }
}

private struct ScrollsWhenTall: ViewModifier {
    @State private var contentHeight: CGFloat = 0

    /// The window adds a title bar and the tab toolbar to the pane, and the menu bar and Dock take room too.
    private var maxHeight: CGFloat {
        (NSScreen.main?.visibleFrame.height ?? 800) - 260
    }

    func body(content: Content) -> some View {
        ScrollView {
            content
                .background(GeometryReader { Color.clear.preference(key: ContentHeightKey.self, value: $0.size.height) })
        }
        .onPreferenceChange(ContentHeightKey.self) { contentHeight = $0 }
        .frame(height: min(max(contentHeight, 120), maxHeight))
    }
}

struct WalkingPadSettingsView: View {
    @AppStorage(Settings.Key.walkingPadEnabled) private var enabled = false
    @AppStorage(Settings.Key.walkingPadID) private var padID = ""
    @AppStorage(Settings.Key.walkingPadName) private var padName = ""
    @AppStorage(Settings.Key.walkingLimitFactor) private var limitFactor = 2.0
    @AppStorage(Settings.Key.workLimit) private var workLimit = 25
    @AppStorage(Settings.Key.walkingPadSpeedStep) private var speedStep = 0.5
    @AppStorage(Settings.Key.walkingPadMaxSpeed) private var maxSpeed = 6.0
    @ObservedObject private var pad = WalkingPadMonitor.shared

    /// "Walking · 1.0 km/h · 83 m · 4:58": the live readings on one line.
    private var statusLine: String {
        var parts = [pad.statusText]
        if pad.status == .connected, let reading = pad.reading {
            if reading.isWalking { parts.append(String(format: "%.1f km/h", reading.speedKmh)) }
            if let meters = reading.distanceMeters {
                parts.append(meters >= 1000 ? String(format: "%.2f km", Double(meters) / 1000) : "\(meters) m")
            }
            if let seconds = reading.elapsedSeconds { parts.append(String(format: "%d:%02d", seconds / 60, seconds % 60)) }
        }
        return parts.joined(separator: " · ")
    }

    private func limitLabel(_ factor: Double) -> String {
        let minutes = Int((Double(workLimit) * factor).rounded())
        return factor <= 1 ? "Same as sitting" : "\(Settings.walkingFactorText(factor)) longer · \(minutes) min"
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Walking pad").font(.headline)
                        Text("Follow the belt over Bluetooth. A pad allows one connection, so its phone app "
                             + "cannot connect while this is on.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
            }
            if enabled {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(padID.isEmpty ? "No pad chosen" : (padName.isEmpty ? "Walking pad" : padName))
                                .font(.body.weight(.medium))
                            Text(statusLine)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        Spacer()
                        if pad.status == .connected {
                            Image(systemName: "circle.fill").font(.caption2).foregroundStyle(.green)
                        }
                        if !padID.isEmpty {
                            Button("Change pad") { pad.forget() }
                                .help("Forget this pad and pick another from the list")
                        }
                    }
                    if pad.status == .unauthorized {
                        Button("Open Bluetooth Privacy Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    if padID.isEmpty {
                        if pad.nearby.isEmpty {
                            Text("Turn the pad on and wake it. Nothing found yet.").foregroundStyle(.secondary)
                        } else {
                            ForEach(pad.nearby) { found in
                                LabeledContent(found.name) {
                                    Button("Use this pad") { pad.select(found) }
                                }
                            }
                        }
                    }
                }
                Section {
                    Picker("Work limit while walking", selection: $limitFactor) {
                        ForEach([1.0, 1.5, 2.0, 3.0, 4.0], id: \.self) { Text(limitLabel($0)).tag($0) }
                    }
                    .help("Walking time counts at 1/factor in the counter and the arc. Sitting counts in full.")
                }
                Section {
                    ForEach(PadAction.allCases) { ShortcutRow(action: $0) }
                    LabeledContent("Speed keys") {
                        HStack(spacing: 8) {
                            Picker("Step", selection: $speedStep) {
                                Text("±0.1 km/h").tag(0.1)
                                Text("±0.5 km/h").tag(0.5)
                                Text("±1 km/h").tag(1.0)
                            }
                            Picker("Top speed", selection: $maxSpeed) {
                                ForEach([3.0, 4.0, 5.0, 6.0, 7.0, 8.0], id: \.self) { Text("max \(Int($0)) km/h").tag($0) }
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    if pad.status == .connected, !pad.canControl {
                        Text("This pad does not accept commands, so the shortcuts cannot control it.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                } header: {
                    HStack {
                        Text("Shortcuts")
                        Spacer()
                        Button("Restore Defaults") { Settings.resetShortcuts() }
                            .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .scrollsWhenTall()
    }
}

/// One shortcut: shows the keys and records new ones. While recording, the app's own hotkeys are paused so
/// they do not swallow the keys being pressed.
private struct ShortcutRow: View {
    let action: PadAction
    // Only here to redraw when the stored shortcuts change.
    @AppStorage(Settings.Key.walkingPadShortcuts) private var stored = Data()
    @ObservedObject private var hotKeys = WalkingPadHotKeys.shared
    @State private var recording = false
    @State private var monitor: Any?
    @State private var message: String?

    var body: some View {
        let shortcut = Settings.shortcut(for: action)
        LabeledContent(action.title) {
            VStack(alignment: .trailing, spacing: 2) {
                Button(recording ? "Press keys…" : (shortcut?.display ?? "None")) {
                    recording ? stop() : start()
                }
                .monospacedDigit()
                .foregroundStyle(recording ? Color.accentColor : Color.primary)
                if let message {
                    Text(message).font(.caption2).foregroundStyle(.orange)
                } else if hotKeys.conflicts.contains(action) {
                    Text("Another app uses these keys").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .onDisappear { if recording { stop() } }
    }

    private func start() {
        recording = true
        message = nil
        WalkingPadHotKeys.shared.suspend(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let noModifiers = event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
            if Int(event.keyCode) == kVK_Escape { stop(); return nil }
            if noModifiers, [kVK_Delete, kVK_ForwardDelete].contains(Int(event.keyCode)) {
                Settings.setShortcut(nil, for: action)
                stop()
                return nil
            }
            guard let new = Shortcut.from(event: event) else {
                message = "Include ⌃, ⌥ or ⌘"
                NSSound.beep()
                return nil
            }
            if let clash = PadAction.allCases.first(where: { $0 != action && Settings.shortcut(for: $0) == new }) {
                message = "Already used for \"\(clash.title)\""
                NSSound.beep()
                return nil
            }
            Settings.setShortcut(new, for: action)
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        WalkingPadHotKeys.shared.suspend(false)
    }
}

struct AboutView: View {
    @State private var copied = false
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            VStack(spacing: 4) {
                Text("Break Reminder").font(.title2).bold()
                Text("\(Feedback.versionString) · \(Feedback.installMethod)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text("Counts how long you have been working from keyboard, mouse and trackpad activity "
                 + "and reminds you to take a break. No keystrokes are recorded.")
                .font(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 360)

            HStack(spacing: 12) {
                Button("Request a Feature…") { Feedback.requestFeature() }
                Button("Report a Bug…") { Feedback.reportBug() }
            }
            HStack(spacing: 12) {
                Button("Release Notes") { Feedback.openReleaseNotes() }
                Button("Project on GitHub") { Feedback.openRepository() }
            }
            Button(copied ? "Copied" : "Copy Homebrew Install Command") {
                Feedback.copyInstallCommand()
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
            }
            .font(.callout)
            Text("MIT License").font(.caption).foregroundStyle(.tertiary)

            Button("Reset All Settings…", role: .destructive) { confirmReset = true }
                .controlSize(.small)
                .padding(.top, 8)
                .confirmationDialog(
                    "Reset all settings to their defaults?",
                    isPresented: $confirmReset,
                    titleVisibility: .visible
                ) {
                    Button("Reset All Settings", role: .destructive) { Settings.resetAll() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Timer values, appearance, reminder text and sound go back to their defaults. "
                         + "The current work block and history are kept. This cannot be undone.")
                }
        }
        .padding(24)
    }
}
