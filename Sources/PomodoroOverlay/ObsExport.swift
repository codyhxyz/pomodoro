import AppKit

/// Optional OBS integration: keeps plain-text files up to date so an OBS
/// "Text (FreeType 2)" source with "Read from file" can show the live pomodoro.
/// OBS re-reads the file whenever it changes; no plugin needed.
final class ObsExport {
    static let shared = ObsExport()

    struct Snapshot: Equatable {
        var task: String
        var time: String
        var mode: String
        var status: String
    }

    let folderURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Pomodoro Overlay/OBS", isDirectory: true)
    }()

    private var lastWritten: [String: String] = [:]

    var isEnabled: Bool { UserDefaults.standard.bool(forKey: PrefKey.obsExportEnabled) }

    func write(_ snapshot: Snapshot) {
        guard isEnabled else { return }
        write("task.txt", snapshot.task)
        write("time.txt", snapshot.time)
        write("mode.txt", snapshot.mode)
        write("status.txt", snapshot.status)
    }

    /// Blanks the files so a stream never shows a stale timer after quitting or turning this off.
    func clear() {
        for name in ["task.txt", "time.txt", "mode.txt", "status.txt"] { write(name, "", force: true) }
    }

    func revealInFinder() {
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folderURL.appendingPathComponent("status.txt")])
    }

    private func write(_ name: String, _ text: String, force: Bool = false) {
        // Only touch the file when the text changes, so OBS reloads at most once a second.
        guard force || lastWritten[name] != text else { return }
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let url = folderURL.appendingPathComponent(name)
        guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        lastWritten[name] = text
    }
}
