import AppKit

/// Optional OBS integration: keeps plain-text files up to date so an OBS
/// "Text (FreeType 2)" source with "Read from file" can show the live pomodoro.
/// OBS re-reads the file whenever it changes; no plugin needed.
///
/// You choose the folder, because macOS would ask before letting OBS read files in
/// this app's own container, and ask again every time OBS is reopened.
final class ObsExport: ObservableObject {
    static let shared = ObsExport()

    struct Snapshot: Equatable {
        var task: String
        var time: String
        var mode: String
        var status: String
    }

    /// Our own subfolder of the one you chose, so nothing of yours is ever overwritten.
    private var folderURL: URL?
    private var accessed: URL?
    private var lastWritten: [String: String] = [:]
    private let defaults = UserDefaults.standard

    /// Why the files aren't being updated, shown in the menu and Settings.
    @Published private(set) var problem: String?

    var isEnabled: Bool { defaults.bool(forKey: PrefKey.obsExportEnabled) }

    private init() {
        guard let bookmark = defaults.data(forKey: PrefKey.obsFolderBookmark) else { return }
        do {
            var isStale = false
            let chosen = try URL(resolvingBookmarkData: bookmark, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &isStale)
            try use(chosen, saveBookmark: isStale)
        } catch {
            report("Can’t open your OBS folder: \(error.localizedDescription) Choose it again.")
        }
    }

    /// Turns the export on, asking for a folder the first time. Cancelling leaves it off.
    func enable() {
        if folderURL != nil || chooseFolder() { defaults.set(true, forKey: PrefKey.obsExportEnabled) }
    }

    func disable() { defaults.set(false, forKey: PrefKey.obsExportEnabled) }

    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.message = "Choose where to keep the text files OBS will read."
        panel.prompt = "Choose"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        guard panel.runModal() == .OK, let chosen = panel.url else { return false }
        do {
            if isEnabled, folderURL != nil { clear() }
            try use(chosen, saveBookmark: true)
            report(nil)
            return true
        } catch {
            report("Can’t use that folder: \(error.localizedDescription)")
            return false
        }
    }

    private func use(_ chosen: URL, saveBookmark: Bool) throws {
        // Held for as long as the app runs; the files change every second.
        guard chosen.startAccessingSecurityScopedResource() else { throw CocoaError(.fileReadNoPermission) }
        var bookmark: Data?
        do {
            // A bookmark follows its folder, even into the Trash.
            var relationship = FileManager.URLRelationship.other
            try FileManager.default.getRelationship(&relationship, of: .trashDirectory, in: .userDomainMask, toItemAt: chosen)
            if relationship != .other { throw CocoaError(.fileNoSuchFile) }
            if saveBookmark { bookmark = try chosen.bookmarkData(options: .withSecurityScope) }
        } catch {
            chosen.stopAccessingSecurityScopedResource()
            throw error
        }
        accessed?.stopAccessingSecurityScopedResource()
        accessed = chosen
        folderURL = chosen.appendingPathComponent("Pomodoro Overlay", isDirectory: true)
        lastWritten = [:]
        // Last, because saving a preference updates the files, which must go to the new folder.
        if let bookmark { defaults.set(bookmark, forKey: PrefKey.obsFolderBookmark) }
    }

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
        guard let folderURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folderURL.appendingPathComponent("status.txt")])
    }

    private func write(_ files: [String: String]) {
        guard let folderURL else {
            if problem == nil { report("Choose a folder for the OBS files.") }
            return
        }
        let isMissing = !FileManager.default.fileExists(atPath: folderURL.path)
        if isMissing { lastWritten = [:] }
        // Only touch a file when its text changes, so OBS reloads at most once a second.
        let changed = files.filter { lastWritten[$0.key] != $0.value }
        guard !changed.isEmpty else { return }
        do {
            // Fails if the folder you chose has been moved or deleted, rather than bringing it back.
            if isMissing { try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: false) }
            for (name, text) in changed.sorted(by: { $0.key < $1.key }) {
                try text.write(to: folderURL.appendingPathComponent(name), atomically: true, encoding: .utf8)
                lastWritten[name] = text
            }
            report(nil)
        } catch {
            report("Couldn’t update the OBS files: \(error.localizedDescription)")
        }
    }

    private func report(_ text: String?) {
        if problem != text { problem = text }
    }
}
