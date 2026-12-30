import AppKit

@main
struct BetaUpdateTests {
    @MainActor static func main() async throws {
        let current = "16.11.2"
        if CommandLine.arguments.contains("--live") {
            let data = try await BetaRelease.fetch()
            let published = try BetaRelease.latest(data, after: "16.11.1")
            print("GitHub Beta", published?.version ?? "none")
            precondition(published?.version == current)
            return
        }
        _ = NSApplication.shared
        func release(_ v: String) -> String {
            #"{"tag_name":"v\#(v)-beta","draft":false,"prerelease":true,"body":"New features","assets":[{"name":"Sonoir-\#(v)-Beta.dmg","state":"uploaded"}]}"#
        }
        let bad = release("18.0.0")
        let entries = [release("16.11.10"), release("16.11.3"), release("16.9.9"), release("17.0.0/other"),
                       bad.replacingOccurrences(of: "false", with: "true"),
                       bad.replacingOccurrences(of: "true", with: "false"),
                       bad.replacingOccurrences(of: "uploaded", with: "pending"),
                       bad.replacingOccurrences(of: "Beta.dmg", with: "Personal.zip")]
        let data = Data(("[" + entries.joined(separator: ",") + "]").utf8)
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let checker = BetaUpdates(defaults: defaults)
        var alerts = [String](), urls = [URL](), calls = 0
        func run(_ manual: Bool = false, _ reply: NSApplication.ModalResponse = .alertSecondButtonReturn,
                 _ feed: Data = data) async {
            await checker.check(requested: manual, current: current, fetch: { calls += 1; return feed },
                                present: { alerts.append($0.messageText); return reply }, open: { urls.append($0) })
        }
        await run()
        precondition(alerts == ["Sonoir Beta 16.11.10 is available"] && urls.isEmpty)
        await run()
        precondition(alerts.count == 1)
        defaults.set(["version": "16.11.10", "date": Date.distantPast], forKey: "betaNextReminder")
        await run(false, .alertThirdButtonReturn)
        await run()
        precondition(alerts.count == 2)
        await run(false, .alertSecondButtonReturn, Data("[\(release("17.0.0"))]".utf8))
        precondition(alerts.last == "Sonoir Beta 17.0.0 is available")
        defaults.set(false, forKey: "betaAutomaticChecks")
        let before = calls
        await run()
        precondition(calls == before)
        await run(true, .alertFirstButtonReturn)
        precondition(urls.map(\.absoluteString) == ["https://github.com/shane90m/Sonoir/releases/download/v16.11.10-beta/Sonoir-16.11.10-Beta.dmg"])
        defaults.set(true, forKey: "betaAutomaticChecks")
        await checker.check(current: current, fetch: { throw URLError(.notConnectedToInternet) },
                            present: { _ in fatalError("Automatic failures must be silent") })
        await run(true, .alertSecondButtonReturn, Data("invalid".utf8))
        precondition(alerts.last == "Couldn’t check for updates")
        await run(true, .alertSecondButtonReturn, Data("[\(release(current))]".utf8))
        precondition(alerts.last == "Sonoir Beta 16.11.2 is up to date")
        print("PASS Beta release selection, reminder, skip, opt-out, download and errors")
    }
}
