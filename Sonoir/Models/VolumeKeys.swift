import AppKit
import ApplicationServices

enum VolumeCommand: Equatable {
    case up, down, mute
    static func decode(_ data:Int) -> VolumeCommand? {
        switch (data >> 16) & 65535 {
        case 0: return .up
        case 1: return .down
        case 7: return .mute
        default: return nil
        }
    }
    static func pressed(_ data:Int) -> Bool {
        ((data >> 8) & 255) == 10 && !(decode(data) == .mute && data & 1 != 0)
    }
    func next(_ value:Float, fine:Bool) -> Float {
        let step:Float = fine ? 0.01 : 0.05
        let result = value + (self == .up ? step : -step)
        return min(1,max(0,(result*100).rounded()/100))
    }
}

extension EQModel {
    func toggleSoftwareMute() {
        guard let uid = currentDeviceUID else { return }
        let key = "mute_previous_volume_" + uid
        if volume > 0 {
            UserDefaults.standard.set(volume,forKey:key)
            volume = 0
        } else {
            let previous = UserDefaults.standard.float(forKey:key)
            volume = previous > 0 ? min(1,previous) : 0.25
        }
    }
}

// A media tap needs to return even when the main thread is busy with UI or devices.
// The worker retains its callback context until its run loop exits.
private final class MediaListener {
    private let deliver: (VolumeCommand?, Bool) -> Void
    private(set) var port: CFMachPort?
    private var source: CFRunLoopSource?
    private var loop: CFRunLoop?
    init(_ deliver: @escaping (VolumeCommand?, Bool) -> Void) { self.deliver = deliver }

    var active: Bool {
        guard let port, let source, let loop else { return false }
        return CFMachPortIsValid(port) && CFRunLoopSourceIsValid(source)
            && CFRunLoopContainsSource(loop,source,.defaultMode) && CGEvent.tapIsEnabled(tap:port)
    }

    func install(at location: CGEventTapLocation) -> Bool {
        guard let tap = CGEvent.tapCreate(tap:location,
            place:.headInsertEventTap, options:.defaultTap,
            eventsOfInterest:CGEventMask(1) << NSEvent.EventType.systemDefined.rawValue,
            callback:{ _,type,event,ref in
                let pass = Unmanaged.passUnretained(event)
                guard let ref else {return pass}
                let listener = Unmanaged<MediaListener>.fromOpaque(ref).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let port=listener.port, CFMachPortIsValid(port) {
                        CGEvent.tapEnable(tap:port,enable:true)
                    }
                    listener.deliver(nil,false)
                    return pass
                }
                return autoreleasepool {
                    guard let e=NSEvent(cgEvent:event), e.type == .systemDefined,
                          e.subtype.rawValue == 8, let key=VolumeCommand.decode(e.data1) else {return pass}
                    if VolumeCommand.pressed(e.data1) {listener.deliver(key,e.modifierFlags.contains(.shift))}
                    return nil
                }
            }, userInfo:Unmanaged.passUnretained(self).toOpaque()) else {return false}
        guard let source=CFMachPortCreateRunLoopSource(nil,tap,0) else {
            CFMachPortInvalidate(tap)
            return false
        }
        self.port=tap
        self.source=source
        let ready=DispatchSemaphore(value:0)
        let worker=Thread { [self] in
            let runLoop=CFRunLoopGetCurrent()!
            loop=runLoop
            CFRunLoopAddSource(runLoop,source,.defaultMode)
            CGEvent.tapEnable(tap:tap,enable:true)
            ready.signal()
            withExtendedLifetime(self) {CFRunLoopRun()}
        }
        worker.name="Sonoir volume keys"
        worker.qualityOfService = .userInitiated
        worker.start()
        ready.wait()
        if active {return true}
        invalidate()
        return false
    }

    func invalidate() {
        if let port {CFMachPortInvalidate(port)}
        if let source {CFRunLoopSourceInvalidate(source)}
        if let loop {CFRunLoopStop(loop)}
    }
}

// Main thread only. An enabled tap can still be downstream of another volume utility.
final class VolumeKeys {
    var onFailure:(()->Void)?
    private var generation=0
    weak var model: EQModel?
    private var listener: MediaListener?
    private var panel: NSPanel?
    private var hide: Timer?
    var active:Bool {listener?.active == true}
    private var received=false
    private var interruptions=0
    private var renewals=0
    private var lastActivity:TimeInterval=0
    private var failure="Volume keys waiting to start"
    var status:String {
        guard active else {return listener == nil ? failure : "Volume listener interrupted"}
        let state=received ? "key received" : "waiting for a key"
        return "Volume keys active — "+state+" · interruptions \(interruptions) · renewals \(renewals)"
    }
    func stop() {
        generation &+= 1
        listener?.invalidate()
        listener=nil
        received=false
        failure="Volume keys waiting to start"
        hide?.invalidate()
        panel?.orderOut(nil)
    }
    deinit {stop()}

    func start() {
        guard !active,model != nil else {return}
        stop()
        let token=generation
        for location in [CGEventTapLocation.cgSessionEventTap,.cgAnnotatedSessionEventTap] {
            let tap=MediaListener { [weak self] key,fine in
                DispatchQueue.main.async { [weak self] in
                    guard let self,self.generation==token,let model=self.model else {return}
                    guard let key else {
                        self.interruptions+=1
                        if !self.active {self.onFailure?()}
                        return
                    }
                    self.lastActivity=ProcessInfo.processInfo.systemUptime
                    self.received=true
                    if key == .mute {model.toggleSoftwareMute()}
                    else {model.volume=key.next(model.volume,fine:fine)}
                    self.show(model.volume)
                }
            }
            if tap.install(at:location) {
                listener=tap
                lastActivity=ProcessInfo.processInfo.systemUptime
                return
            }
        }
        failure=AXIsProcessTrusted() ? "macOS refused both volume listeners" : "Listener unavailable — permission needed"
    }

    func maintain() {
        guard listener != nil else {return}
        if !active {
            interruptions+=1
            stop()
            return
        }
        // A silent listener has no reliable way to distinguish a lost key from no input.
        // Renew after a quiet interval only. Never rotate during key repeat.
        if ProcessInfo.processInfo.systemUptime-lastActivity >= 60 {
            renewals+=1
            stop()
        }
    }

    private func show(_ value:Float) {
        guard let screen = NSScreen.main else { return }
        let window = panel ?? NSPanel(contentRect:NSRect(x:0,y:0,width:200,height:46),
            styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        if panel == nil {
            panel = window
            window.level = .statusBar
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
            window.isOpaque = false
            window.backgroundColor = .clear
            let label = NSTextField(labelWithString:"")
            label.frame = NSRect(x:0,y:0,width:200,height:46)
            label.wantsLayer = true
            label.layer?.cornerRadius = 15
            label.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
            label.font = .monospacedDigitSystemFont(ofSize:14,weight:.medium)
            label.textColor = .white
            label.alignment = .center
            window.contentView = label
        }
        let percent = Int((value*100).rounded())
        (window.contentView as? NSTextField)?.stringValue = "\nSonoir   " + (percent == 0 ? "Muted" : "\(percent)%")
        window.setFrameOrigin(NSPoint(x:screen.visibleFrame.midX-100,y:screen.visibleFrame.minY+76))
        window.orderFrontRegardless()
        hide?.invalidate()
        let timer = Timer(timeInterval:1.1,repeats:false) { [weak window] _ in window?.orderOut(nil) }
        RunLoop.main.add(timer,forMode:.common)
        hide = timer
    }
}
