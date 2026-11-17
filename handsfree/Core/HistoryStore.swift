import Foundation
import Observation

/// One saved dictation. Only kept when the user turns history on.
struct HistoryEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var text: String
    var appName: String?

    var wordCount: Int {
        text.split(whereSeparator: \.isWhitespace).count
    }
}

/// Dictation history, saved as a small JSON file in Application Support. Nothing is written
/// unless "Keep history" is on, and turning it off never deletes what is there; "Clear" does.
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var entries: [HistoryEntry] = []

    /// Old entries beyond this are dropped so the file stays small.
    private static let maxEntries = 1000

    private let fileURL: URL? = {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else { return nil }
        let folder = support.appendingPathComponent(Bundle.main.bundleIdentifier ?? "Handsfree", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("history.json")
    }()

    init() {
        load()
    }

    func add(_ text: String, appName: String?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard AppSettings.shared.keepHistory, !trimmed.isEmpty else { return }
        entries.insert(HistoryEntry(date: Date(), text: trimmed, appName: appName), at: 0)
        if entries.count > Self.maxEntries {
            entries.removeLast(entries.count - Self.maxEntries)
        }
        save()
    }

    func delete(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    func clear() {
        entries = []
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }

    /// Entries from the given day, newest first.
    func entries(onDayOf day: Date) -> [HistoryEntry] {
        entries.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
    }

    var wordsThisWeek: Int {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date()) else { return 0 }
        return entries.filter { week.contains($0.date) }.reduce(0) { $0 + $1.wordCount }
    }

    // MARK: File

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        entries = (try? JSONDecoder().decode([HistoryEntry].self, from: data)) ?? []
    }

    private func save() {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }
}
