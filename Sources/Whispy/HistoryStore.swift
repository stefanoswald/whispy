import Foundation
import CryptoKit
import Combine

struct HistoryEntry: Codable, Identifiable, Equatable {
    let id: UUID
    let date: Date
    let rawText: String
    let cleanedText: String
    let mode: WritingMode
    let appName: String?

    init(rawText: String, cleanedText: String, mode: WritingMode, appName: String?) {
        self.id = UUID()
        self.date = Date()
        self.rawText = rawText
        self.cleanedText = cleanedText
        self.mode = mode
        self.appName = appName
    }
}

/// Local dictation history, AES-GCM encrypted on disk with a key held in the
/// Keychain. Disable entirely in Settings > History for maximum privacy.
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []

    private let fileURL = SettingsStore.directory.appendingPathComponent("history.enc")
    private let key = Keychain.historyKey()
    private let queue = DispatchQueue(label: "com.stefanoswald.whispy.history")

    init() {
        load()
    }

    func add(_ entry: HistoryEntry, limit: Int) {
        DispatchQueue.main.async {
            self.entries.insert(entry, at: 0)
            if self.entries.count > limit {
                self.entries.removeLast(self.entries.count - limit)
            }
            self.persist()
        }
    }

    func delete(_ entry: HistoryEntry) {
        DispatchQueue.main.async {
            self.entries.removeAll { $0.id == entry.id }
            self.persist()
        }
    }

    func clearAll() {
        DispatchQueue.main.async {
            self.entries.removeAll()
            try? FileManager.default.removeItem(at: self.fileURL)
        }
    }

    func search(_ query: String) -> [HistoryEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return entries }
        return entries.filter {
            $0.cleanedText.localizedCaseInsensitiveContains(q)
                || $0.rawText.localizedCaseInsensitiveContains(q)
                || ($0.appName?.localizedCaseInsensitiveContains(q) ?? false)
        }
    }

    // MARK: - Persistence

    private func load() {
        guard let sealed = try? Data(contentsOf: fileURL),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: key),
              let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: plain) else {
            return
        }
        entries = decoded
    }

    private func persist() {
        let snapshot = entries
        let url = fileURL
        let key = key
        queue.async {
            guard let plain = try? JSONEncoder().encode(snapshot),
                  let box = try? AES.GCM.seal(plain, using: key),
                  let combined = box.combined else { return }
            try? combined.write(to: url, options: .atomic)
        }
    }
}
