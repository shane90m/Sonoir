import AVFoundation
import CoreAudio
import AudioToolbox
import AppKit
import Combine

class AudioEngine: ObservableObject {
    private var inputUnit: AudioUnit?
    private var outputUnit: AudioUnit?
    private var parametricEQ: ParametricEQ?

    private var ringBuffer: RingBuffer?
    private let bufferSize: UInt32 = 4096

    // Capture buffers for the input callback, allocated once per start so the audio
    // thread never allocates.
    private var captureList: UnsafeMutableAudioBufferListPointer?
    private let captureCapacity: UInt32 = 16384

    private var limiter: Limiter?
    private static let preampKey = "headroom_preamp_db"

    /// Optional fixed cut before the limiter, in dB (0, -3 or -6). 0 by default.
    @Published var preampDB: Float = UserDefaults.standard.float(forKey: AudioEngine.preampKey) {
        didSet {
            UserDefaults.standard.set(preampDB, forKey: Self.preampKey)
            limiter?.setPreamp(dB: preampDB)
        }
    }

    /// How much the limiter has turned down since the last call, in dB.
    func takeLimiterReductionDB() -> Float { limiter?.takeReductionDB() ?? 0 }

    @Published var isRunning = false
    @Published var selectedInputDeviceID: AudioDeviceID?
    @Published var selectedOutputDeviceID: AudioDeviceID?
    @Published var errorMessage: String?

    // Software volume control (0.0 to 1.0)
    @Published var softwareVolume: Float = 1.0

    // Device info
    @Published var outputDeviceNeedsVolumeControl = false
    @Published var outputDeviceUID: String?
    @Published var outputDeviceName: String?

    // Callback for device changes
    var onOutputDeviceChanged: ((AudioDeviceID, String, String) -> Void)?

    /// Measures the raw (pre-EQ) audio for adaptive EQ. Idle unless `analyzer.isActive`.
    let analyzer = SpectrumAnalyzer()

    // MARK: Auto-recovery state (patch)
    // The engine keeps its own copy of the EQ so every restart comes back with the right curve.
    private var eqGains: [Float] = Array(repeating: 0, count: 10)
    private var eqBypassed = false
    // Host time of the last output render; written on the audio thread, read by the watchdog.
    private let lastRenderTime: UnsafeMutablePointer<UInt64> = {
        let p = UnsafeMutablePointer<UInt64>.allocate(capacity: 1)
        p.initialize(to: 0)
        return p
    }()
    private var deviceListListener: AudioObjectPropertyListenerBlock?
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var watchdogTimer: Timer?
    private var recoveryScheduled = false
    private var failedRecoveries = 0
    private var nextRecoveryAllowed = Date.distantPast
    private var eqCancellables = Set<AnyCancellable>()

    private enum RecoveryKeys {
        static let outputUID = "recovery_output_uid"
        static let inputUID = "recovery_input_uid"
        static let wantsRunning = "recovery_wants_running"
    }

    /// True when the user pressed Start (and not Stop). Survives relaunches.
    private var wantsRunning: Bool {
        get { UserDefaults.standard.bool(forKey: RecoveryKeys.wantsRunning) }
        set { UserDefaults.standard.set(newValue, forKey: RecoveryKeys.wantsRunning) }
    }

    static let bandFrequencies: [Float] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]

    init() {
        installRecoveryHooks()
        // Auto-start on launch if audio was running when the app last quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.recover(reason: "launch")
        }
    }

    deinit {
        removeRecoveryHooks()
        lastRenderTime.deallocate()
    }

    /// Keeps the engine in sync with the EQ model even while the menu bar window is closed.
    func attach(eqModel: EQModel) {
        setAllGains(eqModel.bands)
        setBypass(!eqModel.isEnabled)
        setVolume(eqModel.volume)
        eqModel.$bands.sink { [weak self] in self?.setAllGains($0) }.store(in: &eqCancellables)
        eqModel.$isEnabled.sink { [weak self] in self?.setBypass(!$0) }.store(in: &eqCancellables)
        eqModel.$volume.sink { [weak self] in self?.setVolume($0) }.store(in: &eqCancellables)
        onOutputDeviceChanged = { [weak eqModel] _, uid, name in
            DispatchQueue.main.async {
                eqModel?.onDeviceChanged(deviceUID: uid, deviceName: name)
            }
        }
    }

    func setVolume(_ volume: Float) {
        softwareVolume = max(0.0, min(1.0, volume))
    }

    func setGain(forBand band: Int, gain: Float) {
        if band >= 0 && band < eqGains.count { eqGains[band] = gain }
        parametricEQ?.setGain(band: band, gain: gain)
    }

    func setAllGains(_ gains: [Float]) {
        for (i, g) in gains.enumerated() where i < eqGains.count { eqGains[i] = g }
        parametricEQ?.setAllGains(gains)
    }

    func setBypass(_ bypass: Bool) {
        eqBypassed = bypass
        parametricEQ?.bypass = bypass
    }

    func setInputDevice(_ deviceID: AudioDeviceID) {
        // Re-selecting the same device (e.g. every time the window opens) no longer restarts audio.
        guard deviceID != selectedInputDeviceID else { return }
        selectedInputDeviceID = deviceID
        if let uid = DeviceInfo.getDeviceUID(deviceID) {
            UserDefaults.standard.set(uid, forKey: RecoveryKeys.inputUID)
        }
        if isRunning {
            stopEngine()
            startEngine()
        }
    }

    func setOutputDevice(_ deviceID: AudioDeviceID) {
        guard deviceID != selectedOutputDeviceID || outputDeviceUID == nil else { return }
        updateOutputDeviceInfo(deviceID)
        if let uid = outputDeviceUID {
            UserDefaults.standard.set(uid, forKey: RecoveryKeys.outputUID)
        }

        if isRunning {
            stopEngine()
            startEngine()
        }
    }

    private func updateOutputDeviceInfo(_ deviceID: AudioDeviceID) {
        selectedOutputDeviceID = deviceID

        // Get device info
        if let name = getDeviceName(deviceID),
           let uid = DeviceInfo.getDeviceUID(deviceID) {
            outputDeviceUID = uid
            outputDeviceName = name
            outputDeviceNeedsVolumeControl = !DeviceInfo.hasHardwareVolumeControl(deviceID)

            // Notify about device change
            onOutputDeviceChanged?(deviceID, uid, name)
        }
    }

    private func getDeviceName(_ deviceID: AudioDeviceID) -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var name: CFString?
        var size = UInt32(MemoryLayout<CFString?>.size)

        let status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &size, &name)
        guard status == noErr, let deviceName = name else { return nil }
        return deviceName as String
    }

    /// Called by the Start button.
    func start() {
        wantsRunning = true
        failedRecoveries = 0
        if let id = selectedInputDeviceID, let uid = DeviceInfo.getDeviceUID(id) {
            UserDefaults.standard.set(uid, forKey: RecoveryKeys.inputUID)
        }
        if let uid = outputDeviceUID {
            UserDefaults.standard.set(uid, forKey: RecoveryKeys.outputUID)
        }
        startEngine()
    }

    /// Called by the Stop button.
    func stop() {
        wantsRunning = false
        stopEngine()
    }

    private func startEngine() {
        guard !isRunning else { return }

        guard let inputDeviceID = selectedInputDeviceID else {
            errorMessage = "Please select an input device (BlackHole)"
            return
        }

        guard let outputDeviceID = selectedOutputDeviceID else {
            errorMessage = "Please select an output device"
            return
        }

        do {
            // Get sample rates
            let inputSampleRate = try getDeviceSampleRate(inputDeviceID)
            let outputSampleRate = try getDeviceSampleRate(outputDeviceID)

            // Try to match sample rates if different
            var workingSampleRate = inputSampleRate
            if inputSampleRate != outputSampleRate {
                // Try to set output to match input
                if setDeviceSampleRate(outputDeviceID, sampleRate: inputSampleRate) {
                    workingSampleRate = inputSampleRate
                }
                // If that fails, try to set input to match output
                else if setDeviceSampleRate(inputDeviceID, sampleRate: outputSampleRate) {
                    workingSampleRate = outputSampleRate
                }
                // If both fail, use a common rate
                else {
                    let commonRates: [Double] = [48000, 44100, 96000]
                    for rate in commonRates {
                        if setDeviceSampleRate(inputDeviceID, sampleRate: rate) &&
                           setDeviceSampleRate(outputDeviceID, sampleRate: rate) {
                            workingSampleRate = rate
                            break
                        }
                    }
                }
            }

            // Create format - non-interleaved stereo float
            var streamFormat = AudioStreamBasicDescription(
                mSampleRate: workingSampleRate,
                mFormatID: kAudioFormatLinearPCM,
                mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                mBytesPerPacket: 4,
                mFramesPerPacket: 1,
                mBytesPerFrame: 4,
                mChannelsPerFrame: 2,
                mBitsPerChannel: 32,
                mReserved: 0
            )

            // Initialize ring buffer
            ringBuffer = RingBuffer(channels: 2, bytesPerFrame: 8, capacityFrames: bufferSize * 4)

            let list = AudioBufferList.allocate(maximumBuffers: 2)
            for i in 0..<2 {
                list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: captureCapacity * 4,
                                      mData: malloc(Int(captureCapacity) * 4))
            }
            captureList = list
            limiter = Limiter(sampleRate: workingSampleRate, preampDB: preampDB)

            // Create input unit (captures from BlackHole)
            inputUnit = try createInputUnit(deviceID: inputDeviceID, format: &streamFormat)

            // Create output unit (plays to output device)
            outputUnit = try createOutputUnit(deviceID: outputDeviceID, format: &streamFormat)

            // Create parametric EQ (with the current curve, not flat)
            let eq = ParametricEQ(sampleRate: workingSampleRate)
            eq.setAllGains(eqGains)
            eq.bypass = eqBypassed
            parametricEQ = eq
            analyzer.setSampleRate(workingSampleRate)
            lastRenderTime.pointee = mach_absolute_time()

            // Start units
            var status = AudioOutputUnitStart(inputUnit!)
            guard status == noErr else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                              userInfo: [NSLocalizedDescriptionKey: "Failed to start input unit"])
            }

            status = AudioOutputUnitStart(outputUnit!)
            guard status == noErr else {
                throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                              userInfo: [NSLocalizedDescriptionKey: "Failed to start output unit"])
            }

            isRunning = true
            errorMessage = nil

        } catch {
            errorMessage = "Failed to start: \(error.localizedDescription)"
            cleanup()
        }
    }


    private func createInputUnit(deviceID: AudioDeviceID, format: inout AudioStreamBasicDescription) throws -> AudioUnit {
        var componentDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        guard let component = AudioComponentFindNext(nil, &componentDesc) else {
            throw NSError(domain: "AudioEngine", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not find HAL output component"])
        }

        var unit: AudioUnit?
        var status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let audioUnit = unit else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not create input audio unit"])
        }

        // Enable input, disable output
        var enableIO: UInt32 = 1
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO,
                                      kAudioUnitScope_Input, 1, &enableIO, UInt32(MemoryLayout<UInt32>.size))

        enableIO = 0
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO,
                                      kAudioUnitScope_Output, 0, &enableIO, UInt32(MemoryLayout<UInt32>.size))

        // Set device
        var deviceIDVar = deviceID
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice,
                                      kAudioUnitScope_Global, 0, &deviceIDVar, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not set input device"])
        }

        // Set format
        status = AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat,
                                      kAudioUnitScope_Output, 1, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))

        // Set input callback
        var callbackStruct = AURenderCallbackStruct(
            inputProc: inputCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_SetInputCallback,
                                      kAudioUnitScope_Global, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size))

        status = AudioUnitInitialize(audioUnit)
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not initialize input unit"])
        }

        return audioUnit
    }

    private func createOutputUnit(deviceID: AudioDeviceID, format: inout AudioStreamBasicDescription) throws -> AudioUnit {
        var componentDesc = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )

        guard let component = AudioComponentFindNext(nil, &componentDesc) else {
            throw NSError(domain: "AudioEngine", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "Could not find HAL output component"])
        }

        var unit: AudioUnit?
        var status = AudioComponentInstanceNew(component, &unit)
        guard status == noErr, let audioUnit = unit else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not create output audio unit"])
        }

        // Set device
        var deviceIDVar = deviceID
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_CurrentDevice,
                                      kAudioUnitScope_Global, 0, &deviceIDVar, UInt32(MemoryLayout<AudioDeviceID>.size))
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not set output device"])
        }

        // Set format
        status = AudioUnitSetProperty(audioUnit, kAudioUnitProperty_StreamFormat,
                                      kAudioUnitScope_Input, 0, &format, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))

        // Set render callback
        var callbackStruct = AURenderCallbackStruct(
            inputProc: outputCallback,
            inputProcRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        status = AudioUnitSetProperty(audioUnit, kAudioUnitProperty_SetRenderCallback,
                                      kAudioUnitScope_Input, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size))

        status = AudioUnitInitialize(audioUnit)
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not initialize output unit"])
        }

        return audioUnit
    }

    private func getDeviceSampleRate(_ deviceID: AudioDeviceID) throws -> Double {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var sampleRate: Double = 0
        var dataSize = UInt32(MemoryLayout<Double>.size)

        let status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, &sampleRate)
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not get sample rate"])
        }

        return sampleRate
    }

    private func setDeviceSampleRate(_ deviceID: AudioDeviceID, sampleRate: Double) -> Bool {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        // Check if writable
        var isSettable: DarwinBoolean = false
        var status = AudioObjectIsPropertySettable(deviceID, &propertyAddress, &isSettable)
        guard status == noErr && isSettable.boolValue else {
            return false
        }

        var newSampleRate = sampleRate
        status = AudioObjectSetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            UInt32(MemoryLayout<Double>.size),
            &newSampleRate
        )

        return status == noErr
    }

    private func stopEngine() {
        cleanup()
        isRunning = false
    }

    private func cleanup() {
        if let unit = inputUnit {
            AudioOutputUnitStop(unit)
            AudioComponentInstanceDispose(unit)
            inputUnit = nil
        }
        if let unit = outputUnit {
            AudioOutputUnitStop(unit)
            AudioComponentInstanceDispose(unit)
            outputUnit = nil
        }
        parametricEQ = nil
        ringBuffer = nil
        limiter = nil
        if let list = captureList {
            for buffer in list { free(buffer.mData) }
            free(list.unsafeMutablePointer)
            captureList = nil
        }
    }

    // Called when input data is available from BlackHole
    fileprivate func handleInputCallback(
        inRefCon: UnsafeMutableRawPointer,
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inBusNumber: UInt32,
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        guard let inputUnit = inputUnit, let ringBuffer = ringBuffer else { return noErr }

        guard let bufferList = captureList, inNumberFrames <= captureCapacity else { return noErr }
        // AudioUnitRender can change the sizes, so set them every time.
        for i in 0..<2 {
            bufferList[i].mDataByteSize = inNumberFrames * 4
        }

        // Render input
        let status = AudioUnitRender(inputUnit, ioActionFlags, inTimeStamp, 1, inNumberFrames, bufferList.unsafeMutablePointer)

        if status == noErr {
            ringBuffer.store(bufferList.unsafeMutablePointer, frameCount: inNumberFrames)
        }

        return status
    }

    // Called when output needs data for Scarlett
    fileprivate func handleOutputCallback(
        inRefCon: UnsafeMutableRawPointer,
        ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
        inTimeStamp: UnsafePointer<AudioTimeStamp>,
        inBusNumber: UInt32,
        inNumberFrames: UInt32,
        ioData: UnsafeMutablePointer<AudioBufferList>?
    ) -> OSStatus {
        lastRenderTime.pointee = mach_absolute_time()
        guard let ioData = ioData, let ringBuffer = ringBuffer else { return noErr }

        // Fetch from ring buffer
        let fetched = ringBuffer.fetch(ioData, frameCount: inNumberFrames)

        if fetched < inNumberFrames {
            // Not enough data, zero fill
            let bufferListPtr = UnsafeMutableAudioBufferListPointer(ioData)
            for buffer in bufferListPtr {
                if let data = buffer.mData {
                    let bytesToZero = Int((inNumberFrames - fetched) * 4)
                    let offset = Int(fetched * 4)
                    memset(data.advanced(by: offset), 0, bytesToZero)
                }
            }
        }

        // Measure the track before EQ (copy only; analysis runs on a background queue)
        if analyzer.isActive {
            let bufferListPtr = UnsafeMutableAudioBufferListPointer(ioData)
            if bufferListPtr.count > 0, let left = bufferListPtr[0].mData?.assumingMemoryBound(to: Float.self) {
                let right = bufferListPtr.count > 1 ? bufferListPtr[1].mData?.assumingMemoryBound(to: Float.self) : nil
                analyzer.push(left: UnsafePointer(left), right: right.map { UnsafePointer($0) }, count: Int(inNumberFrames))
            }
        }

        // Apply EQ processing to the output buffer
        if let eq = parametricEQ, !eq.bypass {
            let bufferListPtr = UnsafeMutableAudioBufferListPointer(ioData)
            for (channelIndex, buffer) in bufferListPtr.enumerated() where channelIndex < 2 {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                eq.process(buffer: data, frameCount: Int(inNumberFrames), channel: channelIndex)
            }
        }

        // Preamp, software volume and safety limiter, last in the chain.
        if let limiter {
            let bufferListPtr = UnsafeMutableAudioBufferListPointer(ioData)
            if bufferListPtr.count > 0, let left = bufferListPtr[0].mData?.assumingMemoryBound(to: Float.self) {
                let right = bufferListPtr.count > 1 ? bufferListPtr[1].mData?.assumingMemoryBound(to: Float.self) : nil
                limiter.process(left: left, right: right, count: Int(inNumberFrames), volume: softwareVolume)
            }
        }

        return noErr
    }
}

// MARK: - Auto-recovery (sleep/wake, device disappearing and coming back)

extension AudioEngine {

    fileprivate func installRecoveryHooks() {
        let system = AudioObjectID(kAudioObjectSystemObject)

        // 1. The list of audio devices changed (the monitor's audio vanished or came back).
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleRecovery(after: 1.0, reason: "device list changed")
        }
        if AudioObjectAddPropertyListenerBlock(system, &devicesAddress, DispatchQueue.main, devicesBlock) == noErr {
            deviceListListener = devicesBlock
        }

        // 2. macOS switched the system output away from BlackHole to our speakers.
        var defaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.keepBlackHoleAsSystemOutput()
        }
        if AudioObjectAddPropertyListenerBlock(system, &defaultAddress, DispatchQueue.main, defaultBlock) == noErr {
            defaultOutputListener = defaultBlock
        }

        // 3. Mac woke, displays woke, or the screen was unlocked.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleRecovery(after: 3.0, reason: name.rawValue)
            })
        }
        let unlocked = Notification.Name("com.apple.screenIsUnlocked")
        distributedObservers.append(DistributedNotificationCenter.default().addObserver(forName: unlocked, object: nil, queue: .main) { [weak self] _ in
            self?.scheduleRecovery(after: 2.0, reason: "screen unlocked")
        })

        // 4. Watchdog: if audio should be running but the output has stalled, restart it.
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.watchdogTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        watchdogTimer = timer
    }

    fileprivate func removeRecoveryHooks() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        if let block = deviceListListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(system, &address, DispatchQueue.main, block)
        }
        if let block = defaultOutputListener {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(system, &address, DispatchQueue.main, block)
        }
        workspaceObservers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        distributedObservers.forEach { DistributedNotificationCenter.default().removeObserver($0) }
        watchdogTimer?.invalidate()
    }

    private func scheduleRecovery(after delay: TimeInterval, reason: String) {
        guard !recoveryScheduled else { return }
        recoveryScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.recoveryScheduled = false
            self.recover(reason: reason)
        }
    }

    private func watchdogTick() {
        guard wantsRunning else { return }
        if isRunning && renderIsFresh(maxAge: 2.0) {
            failedRecoveries = 0
            return
        }
        // Back off while the speakers are missing or stalled (monitor asleep).
        guard Date() >= nextRecoveryAllowed else { return }
        recover(reason: "watchdog")
    }

    /// Brings audio back if the user wants it running. Safe to call any time; does nothing if healthy.
    fileprivate func recover(reason: String) {
        guard wantsRunning else { return }
        let defaults = UserDefaults.standard

        guard let outputUID = defaults.string(forKey: RecoveryKeys.outputUID),
              let outputID = deviceID(forUID: outputUID),
              isDeviceAlive(outputID) else {
            // Speakers not there (monitor asleep). Release the dead device and wait.
            if isRunning { stopEngine() }
            errorMessage = "Waiting for output device…"
            noteFailedRecovery()
            return
        }

        let savedInputID = defaults.string(forKey: RecoveryKeys.inputUID).flatMap { deviceID(forUID: $0) }
        guard let inputID = savedInputID ?? selectedInputDeviceID, isDeviceAlive(inputID) else {
            if isRunning { stopEngine() }
            errorMessage = "Waiting for BlackHole…"
            noteFailedRecovery()
            return
        }

        keepBlackHoleAsSystemOutput(blackHole: inputID)

        // Already healthy on the right devices: leave it alone (no audible gap).
        if isRunning,
           selectedOutputDeviceID == outputID,
           selectedInputDeviceID == inputID,
           renderIsFresh(maxAge: 1.5) {
            failedRecoveries = 0
            return
        }

        NSLog("SoundMax: restarting audio (%@)", reason)
        stopEngine()
        selectedInputDeviceID = inputID
        if selectedOutputDeviceID != outputID || outputDeviceUID == nil {
            updateOutputDeviceInfo(outputID)   // device came back with a new ID
        }
        startEngine()

        // Counts as an attempt until the watchdog sees audio actually flowing (which resets it),
        // so a device that is present but stalled doesn't get restarted in a tight loop.
        noteFailedRecovery()
    }

    private func noteFailedRecovery() {
        failedRecoveries += 1
        // 3s, 6s, 12s, 24s, then every 30s
        let delay = min(30.0, 1.5 * pow(2.0, Double(min(failedRecoveries, 5))))
        nextRecoveryAllowed = Date().addingTimeInterval(delay)
    }

    /// If macOS points system output straight at our speakers (bypassing the EQ), point it back at BlackHole.
    /// Any other choice you make (AirPods etc.) is left alone.
    private func keepBlackHoleAsSystemOutput(blackHole knownBlackHole: AudioDeviceID? = nil) {
        guard wantsRunning,
              let blackHole = knownBlackHole ?? selectedInputDeviceID,
              let current = systemDefaultOutputDevice(),
              current != blackHole,
              let currentUID = DeviceInfo.getDeviceUID(current),
              currentUID == UserDefaults.standard.string(forKey: RecoveryKeys.outputUID) else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var newDefault = blackHole
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
                                                UInt32(MemoryLayout<AudioDeviceID>.size), &newDefault)
        if status == noErr { NSLog("SoundMax: set system output back to BlackHole") }
    }

    private func systemDefaultOutputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id)
        return (status == noErr && id != kAudioObjectUnknown) ? id : nil
    }

    /// Device IDs can change when a device reconnects; its UID does not.
    private func deviceID(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID: CFString = uid as CFString
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafePointer(to: &cfUID) { uidPtr in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                       UInt32(MemoryLayout<CFString>.size), uidPtr, &size, &id)
        }
        return (status == noErr && id != kAudioObjectUnknown) ? id : nil
    }

    private func isDeviceAlive(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var alive: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, &alive)
        return status == noErr && alive != 0
    }

    private func renderIsFresh(maxAge seconds: Double) -> Bool {
        let last = lastRenderTime.pointee
        guard last != 0 else { return false }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let now = mach_absolute_time()
        guard now >= last else { return true }
        let nanos = Double(now - last) * Double(timebase.numer) / Double(timebase.denom)
        return nanos < seconds * 1_000_000_000
    }
}

// Ring buffer for passing audio between input and output callbacks
class RingBuffer {
    private var buffer: UnsafeMutablePointer<Float>
    private let capacityFrames: UInt32
    private let channels: UInt32
    private var writeIndex: UInt32 = 0
    private var readIndex: UInt32 = 0
    private let lock = NSLock()

    init(channels: UInt32, bytesPerFrame: UInt32, capacityFrames: UInt32) {
        self.channels = channels
        self.capacityFrames = capacityFrames
        buffer = UnsafeMutablePointer<Float>.allocate(capacity: Int(capacityFrames * channels))
        buffer.initialize(repeating: 0, count: Int(capacityFrames * channels))
    }

    deinit {
        buffer.deallocate()
    }

    func store(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: UInt32) {
        lock.lock()
        defer { lock.unlock() }

        let bufferListPtr = UnsafeMutableAudioBufferListPointer(bufferList)

        for frame in 0..<frameCount {
            for (channelIndex, audioBuffer) in bufferListPtr.enumerated() where channelIndex < Int(channels) {
                if let data = audioBuffer.mData?.assumingMemoryBound(to: Float.self) {
                    let destIndex = Int((writeIndex + frame) % capacityFrames) * Int(channels) + channelIndex
                    buffer[destIndex] = data[Int(frame)]
                }
            }
        }

        writeIndex = (writeIndex + frameCount) % capacityFrames
    }

    func fetch(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frameCount: UInt32) -> UInt32 {
        lock.lock()
        defer { lock.unlock() }

        let available = (writeIndex >= readIndex) ? (writeIndex - readIndex) : (capacityFrames - readIndex + writeIndex)
        let toRead = min(frameCount, available)

        let bufferListPtr = UnsafeMutableAudioBufferListPointer(bufferList)

        for frame in 0..<toRead {
            for (channelIndex, audioBuffer) in bufferListPtr.enumerated() where channelIndex < Int(channels) {
                if let data = audioBuffer.mData?.assumingMemoryBound(to: Float.self) {
                    let srcIndex = Int((readIndex + frame) % capacityFrames) * Int(channels) + channelIndex
                    data[Int(frame)] = buffer[srcIndex]
                }
            }
        }

        readIndex = (readIndex + toRead) % capacityFrames
        return toRead
    }
}

// C callbacks that forward to the AudioEngine instance
private func inputCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let engine = Unmanaged<AudioEngine>.fromOpaque(inRefCon).takeUnretainedValue()
    return engine.handleInputCallback(
        inRefCon: inRefCon,
        ioActionFlags: ioActionFlags,
        inTimeStamp: inTimeStamp,
        inBusNumber: inBusNumber,
        inNumberFrames: inNumberFrames,
        ioData: ioData
    )
}

private func outputCallback(
    inRefCon: UnsafeMutableRawPointer,
    ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>,
    inTimeStamp: UnsafePointer<AudioTimeStamp>,
    inBusNumber: UInt32,
    inNumberFrames: UInt32,
    ioData: UnsafeMutablePointer<AudioBufferList>?
) -> OSStatus {
    let engine = Unmanaged<AudioEngine>.fromOpaque(inRefCon).takeUnretainedValue()
    return engine.handleOutputCallback(
        inRefCon: inRefCon,
        ioActionFlags: ioActionFlags,
        inTimeStamp: inTimeStamp,
        inBusNumber: inBusNumber,
        inNumberFrames: inNumberFrames,
        ioData: ioData
    )
}

