import Foundation
import SwiftUI
import Combine

/// Watches Spotify, works out the right curve for each track, and fades the EQ to it.
/// Order of decision: playlist rule → ListenBrainz track tags → Discogs styles → MusicBrainz artist tags → your normal device profile.
final class GenreRouter: ObservableObject {
    // Settings (persisted)
    @Published var enabled: Bool = false {
        didSet {
            defaults.set(enabled, forKey: Keys.enabled)
            eqModel.pauseSaving = enabled
            if !enabled {
                finishMeasuring()
                track = nil
                matchSource = nil
                activity = .none
                temporarilyAdjusted = false
                adjustmentCleared = false
            }
            updateAnalyzerActive()
            if enabled { refreshNow() } else { returnToDefault(reason: "Auto EQ off") }
        }
    }
    @Published var clientID: String = "" {
        didSet {
            defaults.set(clientID, forKey: Keys.clientID)
            spotify.clientID = clientID
        }
    }

    /// ListenBrainz user token (kept in the keychain).
    @Published var listenBrainzToken: String = "" {
        didSet {
            let token = listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.isEmpty { Keychain.delete("listenbrainz_token") } else { Keychain.save("listenbrainz_token", token) }
        }
    }

    /// Discogs personal token (kept in the keychain). Best source for niche electronic music.
    @Published var discogsToken: String = "" {
        didSet {
            let token = discogsToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if token.isEmpty { Keychain.delete("discogs_token") } else { Keychain.save("discogs_token", token) }
        }
    }

    /// Measure each track and nudge the curve to suit that recording.
    @Published var adaptiveEnabled: Bool = true {
        didSet {
            defaults.set(adaptiveEnabled, forKey: Keys.adaptive)
            updateAnalyzerActive()
            if adaptiveEnabled {
                restartAdaptiveForCurrentTrack()
            } else if let base = baseGains {
                applyCorrection(AdaptiveReferences.zeros, base: base, note: "", duration: 1.2, then: .curveApplied)
            }
        }
    }
    @Published var adaptiveNote = ""
    @Published var learnedSummary = ""

    // State shown in the UI
    @Published var isConnected = false
    @Published var isConnecting = false
    @Published var status = "Off"
    @Published var lastError: String?
    @Published var activeCurve: EQCurve?

    // Read-only values for the main panel. Set on the main thread only; no effect on the sound.
    struct TrackDisplay: Equatable {
        var id: String
        var title: String
        var artist: String
        var artworkURL: URL?
    }
    enum Activity {
        case none, identifying, matching, curveApplied, learning, fineTuning, remembered, systemAudio
    }
    @Published private(set) var track: TrackDisplay?
    @Published private(set) var activity: Activity = .none
    @Published private(set) var matchSource: String?
    /// The user changed the EQ while Auto EQ is on, and it is still in place.
    @Published private(set) var temporarilyAdjusted = false
    /// Why the last Spotify Web API check failed; nil while it is working.
    @Published private(set) var spotifyProblem: String?
    /// True for a few seconds after an automatic change has replaced that adjustment.
    @Published private(set) var adjustmentCleared = false
    private var clearedGeneration = 0
    /// The curve chosen for this track, before the per-track correction.
    @Published private(set) var baseGains: [Float]?
    @Published var playlistNames: [String] = []
    @Published var showingSettings = false
    @Published var editingCurve: EQCurve = .house
    @Published private(set) var mapping: [String: String] = [:]   // lowercased playlist name -> rule
    @Published private(set) var curves: [String: [Float]] = [:]   // curve rawValue -> gains
    @Published private(set) var fallbacks: [String: String] = [:] // lowercased playlist name -> curve rawValue

    private let eqModel: EQModel
    private let analyzer: SpectrumAnalyzer
    private var references = AdaptiveReferences.load()
    private var correction = AdaptiveReferences.zeros
    private var adaptiveKey = "default"
    private var adaptiveGeneration = 0
    private var spotifyPlaying = false
    private var lastSpotifyActivity = Date.distantPast
    private var continuousTimer: Timer?
    private let spotify = SpotifyClient()
    private let defaults = UserDefaults.standard
    private var playlistIDToName: [String: String] = [:]
    private var lastPlaylistFetch = Date.distantPast
    private var lastTrackURI = ""
    private var requestGeneration = 0
    private let memory = TrackMemory()
    private var measuringID: String?               // the Spotify track the analyser is currently hearing
    private var measuringKey: String?              // its curve, once chosen
    private var currentTrackID: String?
    private var fadeTimer: Timer?
    private var spotifyObserver: NSObjectProtocol?
    private var pollTimer: Timer?

    private enum Keys {
        static let enabled = "genre_enabled"
        static let clientID = "genre_spotify_client_id"
        static let mapping = "genre_playlist_mapping"
        static let curves = "genre_curves"
        static let adaptive = "genre_adaptive"
        static let fallbacks = "genre_playlist_fallbacks"
    }

    init(eqModel: EQModel, analyzer: SpectrumAnalyzer) {
        self.eqModel = eqModel
        self.analyzer = analyzer

        // Property observers don't fire during init, so these just load.
        enabled = defaults.bool(forKey: Keys.enabled)
        eqModel.pauseSaving = enabled
        adaptiveEnabled = defaults.object(forKey: Keys.adaptive) as? Bool ?? true
        analyzer.isActive = enabled && adaptiveEnabled
        clientID = defaults.string(forKey: Keys.clientID) ?? ""
        listenBrainzToken = Keychain.read("listenbrainz_token") ?? ""
        discogsToken = Keychain.read("discogs_token") ?? ""
        spotify.clientID = clientID
        isConnected = spotify.hasRefreshToken

        mapping = Self.loadJSON([String: String].self, key: Keys.mapping)
            ?? Dictionary(uniqueKeysWithValues: PlaylistRule.defaults.map { ($0.name.lowercased(), $0.rule) })
        curves = Self.loadJSON([String: [Float]].self, key: Keys.curves)
            ?? Dictionary(uniqueKeysWithValues: EQCurve.allCases.map { ($0.rawValue, $0.defaultGains) })
        fallbacks = Self.loadJSON([String: String].self, key: Keys.fallbacks) ?? PlaylistRule.defaultFallbacks
        playlistNames = PlaylistRule.defaults.map { $0.name }

        // Spotify's desktop app announces every play/pause/track change.
        spotifyObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            self?.handleSpotifyNotification(note)
        }

        // Backup in case a track-change announcement is missed.
        let poll = Timer(timeInterval: 10.0, repeats: true) { [weak self] _ in
            self?.pollForTrackChange()
        }
        RunLoop.main.add(poll, forMode: .common)
        pollTimer = poll

        // Adaptive EQ for audio that isn't from Spotify (Chrome, YouTube…).
        let continuous = Timer(timeInterval: 20.0, repeats: true) { [weak self] _ in
            self?.continuousTick()
        }
        RunLoop.main.add(continuous, forMode: .common)
        continuousTimer = continuous
        updateLearnedSummary()

        if enabled {
            status = "Waiting for Spotify…"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.loadPlaylists(force: true)
                self?.refreshNow()
            }
        }
    }

    deinit {
        pollTimer?.invalidate()
        continuousTimer?.invalidate()
        if let observer = spotifyObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    // MARK: - Spotify connection

    func connectOrDisconnect() {
        if isConnected {
            spotify.disconnect()
            isConnected = false
            status = enabled ? "Spotify disconnected — using genre tags only" : "Off"
            return
        }
        isConnecting = true
        lastError = nil
        Task {
            do {
                try await spotify.connect()
                await MainActor.run {
                    self.isConnecting = false
                    self.isConnected = true
                    self.loadPlaylists(force: true)
                    self.refreshNow()
                }
            } catch {
                await MainActor.run {
                    self.isConnecting = false
                    self.lastError = error.localizedDescription
                }
            }
        }
    }

    func loadPlaylists(force: Bool = false) {
        guard isConnected else { return }
        guard force || Date().timeIntervalSince(lastPlaylistFetch) > 60 else { return }
        lastPlaylistFetch = Date()
        Task {
            do {
                let lists = try await spotify.myPlaylists()
                await MainActor.run {
                    self.playlistIDToName = lists
                    var names = Set(lists.values)
                    // Keep your configured playlists visible even if not returned.
                    for entry in PlaylistRule.defaults { names.insert(entry.name) }
                    self.playlistNames = names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                }
            } catch {
                await MainActor.run { self.lastError = error.localizedDescription }
            }
        }
    }

    // MARK: - Track changes

    private func handleSpotifyNotification(_ note: Notification) {
        guard enabled else { return }
        let info = note.userInfo ?? [:]
        let state = info["Player State"] as? String ?? ""
        let trackURI = info["Track ID"] as? String ?? ""
        spotifyPlaying = (state == "Playing")
        lastSpotifyActivity = Date()
        // Don't let other audio (a video while Spotify is paused) into this track's measurement.
        if measuringID != nil { analyzer.isActive = spotifyPlaying && adaptiveEnabled }
        guard state == "Playing", !trackURI.isEmpty, trackURI != lastTrackURI else { return }
        lastTrackURI = trackURI
        let trackID = trackURI.components(separatedBy: ":").last ?? trackURI
        let artist = info["Artist"] as? String ?? ""
        let title = info["Name"] as? String ?? ""
        evaluate(trackID: trackID, artist: artist, title: title)
    }

    private func pollForTrackChange() {
        guard enabled, isConnected else { return }
        Task {
            let playing: SpotifyNowPlaying?
            do {
                playing = try await spotify.currentlyPlaying()
                await MainActor.run { self.spotifyProblem = nil }
            } catch {
                let message = error.localizedDescription
                await MainActor.run { self.spotifyProblem = message }
                return
            }
            guard let now = playing, now.isPlaying else { return }
            let uri = "spotify:track:\(now.trackID)"
            await MainActor.run {
                self.spotifyPlaying = true
                self.lastSpotifyActivity = Date()
                self.updateAnalyzerActive()
                self.setArtwork(now.artworkURL, trackID: now.trackID)
                guard uri != self.lastTrackURI else { return }
                self.lastTrackURI = uri
                self.evaluate(trackID: now.trackID, artist: now.artistName, title: now.trackName)
            }
        }
    }

    /// Re-check what's playing now (used when turning on, or after connecting).
    func refreshNow() {
        guard enabled else { return }
        guard isConnected else {
            status = "Waiting for next track…"
            return
        }
        Task {
            guard let now = try? await spotify.currentlyPlaying(), now.isPlaying else {
                await MainActor.run { self.status = "Waiting for Spotify to play…" }
                return
            }
            await MainActor.run {
                self.spotifyPlaying = true
                self.lastSpotifyActivity = Date()
                self.lastTrackURI = "spotify:track:\(now.trackID)"
                self.evaluate(trackID: now.trackID, artist: now.artistName, title: now.trackName)
            }
        }
    }

    private func evaluate(trackID: String, artist: String, title: String) {
        requestGeneration += 1
        let generation = requestGeneration
        if trackID != measuringID {
            // Save what was heard of the last track, and start listening to this one from its
            // first second, without waiting for the genre lookup.
            finishMeasuring()
            adaptiveGeneration += 1          // cancels the last track's pending checks
            updateAnalyzerActive()
            analyzer.reset()
            measuringID = trackID
        }
        currentTrackID = trackID
        if track?.id != trackID {
            track = TrackDisplay(id: trackID, title: title, artist: artist, artworkURL: nil)
            // Cover from the public lookup, so artwork doesn't depend on the sign-in.
            Task {
                let cover = await SpotifyClient.publicCover(trackID: trackID)
                await MainActor.run { self.setArtwork(cover, trackID: trackID) }
            }
        }
        matchSource = nil
        activity = .identifying
        let connected = isConnected
        let mappingSnapshot = mapping
        let fallbackSnapshot = fallbacks
        let lbToken = listenBrainzToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let discogsKey = discogsToken.trimmingCharacters(in: .whitespacesAndNewlines)
        status = "Checking \(artist)…"

        Task {
            // 1. Which playlist is this playing from?
            var playlistID: String?
            if connected {
                try? await Task.sleep(nanoseconds: 600_000_000)
                for _ in 0..<3 {
                    if let now = try? await self.spotify.currentlyPlaying(), now.trackID == trackID {
                        playlistID = now.playlistID
                        await MainActor.run { self.setArtwork(now.artworkURL, trackID: trackID) }
                        break
                    }
                    try? await Task.sleep(nanoseconds: 800_000_000)
                }
            }

            var playlistName: String?
            if let id = playlistID {
                playlistName = await self.playlistName(for: id)
            }

            if let name = playlistName {
                let rule = mappingSnapshot[name.lowercased()] ?? PlaylistRule.byGenre
                if rule == PlaylistRule.ignore {
                    await self.finish(generation: generation, curve: nil, reason: name, source: "Playlist")
                    return
                }
                if let curve = EQCurve(rawValue: rule) {
                    await self.finish(generation: generation, curve: curve, reason: name, source: "Playlist")
                    return
                }
            }

            // 2. Per-track genre tags: ListenBrainz (track + album + artist), Discogs (release styles),
            //    then MusicBrainz (artist).
            var seenTags: [String] = []
            await MainActor.run {
                if generation == self.requestGeneration, self.enabled { self.activity = .matching }
            }
            if !artist.isEmpty {
                if !lbToken.isEmpty {
                    var tags = self.memory.tags(trackID: trackID, source: "lb") ?? []
                    if tags.isEmpty {
                        tags = await ListenBrainz.genreTags(artist: artist, title: title, token: lbToken)
                        self.memory.setTags(tags, trackID: trackID, source: "lb")
                    }
                    seenTags = tags
                    if let match = GenreRules.curve(forTags: tags) {
                        await self.finish(generation: generation, curve: match.curve, reason: "\(artist) · \(match.tag)", source: "Genre")
                        return
                    }
                }
                if !discogsKey.isEmpty {
                    var styles = self.memory.tags(trackID: trackID, source: "discogs") ?? []
                    if styles.isEmpty {
                        styles = await Discogs.genreTags(artist: artist, title: title, token: discogsKey)
                        self.memory.setTags(styles, trackID: trackID, source: "discogs")
                    }
                    if seenTags.isEmpty { seenTags = styles }
                    if let match = GenreRules.curve(forTags: styles) {
                        await self.finish(generation: generation, curve: match.curve,
                                          reason: "\(artist) · \(match.tag) (Discogs)", source: "Genre")
                        return
                    }
                }
                var artistTags = self.memory.tags(trackID: trackID, source: "mb") ?? []
                if artistTags.isEmpty {
                    artistTags = await MusicBrainz.genreTags(artist: artist)
                    self.memory.setTags(artistTags, trackID: trackID, source: "mb")
                }
                if seenTags.isEmpty { seenTags = artistTags }
                if let match = GenreRules.curve(forTags: artistTags) {
                    await self.finish(generation: generation, curve: match.curve, reason: "\(artist) · \(match.tag)", source: "Genre")
                    return
                }
            }

            // 3. Nothing matched: use the playlist's fallback curve if it has one.
            let shown = seenTags.prefix(4).joined(separator: ", ")
            if let name = playlistName,
               let raw = fallbackSnapshot[name.lowercased()],
               let curve = EQCurve(rawValue: raw) {
                let why = shown.isEmpty ? "no tags for \(artist)" : "no match (\(shown))"
                await self.finish(generation: generation, curve: curve, reason: "\(name) fallback · \(why)", source: "Playlist fallback")
                return
            }
            await self.finish(generation: generation, curve: nil,
                              reason: shown.isEmpty ? "no tags found for \(artist)" : "no match for \(artist) (\(shown))")
        }
    }

    private func playlistName(for id: String) async -> String? {
        let cached = await MainActor.run { self.playlistIDToName[id] }
        if let cached { return cached }
        // Unknown playlist: refresh the list once and try again.
        if let lists = try? await spotify.myPlaylists() {
            await MainActor.run { self.playlistIDToName = lists }
            return lists[id]
        }
        return nil
    }

    private func finish(generation: Int, curve: EQCurve?, reason: String, source: String? = nil) async {
        await MainActor.run {
            guard generation == self.requestGeneration, self.enabled else { return }
            self.matchSource = source
            if let curve {
                self.activeCurve = curve
                self.status = "\(curve.title) — \(reason)"
                self.setBase(self.gains(for: curve), key: curve.rawValue, perTrack: true)
            } else {
                self.returnToDefault(reason: reason)
            }
        }
    }

    // MARK: - Applying curves

    private func returnToDefault(reason: String) {
        activeCurve = nil
        status = enabled ? "Normal curve — \(reason)" : "Off"
        let gains = deviceDefaultGains() ?? zip(eqModel.bands, correction).map { $0 - $1 }
        setBase(gains, key: "default", perTrack: enabled)
        if !enabled { adaptiveNote = "" }
    }

    // MARK: - Adaptive (per-track) correction

    private func updateAnalyzerActive() {
        analyzer.isActive = enabled && adaptiveEnabled
    }

    /// New base curve for a new track: drop the old correction, then measure this track.
    private func setBase(_ gains: [Float], key: String, perTrack: Bool) {
        baseGains = gains
        adaptiveKey = key
        correction = AdaptiveReferences.zeros
        adaptiveGeneration += 1
        activity = enabled ? .matching : .none
        fade(to: gains) { [weak self] in
            guard let self, self.activity == .matching else { return }
            self.activity = .curveApplied
        }
        guard perTrack, enabled, adaptiveEnabled else {
            if !adaptiveEnabled { adaptiveNote = "" }
            return
        }
        let id = currentTrackID
        if let id {
            measuringID = id
            measuringKey = key
        }

        // Heard enough of it before: work the correction out again from the stored fingerprint,
        // against what has been learned since, and hold it steady for the whole song.
        if let id, let stored = memory.fingerprint(trackID: id), stored.isComplete,
           references.hasReference(for: key) {
            let result = references.correction(for: stored.levels, key: key, learn: false)
            let note = result.note.replacingOccurrences(of: "Adaptive:", with: "Adaptive (from past plays):")
            applyCorrection(result.correction, base: gains, note: note, duration: 2.0, then: .remembered)
            return
        }
        // Saved by v10, no full fingerprint yet: use its saved EQ and measure quietly.
        if let id, let saved = memory.correction(trackID: id, key: key) {
            let note = AdaptiveReferences.describe(saved).replacingOccurrences(of: "Adaptive:", with: "Adaptive (remembered):")
            applyCorrection(saved, base: gains, note: note, duration: 2.0, then: .remembered)
            return
        }
        adaptiveNote = "Adaptive: listening…"
        scheduleCheckpoint(generation: adaptiveGeneration, key: key, after: 12, trackStart: Date())
    }

    /// Stores the fingerprint of the track that just ended, and learns from it once.
    private func finishMeasuring() {
        guard let id = measuringID else { return }
        let key = measuringKey
        measuringID = nil
        measuringKey = nil
        guard adaptiveEnabled else { return }

        let snapshot = analyzer.snapshot()
        guard snapshot.frames >= 40 else { return }          // under ~7 s: ignore
        let merged = TrackMemory.Fingerprint.merge(memory.fingerprint(trackID: id),
                                                   levels: AdaptiveReferences.relative(snapshot.levels),
                                                   frames: snapshot.frames)
        memory.setFingerprint(merged, trackID: id)

        guard let key else { return }
        // Skipped tracks don't shape the references; each track counts once.
        let learn = merged.isComplete && !memory.isLearned(trackID: id)
        let result = references.correction(for: merged.levels, key: key, learn: learn)
        if references.hasReference(for: key), merged.isComplete {
            memory.setCorrection(result.correction, trackID: id, key: key)
        }
        if learn {
            references.save()
            memory.markLearned(trackID: id)
            updateLearnedSummary()
        }
    }

    private func restartAdaptiveForCurrentTrack() {
        guard enabled, let base = baseGains else { return }
        setBase(base, key: adaptiveKey, perTrack: adaptiveKey != "browser")
    }

    /// A new or barely-heard track is checked at 12 s and then every 30 s until it ends.
    /// The analyser keeps accumulating, so each check covers everything heard so far.
    /// Electronic tracks often open with beats and no bassline, so bass boosts wait until 1:15.
    private func scheduleCheckpoint(generation: Int, key: String, after delay: TimeInterval, trackStart: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self,
                  generation == self.adaptiveGeneration,
                  self.enabled, self.adaptiveEnabled,
                  let base = self.baseGains else { return }
            let elapsed = Date().timeIntervalSince(trackStart)
            guard elapsed < 20 * 60 else { return }          // long mixes: stop after 20 minutes
            self.scheduleCheckpoint(generation: generation, key: key, after: 30, trackStart: trackStart)

            // Need ~7 s of actual (non-silent) audio before judging anything.
            let snapshot = self.analyzer.snapshot()
            guard snapshot.frames >= 40 else { return }

            // "Learning" is only claimed once real (non-silent) audio has been measured.
            if self.activity == .curveApplied { self.activity = .learning }
            let result = self.references.correction(for: snapshot.levels, key: key, learn: false)
            var target = result.correction
            var note = result.note
            let electronic: Set<String> = [EQCurve.house.rawValue, EQCurve.deepHouse.rawValue, EQCurve.bassMusic.rawValue]
            if electronic.contains(key), elapsed < 75, self.references.hasReference(for: key) {
                for band in 0..<3 { target[band] = min(0, target[band]) }
                note = AdaptiveReferences.describe(target)
            }

            // Only move the EQ when the estimate has really changed, and glide slowly mid-track.
            let biggestChange = zip(target, self.correction).map { abs($0 - $1) }.max() ?? 0
            let firstMove = self.correction == AdaptiveReferences.zeros
            if biggestChange >= 0.5 {
                self.applyCorrection(target, base: base, note: note, duration: firstMove ? 2.0 : 5.0, then: .learning)
            } else {
                self.adaptiveNote = note
            }
        }
    }

    private func applyCorrection(_ newCorrection: [Float], base: [Float], note: String, duration: Double,
                                 then finished: Activity) {
        correction = newCorrection
        adaptiveNote = note
        let target = zip(base, newCorrection).map { max(-12, min(12, $0 + $1)) }
        activity = finished == .remembered ? .matching : .fineTuning
        fade(to: target, duration: duration) { [weak self] in self?.activity = finished }
    }

    /// Non-Spotify audio has no track changes to hook into, so re-measure every 20 s
    /// and only move the EQ when the sound has clearly changed (≥1 dB in some band).
    private func continuousTick() {
        guard enabled, adaptiveEnabled else { return }
        guard !spotifyPlaying, Date().timeIntervalSince(lastSpotifyActivity) > 20 else { return }

        if adaptiveKey != "browser" || baseGains == nil {
            finishMeasuring()
            updateAnalyzerActive()
            activeCurve = nil
            currentTrackID = nil
            track = nil
            matchSource = nil
            status = "Normal curve — not playing from Spotify"
            lastTrackURI = ""      // so resuming Spotify re-applies the right curve
            setBase(deviceDefaultGains() ?? eqModel.bands, key: "browser", perTrack: false)
            analyzer.reset()
            adaptiveNote = "Adaptive: listening…"
            return
        }

        let snapshot = analyzer.snapshot()
        guard snapshot.frames >= 60, let base = baseGains else { return }
        analyzer.reset()
        // Compare against your overall library; don't learn from browser audio (could be speech).
        let result = references.correction(for: snapshot.levels, key: AdaptiveReferences.globalKey, learn: false)
        let change = zip(result.correction, correction).map { abs($0 - $1) }.max() ?? 0
        if change < 1.0 { activity = .systemAudio }
        if change >= 1.0 {
            applyCorrection(result.correction, base: base, note: result.note, duration: 3.0, then: .systemAudio)
        } else if adaptiveNote == "Adaptive: listening…" {
            adaptiveNote = result.note
        }
    }

    private func updateLearnedSummary() {
        let total = references.totalTracks
        guard total > 0 else {
            learnedSummary = "Nothing learned yet. It needs \(AdaptiveReferences.minTracks) tracks to start."
            return
        }
        let perCurve = EQCurve.allCases.compactMap { curve -> String? in
            let n = references.count(for: curve.rawValue)
            return n > 0 ? "\(curve.title) \(n)" : nil
        }
        learnedSummary = "Learned from \(total) tracks" + (perCurve.isEmpty ? "" : ": " + perCurve.joined(separator: ", "))
            + " · \(memory.count) tracks remembered"
    }

    func resetLearning() {
        finishMeasuring()
        references.reset()
        memory.clearLearning()
        updateLearnedSummary()
        restartAdaptiveForCurrentTrack()
    }

    /// Your normal curve = the profile saved for the current output (e.g. LG ULTRAFINE).
    private func deviceDefaultGains() -> [Float]? {
        guard let uid = eqModel.currentDeviceUID,
              let profile = DeviceProfileManager.shared.profile(for: uid) else { return nil }
        return profile.eqBands.map { Float($0) }
    }

    func gains(for curve: EQCurve) -> [Float] {
        let stored = curves[curve.rawValue] ?? curve.defaultGains
        return stored.count == 10 ? stored : curve.defaultGains
    }

    /// Glides the sliders to the new curve over ~1.2s so there's no click or jump.
    private func fade(to target: [Float], duration: Double = 1.2, completion: (() -> Void)? = nil) {
        fadeTimer?.invalidate()
        let start = eqModel.bands
        if temporarilyAdjusted {
            temporarilyAdjusted = false
            let moves = zip(start, target).contains { abs($0 - $1) >= 0.05 }
            if enabled, moves { showAdjustmentCleared() }
        }
        guard start.count == target.count else {
            eqModel.applyAutomatic(target)
            completion?()
            return
        }
        if zip(start, target).allSatisfy({ abs($0 - $1) < 0.01 }) {
            completion?()
            return
        }

        let steps = 24
        var step = 0
        let timer = Timer(timeInterval: duration / Double(steps), repeats: true) { [weak self] timer in
            step += 1
            let fraction = Float(step) / Float(steps)
            let bands = zip(start, target).map { $0 + ($1 - $0) * fraction }
            self?.eqModel.applyAutomatic(bands)
            if step >= steps {
                timer.invalidate()
                completion?()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    // MARK: - Editing

    /// The user moved a band, or picked a preset: stop any glide so it doesn't pull against them.
    /// As before, the next track (or a later adaptive change) takes over again.
    func userDidAdjust() {
        fadeTimer?.invalidate()
        guard enabled else { return }
        temporarilyAdjusted = true
        adjustmentCleared = false
    }

    private func showAdjustmentCleared() {
        adjustmentCleared = true
        clearedGeneration += 1
        let generation = clearedGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            guard let self, generation == self.clearedGeneration else { return }
            self.adjustmentCleared = false
        }
    }

    private func setArtwork(_ url: URL?, trackID: String) {
        // First address wins, so the same cover doesn't fade in twice.
        guard let url, track?.id == trackID, track?.artworkURL == nil else { return }
        track?.artworkURL = url
    }

    func rule(forPlaylist name: String) -> String {
        mapping[name.lowercased()] ?? PlaylistRule.byGenre
    }

    func setRule(_ rule: String, forPlaylist name: String) {
        mapping[name.lowercased()] = rule
        Self.saveJSON(mapping, key: Keys.mapping)
        refreshNow()
    }

    func ruleBinding(for name: String) -> Binding<String> {
        Binding(
            get: { self.rule(forPlaylist: name) },
            set: { self.setRule($0, forPlaylist: name) }
        )
    }

    func fallbackBinding(for name: String) -> Binding<String> {
        Binding(
            get: { self.fallbacks[name.lowercased()] ?? PlaylistRule.ignore },
            set: { value in
                if value == PlaylistRule.ignore {
                    self.fallbacks.removeValue(forKey: name.lowercased())
                } else {
                    self.fallbacks[name.lowercased()] = value
                }
                Self.saveJSON(self.fallbacks, key: Keys.fallbacks)
                self.refreshNow()
            }
        )
    }

    func loadCurveIntoSliders() {
        fadeTimer?.invalidate()
        // Editing a curve: stop any pending per-track correction so it doesn't land mid-edit.
        adaptiveGeneration += 1
        correction = AdaptiveReferences.zeros
        adaptiveNote = "Editing \(editingCurve.title)"
        userDidAdjust()
        eqModel.applyAutomatic(gains(for: editingCurve))
    }

    func saveSlidersToCurve() {
        // Save the curve itself, without any per-track correction on top.
        curves[editingCurve.rawValue] = zip(eqModel.bands, correction).map { $0 - $1 }
        Self.saveJSON(curves, key: Keys.curves)
        if activeCurve == editingCurve { status = "\(editingCurve.title) — saved" }
    }

    func resetCurves() {
        curves = Dictionary(uniqueKeysWithValues: EQCurve.allCases.map { ($0.rawValue, $0.defaultGains) })
        Self.saveJSON(curves, key: Keys.curves)
    }

    // MARK: - Persistence helpers

    private static func loadJSON<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func saveJSON<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

