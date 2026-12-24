// SoundMax tap test: checks that a Mac's sound can be captured, muted and played back
// without BlackHole (Core Audio process tap). A throwaway tool, separate from SoundMax.

import AppKit
import CoreAudio

// MARK: - Core Audio helpers

private let systemObject = AudioObjectID(kAudioObjectSystemObject)

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector,
                               mScope: kAudioObjectPropertyScopeGlobal,
                               mElement: kAudioObjectPropertyElementMain)
}

private func defaultOutputDevice() -> AudioDeviceID? {
    var a = address(kAudioHardwarePropertyDefaultOutputDevice)
    var id = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(systemObject, &a, 0, nil, &size, &id)
    return status == noErr && id != kAudioObjectUnknown ? id : nil
}

private func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var a = address(selector)
    var value: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value)
    guard status == noErr, let value else { return nil }
    return value.takeRetainedValue() as String
}

/// The audio "process object" for this app, so the tap can leave our own sound out.
private func ownProcessObject() -> AudioObjectID? {
    var a = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
    var pid = getpid()
    var object = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = AudioObjectGetPropertyData(systemObject, &a, UInt32(MemoryLayout<pid_t>.size),
                                            &pid, &size, &object)
    return status == noErr && object != kAudioObjectUnknown ? object : nil
}

private struct TapError: Error { let message: String }

private func check(_ status: OSStatus, _ step: String) throws {
    if status != noErr { throw TapError(message: "\(step) failed (error \(status))") }
}

// MARK: - Tap session

/// Values shared with the audio thread. Allocated once; the callback only reads and writes numbers.
final class SharedValues {
    let peak = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let gain = UnsafeMutablePointer<Float>.allocate(capacity: 1)
    let callbacks = UnsafeMutablePointer<Int>.allocate(capacity: 1)
    init() {
        peak.initialize(to: 0)
        gain.initialize(to: 1)
        callbacks.initialize(to: 0)
    }
}

@available(macOS 14.4, *)
final class TapSession {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    /// playBack false: listen only (nothing muted, silence written out).
    /// playBack true: original sound muted, this app plays it instead.
    func start(playBack: Bool, outputUID: String, values: SharedValues) throws {
        guard let me = ownProcessObject() else {
            throw TapError(message: "Could not identify this app to Core Audio, so it can't leave its own sound out")
        }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [me])
        description.uuid = UUID()
        description.name = "SoundMax Tap Test"
        description.isPrivate = true
        description.muteBehavior = playBack ? .mutedWhenTapped : .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tapID), "Creating the tap")

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "SoundMax Tap Test",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString
            ]]
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID),
                  "Creating the combined device")

        let peak = values.peak, gain = values.gain, callbacks = values.callbacks
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, inputData, _, outputData, _ in
            // Real-time thread: no allocation, no locks, only copying.
            callbacks.pointee &+= 1
            let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
            let outputs = UnsafeMutableAudioBufferListPointer(outputData)

            for b in 0..<outputs.count {
                if let data = outputs[b].mData { memset(data, 0, Int(outputs[b].mDataByteSize)) }
            }
            guard inputs.count > 0 else { return }

            // The tap comes after any inputs the output device has, so it is at the end of the list.
            // It is either one interleaved stereo buffer or two mono buffers.
            let last = inputs[inputs.count - 1]
            let leftBuffer: AudioBuffer
            let rightBuffer: AudioBuffer
            let rightOffset: Int
            if last.mNumberChannels >= 2 {
                leftBuffer = last; rightBuffer = last; rightOffset = 1
            } else if inputs.count >= 2 {
                leftBuffer = inputs[inputs.count - 2]; rightBuffer = last; rightOffset = 0
            } else {
                leftBuffer = last; rightBuffer = last; rightOffset = 0
            }
            guard let left = leftBuffer.mData?.assumingMemoryBound(to: Float.self),
                  let right = rightBuffer.mData?.assumingMemoryBound(to: Float.self) else { return }
            let inStride = Int(max(leftBuffer.mNumberChannels, 1))
            let inFrames = Int(leftBuffer.mDataByteSize) / (4 * inStride)

            var loudest: Float = 0
            var frame = 0
            while frame < inFrames {
                loudest = max(loudest, abs(left[frame * inStride]), abs(right[frame * inStride + rightOffset]))
                frame += 1
            }
            peak.pointee = max(peak.pointee, loudest)

            guard playBack else { return }
            let volume = gain.pointee
            var channel = 0   // output channel number across all buffers; only the first two get sound
            for b in 0..<outputs.count {
                let stride = Int(max(outputs[b].mNumberChannels, 1))
                if let out = outputs[b].mData?.assumingMemoryBound(to: Float.self) {
                    let frames = min(inFrames, Int(outputs[b].mDataByteSize) / (4 * stride))
                    for c in 0..<stride where channel + c < 2 {
                        let isLeft = channel + c == 0
                        var f = 0
                        while f < frames {
                            let sample = isLeft ? left[f * inStride] : right[f * inStride + rightOffset]
                            out[f * stride + c] = sample * volume
                            f += 1
                        }
                    }
                }
                channel += stride
            }
        }, "Creating the audio callback")

        try check(AudioDeviceStart(aggregateID, procID), "Starting audio")
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            AudioDeviceStop(aggregateID, procID)
            if let procID { AudioDeviceDestroyIOProcID(aggregateID, procID) }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
            procID = nil
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }
}

// MARK: - Window

@available(macOS 14.4, *)
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private let info = NSTextField(wrappingLabelWithString: "")
    private let level = NSTextField(labelWithString: "")
    private var listenButton: NSButton!
    private var playButton: NSButton!
    private var halfButton: NSButton!
    private let values = SharedValues()
    private var session: TapSession?
    private var timer: Timer?
    private var heardAudio = false
    private var listening = false
    private var startedAt = Date()
    private var outputName = ""
    private var outputID = AudioDeviceID(kAudioObjectUnknown)

    func applicationDidFinishLaunching(_ notification: Notification) {
        listenButton = NSButton(title: "1. Listen", target: self, action: #selector(listen))
        playButton = NSButton(title: "2. Mute and play back", target: self, action: #selector(playBack))
        playButton.isEnabled = false
        halfButton = NSButton(checkboxWithTitle: "Half volume", target: self, action: #selector(halfVolume))
        let stopButton = NSButton(title: "Stop", target: self, action: #selector(stopPressed))

        let buttons = NSStackView(views: [listenButton, playButton, stopButton])
        let stack = NSStackView(views: [info, buttons, halfButton, level])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 230),
                          styleMask: [.titled, .closable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "SoundMax Tap Test"
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(stack)
        if let content = window.contentView {
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                info.widthAnchor.constraint(equalToConstant: 420)
            ])
        }
        info.stringValue = "Quit SoundMax, set the Mac's output to your speakers (not BlackHole), play some music, then press 1."
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        timer = Timer.scheduledTimer(timeInterval: 0.5, target: self, selector: #selector(tick),
                                     userInfo: nil, repeats: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { session?.stop() }

    @objc private func listen() { start(playBack: false) }
    @objc private func playBack() { start(playBack: true) }
    @objc private func halfVolume() { values.gain.pointee = halfButton.state == .on ? 0.5 : 1 }

    @objc private func stopPressed() {
        stopSession()
        info.stringValue = "Stopped. Your music should sound normal."
        level.stringValue = ""
    }

    private func stopSession() {
        session?.stop()
        session = nil
        listening = false
    }

    private func start(playBack: Bool) {
        stopSession()
        guard let device = defaultOutputDevice(),
              let uid = stringProperty(device, kAudioDevicePropertyDeviceUID) else {
            info.stringValue = "No output device found."
            return
        }
        outputID = device
        outputName = stringProperty(device, kAudioObjectPropertyName) ?? "unknown output"
        if outputName.lowercased().contains("blackhole") {
            info.stringValue = "The Mac's output is BlackHole. Choose your speakers in System Settings > Sound, then try again."
            return
        }
        values.peak.pointee = 0
        values.callbacks.pointee = 0
        let newSession = TapSession()
        do {
            try newSession.start(playBack: playBack, outputUID: uid, values: values)
        } catch {
            newSession.stop()
            info.stringValue = (error as? TapError)?.message ?? error.localizedDescription
            return
        }
        session = newSession
        listening = !playBack
        startedAt = Date()
        info.stringValue = playBack
            ? "Playing through the test tool on \(outputName). Tick Half volume: the music should get quieter."
            : "Listening on \(outputName). Press Allow if macOS asks. Music should sound normal."
    }

    @objc private func tick() {
        guard session != nil else { return }
        if defaultOutputDevice() != outputID {
            stopSession()
            info.stringValue = "The output device changed, so the test stopped. Press 1 again."
            return
        }
        let peak = values.peak.pointee
        values.peak.pointee = 0
        level.stringValue = String(format: "Level heard: %.3f   Audio callbacks: %d", peak, values.callbacks.pointee)
        if peak > 0.001 {
            if listening && !heardAudio { info.stringValue = "It can hear your music. Now press 2." }
            heardAudio = true
            playButton.isEnabled = true
        } else if listening && !heardAudio && Date().timeIntervalSince(startedAt) > 8 {
            info.stringValue = "Still silent. Check music is playing, then System Settings > Privacy & Security > Screen & System Audio Recording > SoundMax Tap Test. Quit and reopen after changing it."
        }
    }
}

// MARK: - Start

@main
struct TapTestApp {
    @MainActor static func main() {
        guard #available(macOS 14.4, *) else {
            print("This test needs macOS 14.4 or later.")
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}
