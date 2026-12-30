import AppKit

/// Optional OBS integration: keeps plain-text files up to date so an OBS
/// "Text (FreeType 2)" source with "Read from file" can show the live pomodoro.
/// OBS re-reads the file whenever it changes; no plugin needed.
///
/// The files live in the Movies folder because macOS asks before letting OBS read
/// another app's sandbox container, and asks again every time OBS is reopened.
final class ObsExport: ObservableObject {
    static let shared = ObsExport()

    struct Snapshot: Equatable {
        var task: String
        var time: String
        var mode: String
        var status: String
    }

    let folderURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        .resolvingSymlinksInPath()
        .appendingPathComponent("Pomodoro Overlay", isDirectory: true)

    /// Why the files aren't being updated, shown in Settings.
    @Published private(set) var problem: String?

    private var lastWritten: [String: String] = [:]

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: PrefKey.obsExportEnabled) }

    func write(_ snapshot: Snapshot) {
        guard isEnabled else { return }
        write(["task.txt": snapshot.task, "time.txt": snapshot.time,
               "mode.txt": snapshot.mode, "status.txt": snapshot.status])
    }

    /// Blanks the files so a stream never shows a stale timer after quitting or turning this off.
    func clear() {
        write(["task.txt": "", "time.txt": "", "mode.txt": "", "status.txt": ""])
    }

    func revealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([folderURL.appendingPathComponent("status.txt")])
    }

    private func write(_ files: [String: String]) {
        // Only touch a file when its text changes, so OBS reloads at most once a second.
        let changed = files.filter { lastWritten[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            for (name, text) in changed {
                try text.write(to: folderURL.appendingPathComponent(name), atomically: true, encoding: .utf8)
                lastWritten[name] = text
            }
            if problem != nil { problem = nil }
        } catch {
            problem = "Couldn’t update the OBS files: \(error.localizedDescription)"
        }
    }
}
