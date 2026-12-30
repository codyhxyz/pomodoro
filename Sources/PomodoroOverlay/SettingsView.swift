import AppKit
import ServiceManagement
import SwiftUI

enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}

/// Opens one window per SwiftUI screen and brings it back to front on repeat requests.
final class WindowPresenter {
    private var windows: [String: NSWindow] = [:]

    func show<Content: View>(_ id: String, title: String, closable: Bool = true, floating: Bool = false, @ViewBuilder content: () -> Content) {
        if let window = windows[id] {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        var style: NSWindow.StyleMask = [.titled, .fullSizeContentView]
        if closable { style.formUnion([.closable, .miniaturizable, .resizable]) }
        let window = NSWindow(contentRect: .zero, styleMask: style, backing: .buffered, defer: false)
        window.title = title
        window.titlebarAppearsTransparent = title.isEmpty
        window.titlebarSeparatorStyle = title.isEmpty ? .none : .automatic
        window.isReleasedWhenClosed = false
        if floating {
            window.level = .floating
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        }
        let host = NSHostingView(rootView: content())
        window.contentView = host
        window.setContentSize(host.fittingSize)
        window.center()
        windows[id] = window
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            self?.windows[id] = nil
        }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func close(_ id: String) {
        windows[id]?.close()
    }
}

struct SettingsView: View {
    @AppStorage(PrefKey.focusMinutes) private var focusMinutes = 25
    @AppStorage(PrefKey.breakMinutes) private var breakMinutes = 5
    @AppStorage(PrefKey.idleReminderEnabled) private var idleReminderEnabled = true
    @AppStorage(PrefKey.idleReminderMinutes) private var idleReminderMinutes = 5
    @AppStorage(PrefKey.obsExportEnabled) private var obsExportEnabled = false
    @ObservedObject private var obs = ObsExport.shared
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var launchAtLoginProblem: String?

    private static let privacyURL = URL(string: "https://github.com/codyhxyz/pomodoro/blob/main/PRIVACY.md")!
    private static let supportURL = URL(string: "https://github.com/codyhxyz/pomodoro/blob/main/SUPPORT.md")!

    var body: some View {
        Form {
            Section {
                Stepper("Focus  \(focusMinutes) min", value: $focusMinutes, in: 1...180)
                Stepper("Break  \(breakMinutes) min", value: $breakMinutes, in: 1...60)
            }

            Section {
                Toggle("Remind me when no timer is running", isOn: $idleReminderEnabled)
                if idleReminderEnabled {
                    Stepper("After  \(idleReminderMinutes) min", value: $idleReminderMinutes, in: 1...60)
                }
            }

            Section {
                CalendarSettingsView()
            }

            Section {
                Toggle("Show in OBS", isOn: Binding(get: { obsExportEnabled }, set: { $0 ? obs.enable() : obs.disable() }))
                if obsExportEnabled {
                    Text("In OBS, add a Text (FreeType 2) source, tick “Read from file”, and pick one of these files: status.txt, task.txt, time.txt or mode.txt.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let problem = obs.problem {
                        Text(problem).foregroundStyle(.red)
                    }
                    HStack {
                        Button("Show Files in Finder") { obs.revealInFinder() }
                        Button("Change Folder…") { obs.chooseFolder() }
                    }
                }
            }

            Section {
                Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                if let launchAtLoginProblem {
                    Text(launchAtLoginProblem).foregroundStyle(.red)
                }
            }

            Section {
                HStack(spacing: 16) {
                    Link("Privacy Policy", destination: Self.privacyURL)
                    Link("Support", destination: Self.supportURL)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LaunchAtLogin.set(enabled)
            launchAtLoginProblem = nil
        } catch {
            launchAtLoginProblem = error.localizedDescription
        }
        launchAtLogin = LaunchAtLogin.isEnabled
    }
}
