import AppKit
import Combine

private enum SessionMode: String {
    case focus = "Focus"
    case shortBreak = "Break"
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!
    private var statusMenu: NSMenu!
    private var toggleOverlayMenuItem: NSMenuItem!
    private var stopAlarmMenuItem: NSMenuItem!
    private var endSessionMenuItem: NSMenuItem!
    private var problemMenuItem: NSMenuItem!
    private var panel: NSPanel!
    private var overlayView: OverlayView!
    private var tickTimer: Timer?
    private var alarmTimer: Timer?
    private var idleReminderTimer: Timer?
    /// Keeps App Nap from stalling the timer while the overlay is hidden.
    private var activity: NSObjectProtocol?
    private var isAlarmRinging = false
    /// A break has ended and the next focus hasn't started; outlasts the alarm.
    private var isBreakOver = false
    private var isPromptVisible = false
    private var isOverlayVisible = true
    private let alarmSound = NSSound(named: NSSound.Name("Glass"))
    private let windows = WindowPresenter()
    private var idleReminderMinutes = Prefs.idleReminderMinutes
    private var idleReminderEnabled = Prefs.idleReminderEnabled
    /// No idle reminders before this system uptime, because you wrote down why.
    private var quietUntil: TimeInterval = 0
    private var problemObserver: AnyCancellable?
    private var obsExportWasEnabled = ObsExport.shared.isEnabled

    private var currentTask: String {
        get {
            let saved = defaults.string(forKey: "currentTask") ?? "What are you working on?"
            return saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "What are you working on?" : saved
        }
        set { defaults.set(newValue, forKey: "currentTask") }
    }

    private var hasCurrentTask: Bool {
        guard let saved = defaults.string(forKey: "currentTask") else { return false }
        return !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What the journal and calendar call the task.
    private var taskName: String { hasCurrentTask ? currentTask : "No task" }

    private var mode: SessionMode = .focus
    private var clock = SessionClock(minutes: Prefs.focusMinutes)
    private var isRunning: Bool { clock.isRunning }

    /// The length a fresh session of the current kind gets.
    private var fullMinutes: Int { mode == .focus ? Prefs.focusMinutes : Prefs.breakMinutes }

    /// A focus counts as "in progress" once it has started, even while paused.
    private var isFocusInProgress: Bool { mode == .focus && clock.hasStarted }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        buildMainMenu()
        buildStatusMenu()
        buildOverlay()
        updateUI()
        showOverlay()
        NotificationCenter.default.addObserver(
            self, selector: #selector(preferencesChanged), name: UserDefaults.didChangeNotification, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil
        )
        // Sent just before the change, so look once it has landed.
        problemObserver = Publishers.Merge3(
            Journal.shared.objectWillChange, CalendarSync.shared.objectWillChange, ObsExport.shared.$problem.map { _ in }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.updateUI() }

        if !defaults.bool(forKey: PrefKey.hasCompletedSetup) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.showSetup()
            }
        } else {
            resetIdleReminderCountdown()
            if !hasCurrentTask {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    self?.setCurrentTask()
                }
            }
        }
    }

    @objc private func preferencesChanged() {
        if ObsExport.shared.isEnabled != obsExportWasEnabled {
            obsExportWasEnabled = ObsExport.shared.isEnabled
            if !obsExportWasEnabled { ObsExport.shared.clear() }
        }
        refreshUnstartedSession()
        // Any preference lands here, so only restart the countdown when the reminder itself changed.
        if (idleReminderMinutes, idleReminderEnabled) != (Prefs.idleReminderMinutes, Prefs.idleReminderEnabled) {
            idleReminderMinutes = Prefs.idleReminderMinutes
            idleReminderEnabled = Prefs.idleReminderEnabled
            resetIdleReminderCountdown()
        }
        updateUI()
    }

    /// Picks up new lengths from Settings, but never yanks time out from under a session in progress.
    private func refreshUnstartedSession() {
        if !clock.hasStarted { clock = SessionClock(minutes: fullMinutes) }
    }

    /// Opening the app again always brings the overlay back, even if the menu bar icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showOverlay()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlayView.finishEditing()
        if isFocusInProgress {
            clock.pause()
            Journal.shared.append(JournalEntry(kind: .quitDuringFocus, task: taskName, minutes: clock.elapsedMinutes))
        }
        if ObsExport.shared.isEnabled { ObsExport.shared.clear() }
    }

    /// Never on screen for a menu bar app, but it's what makes ⌘C, ⌘V, ⌘A, ⌘Z and ⌘W work.
    private func buildMainMenu() {
        let app = NSMenu()
        app.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Quit Pomodoro Overlay", action: #selector(quit), keyEquivalent: "q").target = self

        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Journal", action: #selector(showJournal), keyEquivalent: "j").target = self
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let main = NSMenu()
        for submenu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        NSApp.mainMenu = main
    }

    /// Lets the menus reach us while a prompt is up; `validateMenuItem` then allows only Quit.
    @objc var worksWhenModal: Bool { true }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        !isPromptVisible || item.action == #selector(quit)
    }

    private func buildStatusMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "🍅"
        statusItem.button?.toolTip = "Pomodoro Overlay"

        statusMenu = NSMenu()
        stopAlarmMenuItem = addMenuItem(title: "Stop Alarm", action: #selector(stopAlarmFromUser), keyEquivalent: "s")
        stopAlarmMenuItem.isHidden = true
        problemMenuItem = addMenuItem(title: "", action: #selector(showProblem), keyEquivalent: "")
        problemMenuItem.isHidden = true
        addMenuItem(title: "Set Task…", action: #selector(setCurrentTask), keyEquivalent: "t")
        statusMenu.addItem(NSMenuItem.separator())
        addMenuItem(title: "Start / Pause", action: #selector(toggleStartPause), keyEquivalent: "p")
        endSessionMenuItem = addMenuItem(title: "End Focus", action: #selector(endSession), keyEquivalent: "r")
        addMenuItem(title: "Start Break", action: #selector(startBreakFromMenu), keyEquivalent: "b")
        statusMenu.addItem(NSMenuItem.separator())
        toggleOverlayMenuItem = addMenuItem(title: "", action: #selector(toggleOverlay), keyEquivalent: "o")
        addMenuItem(title: "Journal…", action: #selector(showJournal), keyEquivalent: "j")
        addMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        addMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "q")
        statusItem.menu = statusMenu
    }

    @discardableResult
    private func addMenuItem(title: String, action: Selector, keyEquivalent: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        statusMenu.addItem(item)
        return item
    }

    private func buildOverlay() {
        overlayView = OverlayView(frame: NSRect(x: 0, y: 0, width: 320, height: 84))
        overlayView.onToggle = { [weak self] in self?.toggleStartPause() }
        overlayView.currentTask = { [weak self] in
            guard let self, self.hasCurrentTask else { return "" }
            return self.currentTask
        }
        overlayView.onSetTask = { [weak self] in
            self?.currentTask = $0
            self?.updateUI()
        }
        overlayView.currentMinutes = { [weak self] in
            guard let self else { return 0 }
            return Int((Double(self.clock.remainingSeconds) / 60).rounded(.up))
        }
        overlayView.onSetMinutes = { [weak self] in self?.setLength(minutes: $0) }
        overlayView.onSkipBreak = { [weak self] in self?.skipBreak() }
        overlayView.onReset = { [weak self] in self?.endSession() }
        overlayView.onStopAlarm = { [weak self] in self?.stopAlarmFromUser() }
        overlayView.onQuit = { [weak self] in self?.quit() }

        let panel = OverlayPanel(
            contentRect: overlayView.bounds,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // Only your own drags are remembered, never a move macOS makes when displays change.
        panel.onDragged = { [weak self] origin in
            self?.defaults.set(NSStringFromPoint(origin), forKey: Self.overlayOriginKey)
        }
        self.panel = panel
        panel.contentView = overlayView
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        // Clicking a button shouldn't take typing away from the app you're working in.
        panel.becomesKeyOnlyIfNeeded = true
        // It's always dark, so its text selection and controls should be too.
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true

        positionOverlay()
        panel.orderFrontRegardless()
    }

    private static let overlayOriginKey = "overlayOrigin"

    /// Puts the overlay where you last dragged it, nudged fully on screen, or in the
    /// bottom-right corner if that spot is gone (e.g. its display was unplugged).
    private func positionOverlay() {
        let size = panel.frame.size
        if let saved = defaults.string(forKey: Self.overlayOriginKey) {
            let frame = NSRect(origin: NSPointFromString(saved), size: size)
            func overlap(_ screen: NSScreen) -> CGFloat {
                let shared = screen.frame.intersection(frame)
                return shared.width * shared.height
            }
            if let screen = NSScreen.screens.max(by: { overlap($0) < overlap($1) }), overlap(screen) > 0 {
                let area = screen.visibleFrame
                panel.setFrameOrigin(NSPoint(x: min(max(frame.minX, area.minX), area.maxX - size.width),
                                             y: min(max(frame.minY, area.minY), area.maxY - size.height)))
                return
            }
        }
        guard let screen = targetScreen() else { return }
        let margin: CGFloat = 24
        let frame = screen.visibleFrame
        panel.setFrameOrigin(NSPoint(x: frame.maxX - size.width - margin, y: frame.minY + margin))
    }

    @objc private func screensChanged() {
        positionOverlay()
    }

    private func targetScreen() -> NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func startTickerIfNeeded() {
        guard tickTimer == nil else { return }
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tick()
        }
        RunLoop.main.add(tickTimer!, forMode: .common)
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep, reason: "Timing a session"
        )
    }

    private func stopTicker() {
        tickTimer?.invalidate()
        tickTimer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    private static let alarmLimit: TimeInterval = 120

    private func startAlarm() {
        guard alarmTimer == nil else { return }
        isAlarmRinging = true
        pauseIdleReminderCountdown()
        playAlarmOnce()
        let startedAt = ProcessInfo.processInfo.systemUptime
        alarmTimer = Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            // Nobody's there. Go quiet; the overlay still says the break is over.
            if ProcessInfo.processInfo.systemUptime - startedAt > Self.alarmLimit {
                self?.stopAlarm()
            } else {
                self?.playAlarmOnce()
            }
        }
        RunLoop.main.add(alarmTimer!, forMode: .common)
    }

    private func playAlarmOnce() {
        if let alarmSound {
            if alarmSound.isPlaying {
                alarmSound.stop()
            }
            alarmSound.play()
        } else {
            NSSound.beep()
        }
    }

    private func stopAlarm() {
        alarmTimer?.invalidate()
        alarmTimer = nil
        alarmSound?.stop()
        isAlarmRinging = false
        resetIdleReminderCountdown()
        updateUI()
    }

    private func pauseIdleReminderCountdown() {
        idleReminderTimer?.invalidate()
        idleReminderTimer = nil
    }

    /// Starts the wait for the next idle reminder: the usual one, or whatever quiet a written reason has left.
    private func resetIdleReminderCountdown() {
        pauseIdleReminderCountdown()
        guard idleReminderEnabled, defaults.bool(forKey: PrefKey.hasCompletedSetup),
              isOverlayVisible, !isRunning, !isAlarmRinging else { return }

        let wait = max(TimeInterval(idleReminderMinutes * 60), quietUntil - ProcessInfo.processInfo.systemUptime)
        idleReminderTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            self?.showIdleReminderIfNeeded()
        }
        RunLoop.main.add(idleReminderTimer!, forMode: .common)
    }

    private func showIdleReminderIfNeeded() {
        // Something else is waiting for an answer, such as a prompt or the OBS folder picker.
        guard NSApp.modalWindow == nil else { return resetIdleReminderCountdown() }
        // Keep a task you were halfway through typing.
        overlayView.finishEditing()

        NSSound.beep()

        isPromptVisible = true
        let outcome = JustificationPrompt.run(.idleReminder(currentTask: hasCurrentTask ? currentTask : ""))
        isPromptVisible = false

        switch outcome {
        case let .focus(typed):
            // "What are you working on?" → whatever you answered is the task this focus is for.
            currentTask = typed
            if mode == .shortBreak { skipBreak() } else { startCurrentTimer() }
        case let .explained(note):
            Journal.shared.append(JournalEntry(kind: .skippedReminder, task: taskName, note: note))
            quietUntil = ProcessInfo.processInfo.systemUptime + TimeInterval(Prefs.quietMinutes * 60)
            resetIdleReminderCountdown()
        case .skipped:
            Journal.shared.append(JournalEntry(kind: .skippedReminder, task: taskName))
            resetIdleReminderCountdown()
        }
    }

    /// Returns true if it's fine to throw away the current focus session.
    /// Abandoning a started focus requires an explanation, which is journaled.
    private func confirmEndingFocusEarly() -> Bool {
        guard !isPromptVisible else { return false }
        guard isFocusInProgress else { return true }

        // Hold the clock, so the focus can't finish behind the question.
        let wasRunning = isRunning
        overlayView.finishEditing()
        clock.pause()
        stopTicker()
        pauseIdleReminderCountdown()
        updateUI()

        isPromptVisible = true
        let outcome = JustificationPrompt.run(.endingFocusEarly(task: taskName, elapsedMinutes: clock.elapsedMinutes))
        isPromptVisible = false

        guard case let .explained(note) = outcome else {
            if wasRunning { startClock() } else { resetIdleReminderCountdown() }
            return false
        }
        Journal.shared.append(JournalEntry(
            kind: .endedFocusEarly, task: taskName, note: note, minutes: clock.elapsedMinutes
        ))
        return true
    }

    private func tick() {
        if clock.isFinished { finishSession() }
        updateUI()
    }

    /// Focus → break flows straight on with a single chime. Break → focus waits for you,
    /// ringing until you press Start, so a focus never runs while you're away.
    private func finishSession() {
        if mode == .focus {
            Journal.shared.append(JournalEntry(kind: .completedFocus, task: taskName, minutes: clock.elapsedMinutes))
            // Paused time isn't focus, so the event covers only the minutes that were.
            let end = Date()
            CalendarSync.shared.saveFocusSession(task: taskName, start: end.addingTimeInterval(-clock.elapsed), end: end)
            begin(.shortBreak)
            playAlarmOnce()
        } else {
            ready(.focus)
            isBreakOver = true
            startAlarm()
        }
    }

    /// Puts a fresh session on the overlay, waiting to be started.
    private func ready(_ newMode: SessionMode) {
        overlayView.discardTimeEdit()
        mode = newMode
        clock = SessionClock(minutes: fullMinutes)
        stopTicker()
        resetIdleReminderCountdown()
        updateUI()
    }

    private func begin(_ newMode: SessionMode) {
        ready(newMode)
        startClock()
    }

    private func startClock() {
        isBreakOver = false
        clock.start()
        pauseIdleReminderCountdown()
        startTickerIfNeeded()
        updateUI()
    }

    private func updateUI() {
        let remaining = clock.remainingSeconds
        let time = String(format: "%02d:%02d", remaining / 60, remaining % 60)
        overlayView.update(task: isBreakOver ? "Break over · \(taskName)" : currentTask, isBreak: mode == .shortBreak,
                           time: time, isRunning: isRunning, hasStarted: clock.hasStarted, isAlarmRinging: isAlarmRinging)
        stopAlarmMenuItem.isHidden = !isAlarmRinging
        endSessionMenuItem.title = mode == .focus ? "End Focus" : "Restart Break"
        endSessionMenuItem.isHidden = !clock.hasStarted
        let problem = Journal.shared.problem != nil ? "Journal" : CalendarSync.shared.problem != nil ? "Calendar"
            : ObsExport.shared.isEnabled && ObsExport.shared.problem != nil ? "OBS" : nil
        problemMenuItem.title = "⚠️ \(problem ?? "") Problem…"
        problemMenuItem.isHidden = problem == nil
        // Reminders stop while the overlay is hidden, so say so.
        toggleOverlayMenuItem.title = !isOverlayVisible ? "Show Overlay"
            : idleReminderEnabled ? "Hide Overlay and Pause Reminders" : "Hide Overlay"
        statusItem.button?.title = isAlarmRinging ? "🔔 \(time)" : "🍅 \(time)"
        ObsExport.shared.write(obsSnapshot(time: time))
        if isOverlayVisible {
            panel.orderFrontRegardless()
        }
    }

    private func obsSnapshot(time: String) -> ObsExport.Snapshot {
        let task = hasCurrentTask ? currentTask : ""
        let state: String
        if isBreakOver {
            state = "Break over"
        } else if mode == .shortBreak {
            state = isRunning ? "Break" : "Break (paused)"
        } else if isRunning {
            state = "Focus"
        } else {
            state = isFocusInProgress ? "Paused" : "Idle"
        }
        let showsTime = state != "Idle" && state != "Break over"
        let status = ([state, showsTime ? time : nil, task.isEmpty ? nil : task] as [String?])
            .compactMap { $0 }.joined(separator: " · ")
        return .init(task: task, time: showsTime ? time : "", mode: state, status: status)
    }

    @objc private func setCurrentTask() {
        if !isOverlayVisible { showOverlay() }
        overlayView.editTask()
    }

    /// Before a session starts this sets its usual length; once it's going, only the time left.
    private func setLength(minutes: Int) {
        let minutes = min(minutes, mode == .focus ? 180 : 60)
        if clock.hasStarted {
            clock.setRemaining(minutes: minutes)
        } else {
            Prefs.set(minutes, for: mode == .focus ? PrefKey.focusMinutes : PrefKey.breakMinutes)
            refreshUnstartedSession()
        }
        updateUI()
    }

    /// Stops the ringing without starting the next focus; the overlay stays on Start.
    @objc private func stopAlarmFromUser() {
        isBreakOver = false
        stopAlarm()
    }

    @objc private func toggleStartPause() {
        // Start works with the task you've just typed.
        overlayView.finishEditing()
        if isAlarmRinging { stopAlarm() }

        if isRunning {
            clock.pause()
            stopTicker()
            resetIdleReminderCountdown()
            updateUI()
        } else {
            startCurrentTimer()
        }
    }

    private func startCurrentTimer() {
        guard hasCurrentTask else {
            if !isOverlayVisible { showOverlay() }
            overlayView.editTask { [weak self] in self?.startCurrentTimer() }
            return
        }
        startClock()
    }

    /// Ends a focus, once you've said why, or puts a break back to its full length.
    @objc private func endSession() {
        guard confirmEndingFocusEarly() else { return }
        ready(mode)
    }

    private func skipBreak() {
        ready(.focus)
        overlayView.finishEditing()
        startCurrentTimer()
    }

    @objc private func startBreakFromMenu() {
        if isAlarmRinging { stopAlarm() }
        guard confirmEndingFocusEarly() else { return }
        begin(.shortBreak)
    }

    @objc private func toggleOverlay() {
        if isOverlayVisible {
            hideOverlay()
        } else {
            showOverlay()
        }
    }

    @objc private func showOverlay() {
        isOverlayVisible = true
        positionOverlay()
        resetIdleReminderCountdown()
        updateUI()
    }

    private func hideOverlay() {
        isOverlayVisible = false
        panel.orderOut(nil)
        pauseIdleReminderCountdown()
        updateUI()
    }

    @objc private func showJournal() {
        windows.show("journal", title: "Journal") { JournalView() }
    }

    @objc private func showProblem() {
        if Journal.shared.problem != nil { showJournal() } else { showSettings() }
    }

    @objc private func showSettings() {
        windows.show("settings", title: "Settings") { SettingsView() }
    }

    private func showSetup() {
        windows.show("setup", title: "", closable: false, floating: true) {
            SetupView { [weak self] in
                guard let self else { return }
                self.defaults.set(true, forKey: PrefKey.hasCompletedSetup)
                self.windows.close("setup")
                self.resetIdleReminderCountdown()
                self.updateUI()
            }
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

final class OverlayPanel: NSPanel {
    /// Where you dropped it.
    var onDragged: ((NSPoint) -> Void)?
    private var press: (mouse: NSPoint, origin: NSPoint)?
    private var isDragging = false

    func beginPress() {
        press = (NSEvent.mouseLocation, frame.origin)
        isDragging = false
    }

    func continuePress() {
        guard let press else { return }
        let dx = NSEvent.mouseLocation.x - press.mouse.x, dy = NSEvent.mouseLocation.y - press.mouse.y
        // A little wobble is still a click.
        if hypot(dx, dy) > 3 { isDragging = true }
        if isDragging { setFrameOrigin(NSPoint(x: press.origin.x + dx, y: press.origin.y + dy)) }
    }

    /// True if the press was a click rather than a drag.
    func endPress() -> Bool {
        guard press != nil else { return false }
        press = nil
        if isDragging { onDragged?(frame.origin) }
        return !isDragging
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    // Clicking elsewhere saves, like any inline edit.
    override func resignKey() {
        super.resignKey()
        (contentView as? OverlayView)?.finishEditing()
    }
}

/// Works on the first click, without the overlay taking the keyboard first.
class OverlayButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class PillButton: OverlayButton {
    private static let titleFont = NSFont.systemFont(ofSize: 12, weight: .medium)

    override var title: String {
        didSet { applyVisibleStyle() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width += 16
        return size
    }

    private func setup() {
        isBordered = false
        wantsLayer = true
        font = Self.titleFont
        setButtonType(.momentaryPushIn)
        layer?.cornerRadius = 7
        layer?.backgroundColor = NSColor.white.withAlphaComponent(0.14).cgColor
        contentTintColor = .white
        applyVisibleStyle()
    }

    private func applyVisibleStyle() {
        attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .foregroundColor: NSColor.white,
                .font: Self.titleFont
            ]
        )
    }
}

/// A label you can click (to edit) or drag (to move the overlay), like the background around it.
final class DraggableLabel: NSTextField {
    var onClick: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { (window as? OverlayPanel)?.beginPress() }
    override func mouseDragged(with event: NSEvent) { (window as? OverlayPanel)?.continuePress() }
    override func mouseUp(with event: NSEvent) {
        if (window as? OverlayPanel)?.endPress() == true { onClick?() }
    }

    // To VoiceOver, a label you can click is a button.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { onClick == nil ? .staticText : .button }
    override func accessibilityLabel() -> String? { stringValue }
    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }
}

final class OverlayView: NSView, NSTextFieldDelegate {
    var onToggle: (() -> Void)?
    var currentTask: (() -> String)?
    var onSetTask: ((String) -> Void)?
    var currentMinutes: (() -> Int)?
    var onSetMinutes: ((Int) -> Void)?
    var onSkipBreak: (() -> Void)?
    var onReset: (() -> Void)?
    var onStopAlarm: (() -> Void)?
    var onQuit: (() -> Void)?

    private let taskLabel = DraggableLabel(labelWithString: "What are you working on?")
    private let taskField = NSTextField()
    private let timerLabel = DraggableLabel(labelWithString: "25:00")
    private let minutesField = NSTextField()
    private let modeLabel = DraggableLabel(labelWithString: "")
    private let toggleButton = PillButton(title: "Start", target: nil, action: nil)
    private let skipButton = PillButton(title: "Skip", target: nil, action: nil)
    private let stopButton = PillButton(title: "Stop Alarm", target: nil, action: nil)
    private static let endFocusImage = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: "End focus")!
    private static let restartBreakImage = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: "Restart break")!
    private let resetButton = OverlayButton(
        image: endFocusImage, target: nil, action: nil
    )

    /// What pressing Return does after the task is saved.
    private var afterTaskReturn: (() -> Void)?
    /// The label currently swapped out for its edit field, and what to do with the result.
    private var activeEdit: (label: NSTextField, field: NSTextField, commit: (String) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { (window as? OverlayPanel)?.beginPress() }
    override func mouseDragged(with event: NSEvent) { (window as? OverlayPanel)?.continuePress() }
    override func mouseUp(with event: NSEvent) { _ = (window as? OverlayPanel)?.endPress() }

    // The gaps between controls are background too, so they drag on the first click.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit is NSControl || hit is NSText ? hit : self
    }

    private func setup() {
        wantsLayer = true
        layer?.cornerRadius = 18
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor

        taskLabel.font = .systemFont(ofSize: 13, weight: .medium)
        taskLabel.textColor = NSColor.white.withAlphaComponent(0.6)
        taskLabel.lineBreakMode = .byTruncatingTail
        taskLabel.maximumNumberOfLines = 1
        // A long task is cut off; it must never widen the overlay.
        taskLabel.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        taskLabel.onClick = { [weak self] in self?.editTask() }

        timerLabel.font = .monospacedDigitSystemFont(ofSize: 32, weight: .medium)
        timerLabel.textColor = .white
        timerLabel.onClick = { [weak self] in self?.timeClicked() }

        configureEditField(taskField, like: taskLabel)
        taskField.placeholderAttributedString = NSAttributedString(
            string: "What are you working on?",
            attributes: [.foregroundColor: NSColor.white.withAlphaComponent(0.6), .font: taskLabel.font!]
        )
        configureEditField(minutesField, like: timerLabel)
        taskField.cell?.setAccessibilityLabel("Task")
        minutesField.cell?.setAccessibilityLabel("Minutes")
        minutesField.widthAnchor.constraint(equalToConstant: 96).isActive = true

        modeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        modeLabel.textColor = NSColor.white.withAlphaComponent(0.6)

        [stopButton, toggleButton, skipButton].forEach { button in
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 24).isActive = true
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
            button.target = self
        }
        toggleButton.action = #selector(toggle)
        skipButton.action = #selector(skipBreak)
        skipButton.toolTip = "Skip break"
        stopButton.action = #selector(stopAlarm)
        stopButton.toolTip = "Stop alarm"
        stopButton.isHidden = true

        resetButton.isBordered = false
        resetButton.contentTintColor = NSColor.white.withAlphaComponent(0.6)
        resetButton.symbolConfiguration = .init(pointSize: 13, weight: .semibold)
        resetButton.target = self
        resetButton.action = #selector(reset)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let row = NSStackView(views: [timerLabel, minutesField, modeLabel, spacer, resetButton, skipButton, stopButton, toggleButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 6
        row.setCustomSpacing(8, after: timerLabel)

        let stack = NSStackView(views: [taskLabel, taskField, row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            row.widthAnchor.constraint(equalTo: stack.widthAnchor),
            taskField.widthAnchor.constraint(equalTo: stack.widthAnchor),
            taskLabel.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor)
        ])

        let contextMenu = NSMenu()
        let quitItem = NSMenuItem(title: "Quit", action: #selector(quit), keyEquivalent: "")
        quitItem.target = self
        contextMenu.addItem(quitItem)
        menu = contextMenu
    }

    private func configureEditField(_ field: NSTextField, like label: NSTextField) {
        field.font = label.font
        field.textColor = .white
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.delegate = self
        field.isHidden = true
        field.translatesAutoresizingMaskIntoConstraints = false
    }

    func update(task: String, isBreak: Bool, time: String, isRunning: Bool, hasStarted: Bool, isAlarmRinging: Bool) {
        taskLabel.stringValue = task
        modeLabel.stringValue = isBreak ? "Break" : ""
        modeLabel.isHidden = !isBreak
        skipButton.isHidden = !isBreak
        resetButton.isHidden = !hasStarted
        resetButton.image = isBreak ? Self.restartBreakImage : Self.endFocusImage
        resetButton.toolTip = isBreak ? "Restart break" : "End focus"
        stopButton.isHidden = !isAlarmRinging
        toggleButton.title = isRunning ? "Pause" : "Start"
        timerLabel.stringValue = time
    }

    /// Puts the task into edit mode; `then` runs if you press Return on a non-empty task.
    func editTask(then: (() -> Void)? = nil) {
        finishEditing()
        beginEditing(taskLabel, taskField, text: currentTask?() ?? "") { [weak self] text in
            let task = text.collapsed
            if !task.isEmpty { self?.onSetTask?(task) }
        }
        afterTaskReturn = then
    }

    private func timeClicked() {
        finishEditing()
        guard let minutes = currentMinutes?() else { return }
        let original = String(minutes)
        beginEditing(timerLabel, minutesField, text: original) { [weak self] text in
            // "30" and "30:00" both mean 30 minutes.
            let typed = text.collapsed.split(separator: ":", omittingEmptySubsequences: false)[0]
            // Left alone, it mustn't put back the seconds that passed meanwhile.
            guard typed != original else { return }
            guard let minutes = Int(typed), minutes > 0 else { return NSSound.beep() }
            self?.onSetMinutes?(minutes)
        }
    }

    /// Saves whatever is being edited.
    func finishEditing() { endEditing(save: true) }

    /// A length typed for a session that has just ended doesn't belong to the next one.
    func discardTimeEdit() {
        if activeEdit?.field === minutesField { endEditing(save: false) }
    }

    private func beginEditing(_ label: NSTextField, _ field: NSTextField, text: String, commit: @escaping (String) -> Void) {
        activeEdit = (label, field, commit)
        field.stringValue = text
        label.isHidden = true
        field.isHidden = false
        window?.makeKey()
        window?.makeFirstResponder(field)
        field.currentEditor()?.selectAll(nil)
    }

    private func endEditing(save: Bool) {
        guard let edit = activeEdit else { return }
        activeEdit = nil
        afterTaskReturn = nil
        edit.field.isHidden = true
        edit.label.isHidden = false
        window?.makeFirstResponder(nil)
        if let window, window.isKeyWindow {
            // Hands the keyboard back to the app you were typing in.
            window.orderOut(nil)
            window.orderFrontRegardless()
        }
        if save { edit.commit(edit.field.stringValue) }
    }

    @objc private func toggle() { onToggle?() }
    @objc private func skipBreak() { onSkipBreak?() }
    @objc private func reset() { onReset?() }
    @objc private func stopAlarm() { onStopAlarm?() }
    @objc private func quit() { onQuit?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            let then = control === taskField ? afterTaskReturn : nil
            endEditing(save: true)
            if !(currentTask?() ?? "").isEmpty { then?() }
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            endEditing(save: false)
            return true
        default:
            return false
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        endEditing(save: true)
    }
}

@main
enum PomodoroOverlayMain {
    private static var delegate: AppDelegate?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        Self.delegate = delegate
        app.delegate = delegate
        app.run()
    }
}
