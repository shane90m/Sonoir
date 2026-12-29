#!/usr/bin/swift
import Foundation
let root = URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
let task = Process()
task.currentDirectoryURL = root
try FileManager.default.createDirectory(at: root.appendingPathComponent("build"), withIntermediateDirectories: true)
task.executableURL = URL(fileURLWithPath:"/usr/bin/swift")
task.arguments = ["scripts/pack-icon.swift","build/Sonoir.icns","Sonoir/Assets.xcassets/AppIcon.appiconset","--catalog"]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
