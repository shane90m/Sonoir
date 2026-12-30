import AppKit

struct BetaRelease: Decodable {
    struct Asset: Decodable { let name, state: String }
    let tag_name: String
    let draft, prerelease: Bool
    let assets: [Asset]
    let body: String?

    var version: String { String(tag_name.dropFirst().dropLast(5)) }
    var filename: String { "Sonoir-\(version)-Beta.dmg" }
    // Only construct download links from validated numeric tags on our own repository.
    var download: URL {
        URL(string: "https://github.com/shane90m/Sonoir/releases/download/\(tag_name)/\(filename)")!
    }

    static func latest(_ data: Data, after current: String) throws -> BetaRelease? {
        try JSONDecoder().decode([BetaRelease].self, from: data).filter { release in
            !release.draft && release.prerelease &&
            release.tag_name.range(of: #"\Av[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}-beta\z"#, options: .regularExpression) != nil &&
            release.version.compare(current, options: .numeric) == .orderedDescending &&
            release.assets.contains { $0.name == release.filename && $0.state == "uploaded" }
        }.max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
    }

    static func fetch() async throws -> Data {
        let feed = URL(string: "https://api.github.com/repos/shane90m/Sonoir/releases?per_page=100")!
        var request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("Sonoir-Beta", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

@MainActor
final class BetaUpdates {
    static let shared = BetaUpdates()
    private let defaults: UserDefaults
    private var checking = false
    private var manual = false
    private let nextKey = "betaNextReminder"
    private let skipKey = "betaSkippedVersion"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func start() {
        Task {
            while !Task.isCancelled {
                await check()
                try? await Task.sleep(nanoseconds: 86_400_000_000_000)
            }
        }
    }

    func checkNow() { Task { await check(requested: true) } }

    func check(requested: Bool = false, current: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
               fetch: () async throws -> Data = BetaRelease.fetch,
               present: @MainActor (NSAlert) -> NSApplication.ModalResponse = { alert in
                   NSApp.activate(ignoringOtherApps: true)
                   return alert.runModal()
               }, open: @MainActor (URL) -> Void = { _ = NSWorkspace.shared.open($0) }) async {
        if requested { manual = true }
        guard !checking else { return }
        checking = true
        defer { checking = false; manual = false }
        func enabled() -> Bool { defaults.object(forKey: "betaAutomaticChecks") as? Bool ?? true }
        guard manual || enabled() else { return }
        let alert = NSAlert()
        do {
            let data = try await fetch()
            guard manual || enabled() else { return }
            guard !current.isEmpty else { throw URLError(.cannotParseResponse) }
            if let release = try BetaRelease.latest(data, after: current) {
                if !manual {
                    if defaults.string(forKey: skipKey) == release.version { return }
                    if let reminder = defaults.dictionary(forKey: nextKey),
                       reminder["version"] as? String == release.version,
                       let date = reminder["date"] as? Date, date > Date() { return }
                }
                alert.messageText = "Sonoir Beta \(release.version) is available"
                let notes = (release.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                alert.informativeText = String(notes.prefix(420)) + "\n\nPause playback and quit Sonoir Beta before replacing it in Applications."
                alert.addButton(withTitle: "Download Update")
                alert.addButton(withTitle: "Remind Me Later").keyEquivalent = "\u{1b}"
                alert.addButton(withTitle: "Skip This Version")
                let choice = present(alert)
                if choice == .alertThirdButtonReturn {
                    defaults.set(release.version, forKey: skipKey)
                } else {
                    defaults.removeObject(forKey: skipKey)
                    defaults.set(["version": release.version, "date": Date().addingTimeInterval(86400)], forKey: nextKey)
                    if choice == .alertFirstButtonReturn { open(release.download) }
                }
                return
            }
            alert.messageText = "Sonoir Beta \(current) is up to date"
        } catch {
            alert.messageText = "Couldn’t check for updates"
            alert.informativeText = "Check your connection and try GitHub again later."
        }
        if manual { _ = present(alert) }
    }
}
