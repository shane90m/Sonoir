#!/bin/bash
# Exercise the production watchdog without intercepting real media keys.
set -eu
cd "$(dirname "$0")/.."
mkdir -p build
dir=$(mktemp -d "$PWD/build/keys.XXXXXX")
trap 'rm -rf "$dir"' EXIT
sed -n '1,/^final class PlayerPanel/{ /final class PlayerPanel/d; p; }' Sonoir/SonoirApp.swift > "$dir/Window.swift"
swiftc -module-cache-path build/cache -parse-as-library "$dir/Window.swift" Tests/SettingsWindowTests.swift -o "$dir/escape"
"$dir/escape"
cat > "$dir/main.swift" <<'SWIFT'
import AppKit
import ApplicationServices
final class EQModel {
    var volume:Float=0.5
    func toggleSoftwareMute(){volume=0}
}
enum VolumeCommand {
    case mute
    func next(_ value:Float,fine:Bool)->Float {value}
}
var clock:Double=10
final class MediaListener {
    static var enabled=true
    static var installed=0
    var active:Bool {Self.enabled}
    init(_ deliver:@escaping(VolumeCommand?,Bool)->Void){}
    func install(at:CGEventTapLocation)->Bool {Self.installed+=1; return active}
    func invalidate(){}
}
SWIFT
sed -n '/^final class VolumeKeys/,$p' Sonoir/Models/VolumeKeys.swift | sed 's/ProcessInfo.processInfo.systemUptime/clock/g' >> "$dir/main.swift"
cat >> "$dir/main.swift" <<'SWIFT'
let keys=VolumeKeys(),model=EQModel()
keys.model=model
keys.start()
precondition(keys.active)
clock=69
keys.maintain()
precondition(keys.active)
clock=70
keys.maintain()
precondition(!keys.active)
keys.start()
precondition(keys.active && MediaListener.installed==2)
MediaListener.enabled=false
keys.maintain()
MediaListener.enabled=true
precondition(!keys.active)
keys.start()
precondition(keys.active && MediaListener.installed==3)
keys.stop()
keys.maintain()
precondition(!keys.active)
print("PASS: healthy listener, quiet renewal, lost connection, restart, explicit stop")
SWIFT
swiftc -module-cache-path build/cache "$dir/main.swift" -o "$dir/keys"
"$dir/keys"
