import Foundation

/// Remembers what SoundMax worked out for each Spotify track, so a replayed song gets its
/// finished EQ straight away and genre lookups survive restarts.
/// Stored as one small JSON file (about 150 bytes per track, so 10,000 tracks is ~1.5 MB).
final class TrackMemory {
    struct Entry: Codable {
        var tags: [String: [String]] = [:]          // source ("lb", "discogs", "mb") -> genre tags
        var corrections: [String: [Float]] = [:]    // curve key -> finished adaptive correction
        var learned = false                         // already counted in the learned references
        var lastSeen = Date()
    }

    private static let maxEntries = 20_000

    private var entries: [String: Entry] = [:]
    private let lock = NSLock()
    private let url: URL
    private let queue = DispatchQueue(label: "soundmax.trackmemory", qos: .utility)
    private var pendingSave: DispatchWorkItem?

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let folder = base.appendingPathComponent("SoundMax", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("track-memory.json")
        if let data = try? Data(contentsOf: url),
           let loaded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = loaded
        }
    }

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return entries.count
    }

    func tags(trackID: String, source: String) -> [String]? {
        lock.lock(); defer { lock.unlock() }
        guard let tags = entries[trackID]?.tags[source], !tags.isEmpty else { return nil }
        return tags
    }

    func setTags(_ tags: [String], trackID: String, source: String) {
        guard !tags.isEmpty else { return }
        mutate(trackID) { $0.tags[source] = tags }
    }

    func correction(trackID: String, key: String) -> [Float]? {
        lock.lock(); defer { lock.unlock() }
        guard let value = entries[trackID]?.corrections[key], value.count == 10 else { return nil }
        return value
    }

    func setCorrection(_ correction: [Float], trackID: String, key: String) {
        mutate(trackID) { $0.corrections[key] = correction }
    }

    func isLearned(trackID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return entries[trackID]?.learned ?? false
    }

    func markLearned(trackID: String) {
        mutate(trackID) { $0.learned = true }
    }

    /// "Reset learning": forget the finished corrections and learned flags, keep the genre tags.
    func clearLearning() {
        lock.lock()
        for key in Array(entries.keys) {
            entries[key]?.corrections = [:]
            entries[key]?.learned = false
        }
        lock.unlock()
        scheduleSave()
    }

    // MARK: - Private

    private func mutate(_ trackID: String, _ change: (inout Entry) -> Void) {
        lock.lock()
        var entry = entries[trackID] ?? Entry()
        change(&entry)
        entry.lastSeen = Date()
        entries[trackID] = entry
        lock.unlock()
        scheduleSave()
    }

    /// Writes at most every couple of seconds, off the main thread.
    private func scheduleSave() {
        lock.lock()
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeToDisk() }
        pendingSave = work
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func writeToDisk() {
        lock.lock()
        if entries.count > Self.maxEntries {
            // Keep the most recently played tracks.
            let keep = entries.sorted { $0.value.lastSeen > $1.value.lastSeen }.prefix(Self.maxEntries)
            entries = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        let snapshot = entries
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

