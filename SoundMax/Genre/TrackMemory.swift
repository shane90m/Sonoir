import Foundation

/// Remembers what SoundMax worked out for each Spotify track, so a replayed song gets its
/// finished EQ straight away and genre lookups survive restarts.
/// Stored as one small JSON file (about 150 bytes per track, so 10,000 tracks is ~1.5 MB).
final class TrackMemory {
    /// What a track sounds like before EQ: level per band relative to the mids.
    struct Fingerprint: Codable {
        var levels: [Float]
        var frames: Int          // how much non-silent audio went into it
        var plays: Int = 1

        /// About 75 s of audio: enough that an intro doesn't stand for the whole song.
        static let completeFrames = 450
        var isComplete: Bool { frames >= Self.completeFrames }

        /// Combines what was stored with what was just heard. A much longer listen replaces it,
        /// a similar one is averaged in, and a shorter one (a skip) changes nothing.
        static func merge(_ old: Fingerprint?, levels: [Float], frames: Int) -> Fingerprint {
            guard let old, old.levels.count == 10 else { return Fingerprint(levels: levels, frames: frames) }
            if Float(frames) >= Float(old.frames) * 1.25 {
                return Fingerprint(levels: levels, frames: frames, plays: old.plays + 1)
            }
            guard Float(frames) >= Float(old.frames) * 0.8 else { return old }
            let weight = 1 / Float(min(old.plays + 1, 4))
            return Fingerprint(levels: zip(old.levels, levels).map { $0 + ($1 - $0) * weight },
                               frames: max(old.frames, frames), plays: old.plays + 1)
        }
    }

    // New fields must be Optional: a missing non-optional key would make the whole file unreadable.
    struct Entry: Codable {
        var fingerprint: Fingerprint?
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
        guard let data = try? Data(contentsOf: url) else { return }
        // Keep one copy of the file as it was before v11 touched it.
        let backup = folder.appendingPathComponent("track-memory.before-v11.json")
        if !FileManager.default.fileExists(atPath: backup.path) {
            try? data.write(to: backup)
        }
        if let loaded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            entries = loaded
        } else {
            // Unreadable: set it aside rather than overwrite it.
            try? data.write(to: folder.appendingPathComponent("track-memory.unreadable.json"))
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

    func fingerprint(trackID: String) -> Fingerprint? {
        lock.lock(); defer { lock.unlock() }
        guard let value = entries[trackID]?.fingerprint, value.levels.count == 10 else { return nil }
        return value
    }

    func setFingerprint(_ fingerprint: Fingerprint, trackID: String) {
        mutate(trackID) { $0.fingerprint = fingerprint }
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

