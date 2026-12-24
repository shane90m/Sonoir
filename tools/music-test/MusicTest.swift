// SoundMax Apple Music test. Prints what the Music app reveals about each song you play.
// Stand-alone: it does not touch SoundMax, your settings or your audio.
import AppKit

setvbuf(stdout, nil, _IOLBF, 0)   // show each line straight away, even through `tee`

let userAgent = "SoundMaxMusicTest/1.0 ( personal EQ app )"
var lastSong = ""
var songNumber = 0

/// Runs one AppleScript line against Music. Each question is asked separately, so one failing doesn't hide the rest.
func ask(_ expression: String) -> (value: NSAppleEventDescriptor?, error: String?) {
    let source = "tell application \"Music\" to return \(expression)"
    var error: NSDictionary?
    let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
    if let error {
        let number = error[NSAppleScript.errorNumber] as? Int ?? 0
        let message = error[NSAppleScript.errorMessage] as? String ?? "unknown error"
        return (nil, "\(number): \(message)")
    }
    return (result, nil)
}

func getJSON(_ url: URL) -> (status: Int, json: [String: Any]?) {
    var request = URLRequest(url: url, timeoutInterval: 15)
    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
    let done = DispatchSemaphore(value: 0)
    var status = 0
    var json: [String: Any]?
    URLSession.shared.dataTask(with: request) { data, response, _ in
        status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if let data { json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
        done.signal()
    }.resume()
    done.wait()
    return (status, json)
}

/// Looks for a cover in the free Cover Art Archive (found through MusicBrainz).
func archiveCover(artist: String, album: String) -> String {
    var name = album
    for suffix in [" - Single", " - EP"] where name.hasSuffix(suffix) {
        name.removeLast(suffix.count)
    }
    func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    var parts = URLComponents(string: "https://musicbrainz.org/ws/2/release-group/")!
    parts.queryItems = [URLQueryItem(name: "query", value: "artist:\(quoted(artist)) AND releasegroup:\(quoted(name))"),
                        URLQueryItem(name: "fmt", value: "json"),
                        URLQueryItem(name: "limit", value: "3")]
    let search = getJSON(parts.url!)
    guard search.status == 200 else { return "search failed (HTTP \(search.status))" }
    let groups = search.json?["release-groups"] as? [[String: Any]] ?? []
    for group in groups where (group["score"] as? Int ?? 0) >= 90 {
        guard let id = group["id"] as? String,
              let url = URL(string: "https://coverartarchive.org/release-group/\(id)") else { continue }
        if getJSON(url).status == 200 { return "found" }
    }
    return groups.isEmpty ? "album not found" : "no cover for this album"
}

func report(_ info: [AnyHashable: Any]) {
    let state = info["Player State"] as? String ?? "?"
    let name = info["Name"] as? String ?? ""
    let artist = info["Artist"] as? String ?? ""
    let album = info["Album"] as? String ?? ""
    let song = "\(artist)|\(album)|\(name)"
    guard state == "Playing", song != lastSong else {
        print("(announcement: \(state))")
        return
    }
    lastSong = song
    songNumber += 1

    print("\n=== Song \(songNumber): \(artist) - \(name) ===")
    print("Announcement:")
    for key in info.keys.map({ "\($0)" }).sorted() {
        // "Location" is a file path containing your user name, so only say that it exists.
        let value = key == "Location" ? "(present, hidden)" : "\(info[key] ?? "")"
        print("  \(key) = \(value)")
    }

    // Give Music a moment to settle before asking it directly.
    Thread.sleep(forTimeInterval: 1.5)
    print("Asking Music directly:")
    let title = ask("name of current track")
    print("  current track: \(title.error.map { "FAILED \($0)" } ?? title.value?.stringValue ?? "empty")")
    let art = ask("data of artwork 1 of current track")
    if let error = art.error {
        print("  artwork from Music: FAILED \(error)")
    } else {
        let usable = art.value.map { NSImage(data: $0.data) != nil } ?? false
        print("  artwork from Music: \(usable ? "found" : "no picture returned")")
    }
    let playlist = ask("name of current playlist")
    print("  playlist: \(playlist.error.map { "FAILED \($0)" } ?? playlist.value?.stringValue ?? "empty")")

    print("Cover Art Archive: \(artist.isEmpty || album.isEmpty ? "no artist or album to search" : archiveCover(artist: artist, album: album))")
}

let version = ProcessInfo.processInfo.operatingSystemVersion
print("macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion)")
print("Now play songs in the Music app. Press Control-C here when finished.")

let observer = DistributedNotificationCenter.default().addObserver(
    forName: Notification.Name("com.apple.Music.playerInfo"), object: nil, queue: .main
) { note in
    report(note.userInfo ?? [:])
}

RunLoop.main.run()
