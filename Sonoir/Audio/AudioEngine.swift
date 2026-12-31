import GameController
import AVFoundation
import CoreAudio
import AudioToolbox
import AppKit
import Combine

class AudioEngine: ObservableObject {
    private var inputUnit: AudioUnit?
    private var outputUnit: AudioUnit?
    @Published private(set) var native = false
    let volumeKeys = VolumeKeys()
    @Published private(set) var systemVolume: OutputVolume?
    @Published private(set) var systemVolumeAvailable = false
    private var volumeListeners: [(AudioDeviceID, AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    var softwareKeysAvailable: Bool { native && volumeAvailable && systemVolume == nil }
    @Published private(set) var volumeAvailable = false
    var displayedVolume: Float { systemVolume?.scalar ?? softwareVolume }
    var muted: Bool { systemVolume?.muted ?? (softwareVolume == 0) }
    private var volumePreference: String { "sm_software_volume_" + (outputDeviceUID ?? "") }

    @MainActor func preferSoftware(_ enabled: Bool) {
        guard !isRunning, systemVolumeAvailable else { return }
        UserDefaults.standard.set(enabled, forKey: volumePreference)
        configureVolume()
    }

    private func removeVolumeListeners() {
        for (id, address, block) in volumeListeners {
            var property = address
            AudioObjectRemovePropertyListenerBlock(id, &property, .main, block)
        }
        volumeListeners.removeAll()
    }

    private func configureVolume() {
        removeVolumeListeners()
        systemVolume = nil
        systemVolumeAvailable = false
        volumeAvailable = false
        guard let id = selectedOutputDeviceID, let uid = outputDeviceUID,
              DeviceInfo.getDeviceUID(id) == uid else { return }
        let current = OutputVolume.read(id)
        systemVolumeAvailable = native && current != nil
        volumeAvailable = native || current == nil
        let preference = UserDefaults.standard.object(forKey: volumePreference) as? Bool
        // Reconsider saved software attenuation if a dock loses and regains controls.
        if native && current == nil && preference == false {
            UserDefaults.standard.removeObject(forKey: volumePreference)
        }
        if OutputVolume.useSystem(available: systemVolumeAvailable, softwareOverride: preference,
                                  savedLevel: softwareVolume, keys: UserDefaults.standard.bool(forKey: keyPreference)),
           let current {
            systemVolume = current
            for selector in [current.selector, kAudioDevicePropertyMute] {
                var property = OutputVolume.address(selector)
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    self?.refreshSystemVolume()
                }
                if AudioObjectAddPropertyListenerBlock(id, &property, .main, block) == noErr {
                    volumeListeners.append((id, property, block))
                }
            }
        }
        updateKeys()
    }

    private func refreshSystemVolume() {
        guard let previous = systemVolume, let current = OutputVolume.read(previous.device),
              current != previous, DeviceInfo.getDeviceUID(current.device) == outputDeviceUID else { return }
        systemVolume = current
        if comparison != nil { resetListening() }
        publish()
    }

    @MainActor func changeVolume(_ value: Float) {
        guard (0...1).contains(value) else { return }
        if systemVolume != nil { writeSystemVolume(value) }
        else { volumeKeys.model?.volume = value }
    }

    @MainActor func toggleMute() {
        if systemVolume != nil { writeSystemVolume(nil) }
        else { volumeKeys.model?.toggleSoftwareMute() }
    }

    private func writeSystemVolume(_ value: Float?) {
        guard let previous = systemVolume, previous.device == systemDefaultOutputDevice(),
              DeviceInfo.getDeviceUID(previous.device) == outputDeviceUID,
              let current = OutputVolume.read(previous.device), current.write(scalar: value) else {
            errorMessage = "Couldn’t change Mac volume. Check the output or select software volume in Audio settings."
            return
        }
        refreshSystemVolume()
    }

    private var keyPreference:String { "sm_keys_" + (outputDeviceUID ?? "") }
    var keysWanted:Bool { softwareKeysAvailable && UserDefaults.standard.bool(forKey:keyPreference) }
    func toggleKeys() {
        let enable = !keysWanted
        UserDefaults.standard.set(enable,forKey:keyPreference)
        nextKeys = .distantPast
        updateKeys()
        objectWillChange.send()
    }
    private var keyObserver:NSObjectProtocol?
    private var nextKeys=Date.distantPast
    private var keyDelay=1.0
    private var pendingKeys:DispatchWorkItem?
    private func refreshKeys(){
        pendingKeys?.cancel()
        let job=DispatchWorkItem { [weak self] in
            guard let self,self.isRunning,self.native,self.keysWanted else {return}
            self.nextKeys = .distantPast
            self.volumeKeys.stop()
            self.updateKeys()
        }
        pendingKeys=job
        DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:job)
    }
    func retryKeys() {
        nextKeys = .distantPast
        volumeKeys.stop()
        updateKeys()
    }
    @Published private(set) var keyPermissionMissing=false
    func requestVolumeAccess() {
        guard native,keysWanted else {return}
        if !AXIsProcessTrusted() {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        } else {
            retryKeys()
        }
    }
    private func updateKeys() {
        // Never ask for access or attempt a global tap during ordinary playback.
        let missing = native && keysWanted && outputDeviceUID != nil && !AXIsProcessTrusted()
        if missing != keyPermissionMissing {
            keyPermissionMissing=missing
            nextKeys = .distantPast
        }
        if missing {
            if volumeKeys.active { volumeKeys.stop() }
            return
        }
        if isRunning && native && keysWanted && outputDeviceUID != nil {
            if volumeKeys.active {keyDelay=1;return}
            guard Date()>=nextKeys else {return}
            volumeKeys.start()
            if volumeKeys.active {keyDelay=1;nextKeys = .distantPast}
            else {nextKeys=Date().addingTimeInterval(keyDelay);keyDelay=min(30,keyDelay*2)}
        } else { volumeKeys.stop() }
    }
    private var capture: AnyObject?
    var sourceDevice: AudioDeviceID? { native ? systemDefaultOutputDevice() : selectedInputDeviceID }
    func selectNative(_ value: Bool) {
        guard !isRunning else { return }
        native = value
        configureVolume()
        UserDefaults.standard.set(value, forKey:"sm_native")
        if value, let id = systemDefaultOutputDevice(), id != selectedInputDeviceID,
           getDeviceName(id)?.lowercased().contains("blackhole") == false {
            setOutputDevice(id)
        }
        errorMessage = nil
    }
    private var rate = 0.0
    private var render: OpaquePointer { analyzer.render }
    private var ownedRoute: (input: String, previous: String)?
    private var previousFill: UInt32?
    private var trendStart: (frames: UInt64, fill: UInt32, drops: UInt64)?
    private var drift = "Measuring buffer trend"
    @Published private(set) var audioDiagnostics = [String]()
    private var headroom = Headroom()
    var automatic: () -> Bool = { false }
    var matchingID: () -> String? = { nil }
    var trackPlan:()->(Float,Float)? = {nil}
    func clearTrackPlan(){
        resetListening()
        matchCut=0
        headroom=Headroom()
        if isRunning { publish() }
    }
    private var matchCut:Float=0
    private var windowTrack:String?
    private var trackFrames:Double=0, trackHeavy:Double=0
    private var lastWindow:(frames:UInt64,limited:UInt64,stress:UInt64)=(0,0,0)
    private var previousEnhanced=false
    private var clampBaseline:UInt64?
    private var mix = MixPlan(bands:Array(repeating:0,count:10),gain:1)
    @Published private(set) var renderedBands:[Float] = []
    var permissionLabel:String {
        let os=ProcessInfo.processInfo.operatingSystemVersion
        if os.majorVersion>27 || (os.majorVersion==27 && os.minorVersion>=3) {return "System & App Protection Override"}
        return os.majorVersion==27 ? "Device Control and Data Access" : "Accessibility"
    }
    func feature(_ key:String)->Bool {
        if key=="mr4" {
            guard let uid=outputDeviceUID else {return false}
            let initial=false
            return UserDefaults.standard.object(forKey:"sm15_mr4_"+uid) as? Bool ?? initial
        }
        return UserDefaults.standard.object(forKey:"sm15_"+key) as? Bool ?? true
    }
    func toggleFeature(_ key:String) {
        resetListening()
        let suffix=key=="mr4" ? "_"+(outputDeviceUID ?? "") : ""
        UserDefaults.standard.set(!feature(key),forKey:"sm15_"+key+suffix)
        if key=="enhanced" {refreshTone()}
        if !feature("match") {matchCut=0}
        publish()
    }
    private var level:Float { systemVolume == nil && volumeAvailable ? softwareVolume : 1 }
    private var enhanced:Bool { automatic() && !eqBypassed && feature("enhanced") }
    var refreshTone:()->Void = {}
    var equipment:String {
        get {ListeningSystem.selection(outputDeviceUID,legacyMR4:feature("mr4"))}
        set {
            guard let id=outputDeviceUID,ListeningSystem.choices.contains(newValue) else {return}
            UserDefaults.standard.set(newValue,forKey:"sonoir167_device_"+id)
            refreshTone()
            objectWillChange.send()
            resetListening()
            publish()
        }
    }
    var endpoint:ListeningSystem {
        ListeningSystem.resolve(equipment,name:outputDeviceName ?? "")
    }
    var bassPreferenceKey:String {"bassTrial."+endpoint.label+"."+(outputDeviceUID ?? "")}
    var reduceBass:Bool {UserDefaults.standard.bool(forKey:bassPreferenceKey)}
    @MainActor func setBassPreference(_ reduce:Bool) {
        guard outputDeviceUID != nil else {return}
        UserDefaults.standard.set(reduce,forKey:bassPreferenceKey)
        objectWillChange.send()
        listen("Normal")
    }
    private var bassGuard=BassGuard()
    private var appliedBass:[Float]=[0,0,0]
    private var comparison:(plan:MixPlan,scale:ListeningComparison)?
    @Published private(set) var listenMode="Normal"
    @Published private(set) var comparisonReady=false
    private func resetListening(){
        comparison=nil
        if listenMode != "Normal" {listenMode="Normal"}
        bassGuard=BassGuard()
        comparisonReady=false
    }
    func listen(_ mode:String){
        if mode=="Normal" {
            comparison=nil
            listenMode=mode
            publish()
            return
        }
        guard enhanced,isRunning,comparisonReady else {return}
        if comparison==nil {
            let recent=analyzer.recentEnergy()
            guard recent.seconds>=3,let scale=ListeningComparison(bands:mix.bands,power:recent.spectrum,rate:rate) else {return}
            comparison=(mix,scale)
        }
        listenMode=mode
        publish()
    }
    func startDefault(){
        guard !isRunning else {return}
        if native {
            guard let id=systemDefaultOutputDevice(),let name=getDeviceName(id),!name.lowercased().contains("blackhole") else {
                errorMessage="Select a physical output in System Settings → Sound first.";return
            }
            setOutputDevice(id)
        } else if let id=systemDefaultOutputDevice(),let input=AudioDeviceManager().findBlackHole(),input.id != id {
            setInputDevice(input.id);setOutputDevice(id)
        }
        start()
    }
    // Manual and adaptive EQ share this single triple-buffer producer.
    private func publish() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard rate > 0 else { return }
        previousEnhanced=enhanced
        let base=automatic() ? headroom.apply(eqGains) : eqGains
        if enhanced {
            let system=endpoint
            mix=MixPlan.make(base,volume:level,listeningLevel:systemVolume?.scalar,rate:rate,speaker:system.family == .mr4,
                compensate:feature("contour"),match:matchCut,protect:feature("reserve"),
                endpoint:system,bassTrim:bassGuard.trim,punchTrim:bassGuard.punchTrim)
            if bassGuard.punchTrim>0 || bassGuard.trim.contains(where:{$0>0}) {
                let withoutGuard=MixPlan.make(base,volume:level,listeningLevel:systemVolume?.scalar,rate:rate,speaker:system.family == .mr4,
                    compensate:feature("contour"),match:matchCut,protect:false,endpoint:system)
                appliedBass=(0..<3).map{withoutGuard.bands[$0]-mix.bands[$0]}
            } else {appliedBass=[0,0,0]}
            if reduceBass {mix.removeDepthBoost()}
            // Compare a fixed EQ plan. Always honour lower gain, including mute.
            if let trial=comparison {
                mix=trial.scale.render(trial.plan,mode:listenMode,ceiling:mix.gain)
            }
        } else {
            if comparison != nil {resetListening()}
            appliedBass=[0,0,0]
            mix=MixPlan(bands:base,gain:level)
        }
        if renderedBands != mix.bands { renderedBands=mix.bands }
        SMConfigure(render,mix.bands,eqBypassed,mix.gain)
    }
    func confirmRelease() -> Bool {
        guard native && isRunning else {return true}
        let alert=NSAlert()
        alert.messageText="Pause playback before releasing system audio"
        alert.informativeText = systemVolume != nil ? "EQ and limiting will stop. Mac volume and mute stay in effect." : "Sonoir volume, mute and limiting will stop. The monitor may play at its full hardware setting."
        alert.addButton(withTitle:"Keep processing")
        alert.addButton(withTitle:"Continue")
        return alert.runModal() == .alertSecondButtonReturn
    }

    @Published var waitingForAudio = true
    private var lastSignal: UInt64 = 0
    @Published var isRunning = false
    @Published var selectedInputDeviceID: AudioDeviceID?
    @Published var selectedOutputDeviceID: AudioDeviceID?
    @Published var errorMessage: String?

    // Software volume control (0.0 to 1.0)
    @Published var softwareVolume: Float = 1.0

    // Device info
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
        if #available(macOS 14.4, *) {
            #if PUBLIC_RELEASE
            native=UserDefaults.standard.object(forKey:"sm_native") as? Bool ?? true
            #else
            native = UserDefaults.standard.object(forKey:"sm_native") as? Bool ?? (AudioDeviceManager().findBlackHole() == nil)
            #endif
        }
        volumeKeys.onFailure={ [weak self] in self?.refreshKeys() }
        keyObserver=NotificationCenter.default.addObserver(forName:.GCKeyboardDidConnect,object:nil,queue:.main){[weak self] _ in self?.refreshKeys()}
        _ = GCKeyboard.coalesced
        installRecoveryHooks()
        // Auto-start on launch if audio was running when the app last quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.recover(reason: "launch")
        }
    }

    deinit {
        if let keyObserver { NotificationCenter.default.removeObserver(keyObserver) }
        removeVolumeListeners()
        removeRecoveryHooks()
        cleanup()
    }

    /// Keeps the engine in sync with the EQ model even while the menu bar window is closed.
    @MainActor func attach(eqModel: EQModel) {
        volumeKeys.model = eqModel
        setAllGains(eqModel.bands)
        setBypass(!eqModel.isEnabled)
        setVolume(eqModel.volume)
        eqModel.$bands.sink { [weak self] in self?.setAllGains($0) }.store(in: &eqCancellables)
        eqModel.$isEnabled.sink { [weak self] in self?.setBypass(!$0) }.store(in: &eqCancellables)
        eqModel.$volume.sink { [weak self] in self?.setVolume($0) }.store(in: &eqCancellables)
        onOutputDeviceChanged = { [weak eqModel] _, uid, name in
            eqModel?.onDeviceChanged(deviceUID: uid, deviceName: name)
        }
    }

    @MainActor func setVolume(_ volume: Float) {
        if comparison != nil && volume != softwareVolume {resetListening()}
        softwareVolume = max(0.0, min(1.0, volume))
        publish()
    }


    @MainActor func setAllGains(_ gains: [Float]) {
        guard gains.count == 10 else { return }
        eqGains = gains
        publish()
    }

    @MainActor func setBypass(_ bypass: Bool) {
        eqBypassed = bypass
        publish()
    }

    func setInputDevice(_ deviceID: AudioDeviceID) {
        // Re-selecting the same device (e.g. every time the window opens) no longer restarts audio.
        guard deviceID != selectedInputDeviceID, deviceID != selectedOutputDeviceID else { return }
        restoreRoute()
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
        guard deviceID != selectedInputDeviceID, DeviceInfo.getDeviceUID(deviceID) != nil, getDeviceName(deviceID) != nil,
              deviceID != selectedOutputDeviceID || outputDeviceUID == nil else { return }
        let restart = isRunning
        if restart { stopEngine() }
        updateOutputDeviceInfo(deviceID)
        if let uid = outputDeviceUID {
            UserDefaults.standard.set(uid, forKey: RecoveryKeys.outputUID)
        }

        if restart { startEngine() }
    }

    // Keep the route kind even if the old device disappears before the default changes.
    private var outputRoute = DeviceInfo.Route.other

    private func updateOutputDeviceInfo(_ deviceID: AudioDeviceID) {
        selectedOutputDeviceID = deviceID

        // Get device info
        if let name = getDeviceName(deviceID),
           let uid = DeviceInfo.getDeviceUID(deviceID) {
            if uid != outputDeviceUID {resetListening()}
            outputRoute = DeviceInfo.Route(uid: uid, transport: DeviceInfo.transport(deviceID))
            outputDeviceUID = uid
            outputDeviceName = name

            // Notify about device change
            onOutputDeviceChanged?(deviceID, uid, name)
            configureVolume()
        }
    }

    private func getDeviceName(_ id: AudioDeviceID) -> String? {
        DeviceInfo.stringProperty(id, kAudioDevicePropertyDeviceNameCFString)
    }

    /// Called by the Start button.
    func start() {
        guard (native || selectedInputDeviceID != nil), selectedOutputDeviceID != nil else {
            errorMessage = "Select BlackHole and an output first"
            return
        }
        wantsRunning = true
        failedRecoveries = 0
        if !native, let id = selectedInputDeviceID, let uid = DeviceInfo.getDeviceUID(id) {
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
        shutdown()
        errorMessage = nil
    }

    func shutdown() {
        stopEngine()
        restoreRoute()
    }

    private func startEngine(restoring:Bool=false) {
        guard !isRunning else { return }

        guard let outputDeviceID = selectedOutputDeviceID, let uid = outputDeviceUID,
              DeviceInfo.getDeviceUID(outputDeviceID) == uid else { errorMessage = "Choose an output"; return }
        configureVolume()
        do {
            let inputDeviceID: AudioDeviceID
            if native, #available(macOS 14.4, *) {
                guard systemDefaultOutputDevice() == outputDeviceID,
                      getDeviceName(outputDeviceID)?.lowercased().contains("blackhole") == false else {
                    wantsRunning = false
                    errorMessage = "Set macOS output to the selected physical speakers first"
                    return
                }
                let backend = NativeCapture()
                inputDeviceID = try backend.open()
                capture = backend
                selectedInputDeviceID = inputDeviceID
            } else {
                guard let id = selectedInputDeviceID, id != outputDeviceID else {
                    errorMessage = "Choose BlackHole and a separate output"; return
                }
                guard AVCaptureDevice.authorizationStatus(for:.audio) == .authorized else {
                    if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
                        AVCaptureDevice.requestAccess(for:.audio) { _ in }
                    }
                    errorMessage = "Allow microphone access for BlackHole"; return
                }
                inputDeviceID = id
            }
            let inputRate = try getDeviceSampleRate(inputDeviceID)
            let outputRate = try getDeviceSampleRate(outputDeviceID)
            let supported = 44100.0...384000.0
            if native {
                // Only retune our private aggregate. Bluetooth may expose just one rate.
                if inputRate != outputRate && supported.contains(outputRate) {
                    _ = setDeviceSampleRate(inputDeviceID, sampleRate: outputRate)
                }
            } else if inputRate != outputRate || !supported.contains(inputRate) {
                // Prefer matching the virtual device to the physical clock.
                for candidate in [outputRate,inputRate,48000,44100,96000] where supported.contains(candidate) {
                    if try getDeviceSampleRate(inputDeviceID) != candidate,
                       !setDeviceSampleRate(inputDeviceID, sampleRate: candidate) { continue }
                    if try getDeviceSampleRate(outputDeviceID) != candidate,
                       !setDeviceSampleRate(outputDeviceID, sampleRate: candidate) { continue }
                    break
                }
            }
            let workingSampleRate = try getDeviceSampleRate(inputDeviceID)
            let playbackRate = try getDeviceSampleRate(outputDeviceID)
            guard supported.contains(workingSampleRate), playbackRate == workingSampleRate else {
                let message = "Unsupported audio rates (capture \(workingSampleRate) Hz, output \(playbackRate) Hz)"
                throw NSError(domain:"Audio", code:1, userInfo:[NSLocalizedDescriptionKey:message])
            }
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

            // Create input unit (captures from BlackHole)
            inputUnit = try createInputUnit(deviceID: inputDeviceID, format: &streamFormat)

            // Create output unit (plays to output device)
            outputUnit = try createOutputUnit(deviceID: outputDeviceID, format: &streamFormat)

            rate = workingSampleRate
            analyzer.setSampleRate(rate)
            analyzer.reset()
            matchCut=0
            lastWindow=(0,0,0)
            windowTrack=nil
            trackFrames=0; trackHeavy=0
            SMPrepare(render, inputUnit, rate)
            lastSignal = 0
            waitingForAudio = true
            headroom = Headroom()
            previousFill = nil
            trendStart = nil
            drift = "Measuring buffer trend"
            audioDiagnostics = []
            clampBaseline=nil
            publish()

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

            nextKeys = .distantPast
            isRunning = true
            updateKeys()
            if !native { claimRouteIfNeeded() }
            errorMessage = nil

        } catch {
            if native {
                // Explicit starts report errors immediately. Retry a previously
                // working route after transient wake/format failures.
                if restoring && failedRecoveries<5 { noteFailedRecovery() } else { wantsRunning=false }
            }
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
        var committed = false
        defer { if !committed { AudioComponentInstanceDispose(audioUnit) } }
        // Enable input, disable output
        var enableIO: UInt32 = 1
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO,
                                      kAudioUnitScope_Input, 1, &enableIO, UInt32(MemoryLayout<UInt32>.size))
        try check(status, "enable input")
        enableIO = 0
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_EnableIO,
                                      kAudioUnitScope_Output, 0, &enableIO, UInt32(MemoryLayout<UInt32>.size))
        try check(status, "disable input monitoring")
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
        try check(status, "input format")
        // Set input callback
        var callbackStruct = SMCaptureCallback(render)
        status = AudioUnitSetProperty(audioUnit, kAudioOutputUnitProperty_SetInputCallback,
                                      kAudioUnitScope_Global, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        try check(status, "capture callback")
        status = AudioUnitInitialize(audioUnit)
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not initialize input unit"])
        }
        committed = true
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
        var committed = false
        defer { if !committed { AudioComponentInstanceDispose(audioUnit) } }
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
        try check(status, "output format")
        // Set render callback
        var callbackStruct = SMPlaybackCallback(render)
        status = AudioUnitSetProperty(audioUnit, kAudioUnitProperty_SetRenderCallback,
                                      kAudioUnitScope_Input, 0, &callbackStruct, UInt32(MemoryLayout<AURenderCallbackStruct>.size))
        try check(status, "output callback")
        status = AudioUnitInitialize(audioUnit)
        guard status == noErr else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Could not initialize output unit"])
        }
        committed = true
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
        resetListening()
        volumeKeys.stop()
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
        rate = 0
        capture = nil
        if native { selectedInputDeviceID = nil }
    }

    private func check(_ status: OSStatus, _ operation: String) throws {
        guard status != noErr else { return }
        throw NSError(domain:NSOSStatusErrorDomain, code:Int(status),
                      userInfo:[NSLocalizedDescriptionKey:"\(operation) failed (\(status))"])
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

        // Respect an explicit switch to another output.
        var defaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            if self.native && self.wantsRunning && self.systemDefaultOutputDevice() != self.selectedOutputDeviceID {
                if let next = self.systemDefaultOutputDevice(), let uid = DeviceInfo.getDeviceUID(next),
                   DeviceInfo.Route(uid: uid, transport: DeviceInfo.transport(next)).follows(self.outputRoute) {
                    self.stopEngine()
                    self.setOutputDevice(next)
                    self.startEngine(restoring: true)
                    return
                }
                guard self.isRunning else { return }
                if let old=self.selectedOutputDeviceID, !self.isDeviceAlive(old) {
                    self.stopEngine()
                    self.scheduleRecovery(after:2,reason:"output disconnected")
                    return
                }
                self.stop()
                self.errorMessage = "Output changed — select the new output and start again"
                return
            }
            guard let owned = self.ownedRoute else { return }
            if self.systemDefaultOutputDevice() != self.deviceID(forUID: owned.input) { self.ownedRoute = nil }
        }
        if AudioObjectAddPropertyListenerBlock(system, &defaultAddress, DispatchQueue.main, defaultBlock) == noErr {
            defaultOutputListener = defaultBlock
        }

        // 3. Mac woke, displays woke, or the screen was unlocked.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspaceObservers.append(ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.refreshKeys()
                self?.scheduleRecovery(after: 3.0, reason: name.rawValue)
            })
        }
        let unlocked = Notification.Name("com.apple.screenIsUnlocked")
        distributedObservers.append(DistributedNotificationCenter.default().addObserver(forName: unlocked, object: nil, queue: .main) { [weak self] _ in
            self?.refreshKeys()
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
        refreshSystemVolume()
        if isRunning && native && keysWanted && AXIsProcessTrusted() {volumeKeys.maintain()}
        updateKeys()
        guard wantsRunning else { return }
        if isRunning {
            let s = SMInspect(render)
            waitingForAudio = s.signal == lastSignal
            lastSignal = s.signal
            let before = headroom.trim
            let previousBass=bassGuard.trim, previousPunch=bassGuard.punchTrim
            let recent=analyzer.recentEnergy()
            let ready=enhanced && analyzer.isActive && recent.seconds>=3 && !waitingForAudio
            if ready != comparisonReady {comparisonReady=ready}
            if comparison != nil && (!ready || matchingID() != windowTrack) {listen("Normal")}
            if comparison == nil {
                if enhanced && feature("bassGuard") {
                    let samples=Double(max(1,s.frames &- lastWindow.frames))
                    let stressed=Double(s.stressed &- lastWindow.stress)/samples
                    bassGuard.update(recent.bands,stressed:stressed,active:ready)
                    bassGuard.updatePunch(ready && endpoint.family == .mr5 && recent.punch)
                } else {bassGuard=BassGuard()}
            }
            if comparison == nil && automatic() && !eqBypassed {
                headroom.update(frames:s.frames, stressed:s.stressed, gains:enhanced ? mix.bands : eqGains, rate:rate,
                                volume:mix.gain)
            } else if comparison == nil { headroom = Headroom() }
            let oldCut=matchCut
            var desired:Float=0
            if enhanced && matchingID() != nil {
                if let (loud,peak)=trackPlan() {
                    let margin=20*log10(max(level,0.00001))
                    desired=max(feature("match") ? loud:0,feature("reserve") ? max(0,peak+margin):0)
                } else if feature("match") {desired=analyzer.trackCut}
            }
            if comparison == nil {matchCut += min(0.5,max(-0.5,desired-matchCut))}
            if bassGuard.punchTrim != previousPunch || bassGuard.trim != previousBass || headroom.trim != before || oldCut != matchCut || previousEnhanced != enhanced { publish() }
            let count=Double(max(1,s.frames &- lastWindow.frames))
            let recentClamps=clampBaseline.map {s.clamps >= $0 ? s.clamps-$0 : 0} ?? 0
            clampBaseline=s.clamps
            let currentID=matchingID()
            if currentID != windowTrack {
                windowTrack=currentID
                trackFrames=0; trackHeavy=0
            } else if currentID != nil && !waitingForAudio {
                trackFrames+=count
                trackHeavy+=Double(s.stressed &- lastWindow.stress)
            }
            let busy=100*Double(s.limited &- lastWindow.limited)/count
            let heavy=100*Double(s.stressed &- lastWindow.stress)/count
            lastWindow=(s.frames,s.limited,s.stressed)
            let delta = Int(s.fill) - Int(previousFill ?? s.fill)
            previousFill = s.fill
            let drops = s.underruns + s.overruns
            if let start = trendStart, start.drops == drops {
                let elapsed = Double(s.frames - start.frames) / rate
                if elapsed >= 60 {
                    let change = Double(Int(s.fill) - Int(start.fill))
                    drift = String(format:"Buffer trend %+.0f frames/min", change * 60 / elapsed)
                    trendStart = (s.frames, s.fill, drops)
                }
            } else {
                trendStart = (s.frames, s.fill, drops)
                drift = "Measuring buffer trend"
            }
            let reduction = -20 * log10(max(0.000001, Double(s.minimumGain)))
            let percent = Double(s.limited) * 100 / Double(max(1,s.frames))
            audioDiagnostics = [
                "Output · "+(outputDeviceName ?? "Unknown")+" · "+(systemVolume != nil ? "Mac volume" : volumeAvailable ? "Software volume" : "Device volume"),
                "Equipment · "+endpoint.label+" · "+listenMode,
                String(format:"Bass energy %.0f%% · total guard trim at 32 / 64 / 125 Hz %.2f / %.2f / %.2f dB",100*bassGuard.share,appliedBass[0],appliedBass[1],appliedBass[2]),
                String(format:"64 Hz transient trim applied %.2f dB",mix.transientReduction),
                eqBypassed ? "EQ bypassed" : String(format:"32 / 64 / 125 Hz · %+.2f / %+.2f / %+.2f dB",mix.bands[0],mix.bands[1],mix.bands[2]),
                String(format:"Output gain %.3f · last interval clamps %llu",mix.gain,recentClamps),
                "\(Int(rate)) Hz · buffer \(s.fill) frames (Δ \(delta))",
                String(format:"Last interval · limiting %.1f%% · >1 dB %.1f%%",busy,heavy),
                String(format:"Reserve %.1f dB · extra level cut %.1f dB",mix.reserve,mix.match),
                drift, String(format:"Automatic boost reduction %.2f dB",headroom.trim),
                "Under \(s.underruns) · over \(s.overruns) · I/O errors \(s.errors) · analysis skips \(s.skipped)",
                String(format:"Session limiter max %.1f dB · active %.1f%% · clamps %llu", reduction, percent, s.clamps)]
        }
        if isRunning && trackFrames>0 {
            audioDiagnostics.append(String(format:"Track · >1 dB %.2f%% over %.0f s",min(100,100*trackHeavy/trackFrames),trackFrames/rate))
        }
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

        if native {
            if isRunning && selectedOutputDeviceID == outputID && renderIsFresh(maxAge:2) { return }
            stopEngine()
            updateOutputDeviceInfo(outputID)
            guard systemDefaultOutputDevice()==outputID else {
                errorMessage="Waiting for saved system output"
                noteFailedRecovery()
                return
            }
            startEngine(restoring:true)
            if isRunning { failedRecoveries=0 }
            return
        }
        let saved = defaults.string(forKey: RecoveryKeys.inputUID)
        let resolved = saved == nil ? selectedInputDeviceID : saved.flatMap { deviceID(forUID: $0) }
        guard let inputID = resolved, isDeviceAlive(inputID) else {
            if isRunning { stopEngine() }
            errorMessage = "Waiting for BlackHole…"
            noteFailedRecovery()
            return
        }


        // Already healthy on the right devices: leave it alone (no audible gap).
        if isRunning,
           selectedOutputDeviceID == outputID,
           selectedInputDeviceID == inputID,
           renderIsFresh(maxAge: 1.5) {
            failedRecoveries = 0
            return
        }

        NSLog("Sonoir: restarting audio (%@)", reason)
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
    // Only reverse a route we actually changed, and only while it still belongs to us.
    private func claimRouteIfNeeded() {
        guard let input = selectedInputDeviceID, let output = selectedOutputDeviceID,
              systemDefaultOutputDevice() == output,
              getDeviceName(input)?.lowercased().contains("blackhole") == true,
              let source = DeviceInfo.getDeviceUID(input), let previous = outputDeviceUID else { return }
        if setDefault(input) { ownedRoute = (source, previous) }
    }

    private func restoreRoute() {
        defer { ownedRoute = nil }
        guard let owned = ownedRoute, let input = deviceID(forUID: owned.input),
              systemDefaultOutputDevice() == input, let previous = deviceID(forUID: owned.previous),
              isDeviceAlive(previous) else { return }
        _ = setDefault(previous)
    }

    private func setDefault(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,
            mScope:kAudioObjectPropertyScopeGlobal, mElement:kAudioObjectPropertyElementMain)
        var target = id
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil,
            UInt32(MemoryLayout<AudioDeviceID>.size), &target) == noErr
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
        guard let input = selectedInputDeviceID, let output = selectedOutputDeviceID,
              (try? getDeviceSampleRate(input)) == rate, (try? getDeviceSampleRate(output)) == rate else { return false }
        let stats = SMInspect(render)
        let last = min(stats.inputTime, stats.outputTime)
        guard last != 0 else { return false }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let now = mach_absolute_time()
        guard now >= last else { return true }
        let nanos = Double(now - last) * Double(timebase.numer) / Double(timebase.denom)
        return nanos < seconds * 1_000_000_000
    }
}
