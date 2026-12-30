import AppKit
import SwiftUI

struct JournalEntry: Codable, Identifiable {
    enum Kind: String, Codable {
        case skippedReminder
        case endedFocusEarly
        case completedFocus
        case quitDuringFocus

        var symbol: String {
            switch self {
            case .skippedReminder: return "hand.raised.fill"
            case .endedFocusEarly: return "stop.circle.fill"
            case .completedFocus: return "checkmark.circle.fill"
            case .quitDuringFocus: return "power.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .skippedReminder: return .orange
            case .endedFocusEarly, .quitDuringFocus: return .red
            case .completedFocus: return .green
            }
        }
    }

    var id = UUID()
    var date = Date()
    let kind: Kind
    let task: String
    var note: String?
    var minutes: Int?
}

/// Append-only log stored as JSON Lines so it stays greppable outside the app.
final class Journal: ObservableObject {
    static let shared = Journal()

    @Published private(set) var entries: [JournalEntry] = []

    let fileURL: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Pomodoro Overlay/journal.jsonl")
    }()

    /// Why the journal couldn't be read or saved, shown in the menu and the Journal window.
    @Published private(set) var problem: String?

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private init() {
        load()
    }

    func append(_ entry: JournalEntry) {
        entries.append(entry)
        do {
            try save(entry)
            problem = nil
        } catch {
            problem = "“\(entry.task)” wasn’t saved to your journal: \(error.localizedDescription)"
        }
    }

    private func save(_ entry: JournalEntry) throws {
        var line = try encoder.encode(entry)
        line.append(0x0A)

        let files = FileManager.default
        guard files.fileExists(atPath: fileURL.path) else {
            try files.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try line.write(to: fileURL, options: .withoutOverwriting)
            return
        }
        let handle = try FileHandle(forUpdating: fileURL)
        defer { try? handle.close() }
        let end = try handle.seekToEnd()
        if end > 0 {
            // A write cut short leaves no newline; don't glue this entry onto it.
            try handle.seek(toOffset: end - 1)
            if try handle.read(upToCount: 1) != Data([0x0A]) { line.insert(0x0A, at: 0) }
        }
        try handle.write(contentsOf: line)
    }

    func load() {
        do {
            // Line by line, so one damaged entry can't hide the rest.
            entries = try Data(contentsOf: fileURL).split(separator: 0x0A).compactMap {
                try? decoder.decode(JournalEntry.self, from: $0)
            }
        } catch CocoaError.fileReadNoSuchFile {
            entries = []
        } catch {
            problem = "Couldn’t read your journal: \(error.localizedDescription)"
        }
    }
}

struct JournalView: View {
    @ObservedObject var journal = Journal.shared
    @State private var reasonsOnly = false

    private var shown: [JournalEntry] {
        reasonsOnly ? journal.entries.filter { $0.note != nil } : journal.entries
    }

    private var days: [(day: Date, entries: [JournalEntry])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: shown.reversed()) { calendar.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!) }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let problem = journal.problem {
                Text(problem).foregroundStyle(.red).padding(10)
            }
            if journal.entries.isEmpty {
                Text("Nothing yet")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    summary
                    if shown.isEmpty {
                        Text("No reasons yet").foregroundStyle(.secondary)
                    }
                    ForEach(days, id: \.day) { day in
                        Section(day.day.formatted(.dateTime.weekday(.wide).month().day())) {
                            ForEach(day.entries) { JournalRow(entry: $0) }
                        }
                    }
                }
            }
            Divider()
            HStack {
                Picker("Show", selection: $reasonsOnly) {
                    Text("Everything").tag(false)
                    Text("Reasons").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Spacer()
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([journal.fileURL])
                }
            }
            .padding(10)
        }
        .frame(minWidth: 460, minHeight: 420)
        .onAppear { journal.load() }
    }

    private var summary: some View {
        let weekAgo = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        let recent = journal.entries.filter { $0.date >= weekAgo }
        let completed = recent.filter { $0.kind == .completedFocus }
        let minutes = recent.reduce(0) { $0 + ($1.minutes ?? 0) }
        // A skipped reminder says nothing about why, so it isn't counted.
        let interruptions = recent.filter { $0.note != nil || $0.kind == .quitDuringFocus }.count
        return VStack(alignment: .leading, spacing: 6) {
            Text("Last 7 days").font(.headline)
            HStack(spacing: 24) {
                stat("\(completed.count)", "finished")
                stat("\(minutes / 60)h \(minutes % 60)m", "focused")
                stat("\(interruptions)", "stepped away")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct JournalRow: View {
    let entry: JournalEntry

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: entry.kind.symbol)
                .foregroundStyle(entry.kind.tint)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(entry.task).font(.callout.weight(.semibold))
                    if let minutes = entry.minutes {
                        Text("\(minutes) min").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(entry.date.formatted(date: .omitted, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if entry.kind == .quitDuringFocus {
                    Text("Quit the app").font(.callout).foregroundStyle(.secondary)
                }
                if let note = entry.note {
                    Text(note)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 3)
        .textSelection(.enabled)
    }
}
