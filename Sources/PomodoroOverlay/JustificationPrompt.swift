import AppKit
import SwiftUI

/// Blocking accountability prompt. There is no way to wave it away: you either commit
/// to focusing or write enough to explain yourself, and the explanation is always
/// written to the journal by the caller.
enum JustificationPrompt {
    static let minimumCharacters = 50

    enum Context {
        /// Idle too long: asks what you're working on, with a secondary path to explain why not.
        case idleReminder(currentTask: String)
        case endingFocusEarly(task: String, elapsedMinutes: Int)
    }

    enum Outcome {
        /// Carries whatever was typed, so it can become the task you're about to focus on.
        case focus(typed: String)
        case explained(String)
    }

    static func run(_ context: Context) -> Outcome {
        var outcome: Outcome = .focus(typed: "")
        let window = UndismissableWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 220),
            styleMask: [.titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = NSHostingView(rootView: JustificationView(context: context) { result in
            outcome = result
            NSApp.stopModal()
        })
        window.center()

        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        NSApp.runModal(for: window)
        window.orderOut(nil)
        return outcome
    }
}

private final class UndismissableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    // Escape and Cmd-. would otherwise give a free way out.
    override func cancelOperation(_ sender: Any?) { NSSound.beep() }
}

private struct JustificationView: View {
    let context: JustificationPrompt.Context
    let finish: (JustificationPrompt.Outcome) -> Void

    @State private var task = ""
    @State private var reason = ""
    @State private var isExplaining = false
    @FocusState private var isFocused: Bool

    init(context: JustificationPrompt.Context, finish: @escaping (JustificationPrompt.Outcome) -> Void) {
        self.context = context
        self.finish = finish
        switch context {
        case let .idleReminder(currentTask):
            _task = State(initialValue: currentTask)
        case .endingFocusEarly:
            // Ending early is all about the reason, so go straight there.
            _isExplaining = State(initialValue: true)
        }
    }

    private var trimmedTask: String { task.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedReason: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var remaining: Int { max(0, JustificationPrompt.minimumCharacters - trimmedReason.count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isExplaining { reasonStep } else { taskStep }
        }
        .padding(.horizontal, 22)
        .padding(.top, 30)
        .padding(.bottom, 18)
        .frame(width: 440)
        .onAppear { isFocused = true }
        .onChange(of: isExplaining) { isFocused = true }
    }

    /// Step 1 (idle): name the task and go.
    @ViewBuilder private var taskStep: some View {
        Text("What are you working on?")
            .font(.system(size: 20, weight: .semibold))

        TextField("Task", text: $task)
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.15)))
            .focused($isFocused)
            .onSubmit(startFocus)

        HStack {
            Button("Not now…") { isExplaining = true }
                .buttonStyle(.link)
            Spacer()
            Button("Start Focus", action: startFocus)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedTask.isEmpty)
        }
    }

    /// Step 2: explain yourself in writing, or back out and focus.
    @ViewBuilder private var reasonStep: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(reasonTitle)
                .font(.system(size: 20, weight: .semibold))
            if let reasonSubtitle {
                Text(reasonSubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }

        TextField("Your reason goes in the journal", text: $reason, axis: .vertical)
            .lineLimit(3...6)
            .textFieldStyle(.plain)
            .padding(8)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.15)))
            .focused($isFocused)

        HStack {
            backButton
            Spacer()
            Text(remaining > 0 ? "\(remaining) more characters" : "")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .monospacedDigit()
            Button(logButtonTitle) { finish(.explained(trimmedReason)) }
                .keyboardShortcut(.defaultAction)
                .disabled(remaining > 0)
        }
    }

    @ViewBuilder private var backButton: some View {
        switch context {
        case .idleReminder:
            Button("← Start a focus instead") { isExplaining = false }
                .buttonStyle(.link)
        case .endingFocusEarly:
            Button("Keep Focusing") { finish(.focus(typed: "")) }
        }
    }

    private var reasonTitle: String {
        switch context {
        case .idleReminder: return "Why aren't you focusing?"
        case .endingFocusEarly: return "Why are you stopping early?"
        }
    }

    private var reasonSubtitle: String? {
        switch context {
        case .idleReminder: return nil
        case let .endingFocusEarly(task, minutes): return "\(minutes) min into “\(task)”"
        }
    }

    private var logButtonTitle: String {
        switch context {
        case .idleReminder: return "Log"
        case .endingFocusEarly: return "Stop & Log"
        }
    }

    private func startFocus() {
        guard !trimmedTask.isEmpty else { return }
        finish(.focus(typed: trimmedTask))
    }
}
