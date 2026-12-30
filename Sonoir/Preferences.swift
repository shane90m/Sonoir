import SwiftUI
final class Page:ObservableObject {
    @Published var name:String
    @Published var offerComparison=false
    @Published var trial:BassTrial?
    @Published var song=""
    init(_ name:String){self.name=name}
}
struct Preferences:View {
    @AppStorage("betaAutomaticChecks") private var automaticChecks = true
    @ObservedObject var selection:Page
    @EnvironmentObject var e:AudioEngine
    @EnvironmentObject var m:EQModel
    @EnvironmentObject var r:GenreRouter
    @EnvironmentObject var login:LaunchAtLogin
    var body:some View {
        HStack(spacing:0){
            VStack(alignment:.leading,spacing:5){
                ForEach(["General","Audio","Intelligence","Personalisation","Accounts","Storage","Diagnostics"],id:\.self){ page in
                    Button {selection.name=page} label:{
                        Text(page).frame(maxWidth:.infinity,alignment:.leading).padding(8)
                            .background(selection.name==page ? Color.accentColor.opacity(0.23):Color.clear,in:RoundedRectangle(cornerRadius:7))
                    }.buttonStyle(.plain)
                }
                Spacer()
                Text("Sonoir 16.11.2 beta").foregroundStyle(.secondary).font(.caption)
            }.padding(14).frame(width:175).background(.bar)
            Divider()
            VStack(alignment:.leading,spacing:16) {
                Text(selection.name).font(.title2.bold())
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        pageBody
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(3)
                }
            }.padding(22)
        }.frame(width:680,height:540)
    }
    func feature(_ id:String,_ title:String)->some View{
        Toggle(title,isOn:Binding(get:{e.feature(id)},set:{_ in e.toggleFeature(id);e.objectWillChange.send()}))
    }
    private var equipmentPanel:some View {
        VStack(alignment:.leading,spacing:7) {
            Picker("Listening through",selection:Binding(get:{e.equipment},set:{e.equipment=$0})) {
                ForEach(ListeningSystem.choices,id: \.self){name in Text(name).tag(name)}
            }.disabled(e.outputDeviceUID==nil)
            Text(e.endpoint.label).font(.headline)
            let caps=e.endpoint.caps
            Text(String(format:"Automatic boost limits · 32 Hz +%.2f dB · 64 Hz +%.2f dB · 125 Hz +%.2f dB",caps[0],caps[1],caps[2])).font(.caption)
            if !e.feature("enhanced") || !r.enabled || !m.isEnabled {
                Text("Enable EQ, Auto EQ and Output enhancements to use these limits.").font(.caption)
            }
            Text(e.endpoint.detail).font(.caption)
            Text("Saved for this Mac output. If you swap speakers or headphones on the same jack, display or interface, update this choice.").font(.caption).foregroundStyle(.secondary)
        }
    }
    private var listeningPanel:some View {
        VStack(alignment:.leading,spacing:8) {
            Text("Listening comparison").font(.headline)
            Picker("Compare",selection:Binding(get:{e.listenMode},set:{e.listen($0)})){
                ForEach(["Normal","Processed","No 64 boost","Flat"],id: \.self){name in Text(name).tag(name)}
            }.pickerStyle(.segmented).labelsHidden().disabled(!e.comparisonReady && e.listenMode=="Normal")
            Text(e.comparisonReady ? "Compare at approximately matched levels with the limiter on. No 64 boost removes only positive 64 Hz gain from the frozen EQ. Normal resumes live EQ." : "Play music for a few seconds with EQ, Auto EQ, adaptation and output enhancements enabled.").font(.caption)
        }.onDisappear {if e.listenMode != "Normal" {e.listen("Normal")}}
    }
    @MainActor @ViewBuilder private var calibration:some View {
        Text("Bass preference").font(.headline)
        Text(e.endpoint.label+" · "+(e.outputDeviceName ?? "Choose an output")).font(.caption)
        if let trial=selection.trial, trial.key==e.bassPreferenceKey {
            if trial.complete {
                Text(trial.reduce ? "You preferred less bass boost on at least two tracks. Automatic 64 Hz boost is off for this setup." : "Your setup will use the 16.11 reference sound.")
                Button("Done"){selection.trial=nil}
            } else {
                let track=r.matchingID ?? selection.song.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
                let fresh = !track.isEmpty && !trial.tracks.contains(track)
                Text("Track \(trial.tracks.count+1) of 3").font(.headline)
                Text("Play a different familiar song for each round. Switch between A and B on the same passage without changing volume. Levels are approximately matched. Choose Tie if unsure.")
                if r.matchingID==nil {
                    TextField("Enter a distinct song name for system audio",text:$selection.song)
                        .disabled(e.listenMode != "Normal")
                    Text("Keep the same song playing until you vote. Names stay in memory only.").font(.caption)
                } else {Text(r.track?.title ?? "Identified track")}
                if trial.tracks.contains(track) {Text("Choose another song to continue.")}
                else if !e.comparisonReady {Text("Play music with EQ, Auto EQ, adaptation and output enhancements on.").font(.caption)}
                else if e.listenMode=="Normal" && e.renderedBands[1]<0.1 {
                    Text("No meaningful 64 Hz boost to compare. Let the track settle or try a different song.").font(.caption)
                }
                HStack {
                    ForEach(["A","B"],id: \.self){letter in
                        Button(e.listenMode==trial.mode(letter) ? "Playing "+letter : "Listen "+letter){
                            if e.listenMode=="Normal" {selection.trial?.restartPair()}
                            guard let mode=selection.trial?.mode(letter) else {return}
                            e.listen(mode)
                            if e.listenMode==mode {selection.trial?.heardVersion(letter)}
                        }
                    }
                }.disabled(!fresh || !e.comparisonReady || (e.listenMode=="Normal" && e.renderedBands[1]<0.1))
                HStack {
                    ForEach(["A","B","Tie"],id: \.self){answer in
                        Button(answer=="Tie" ? "Tie / unsure" : "Prefer "+answer){
                            guard e.listenMode != "Normal",trial.key==e.bassPreferenceKey,
                                  selection.trial?.vote(answer,track:track)==true else {return}
                            e.listen("Normal")
                            selection.song=""
                            if let result=selection.trial,result.complete {e.setBassPreference(result.reduce)}
                        }
                    }
                }.disabled(!fresh || trial.heard.count<2 || e.listenMode=="Normal")
                Button("Skip and use 16.11 sound"){useReference()}
            }
        } else {
            Text(e.reduceBass ? "Automatic 64 Hz boost is off for this setup." : "Using the 16.11 reference sound.")
            Text("Compare two bass settings on three songs. The result is saved only on this Mac for this output and speaker model. Starting again resets the previous bass choice.").font(.caption)
            HStack {
                Button("Start three-track test"){
                    useReference()
                    selection.trial=BassTrial(key:e.bassPreferenceKey)
                }
                Button("Use 16.11 sound"){useReference()}
            }.disabled(e.outputDeviceUID==nil)
        }
    }
    @MainActor private func useReference(){
        selection.trial=nil
        selection.song=""
        e.setBassPreference(false)
    }
    @ViewBuilder var volumeAccess:some View {
        if e.keyPermissionMissing {
            Text("Volume keys need permission").font(.headline)
            Text("In Privacy & Security, look for "+e.permissionLabel+". Choose this copy of Sonoir. Leave access off if you prefer the slider.")
            HStack {
                Button("Review volume key access…"){e.requestVolumeAccess()}
                Button("Show app in Finder"){NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])}
            }
        }
    }
    @ViewBuilder var pageBody:some View {
        switch selection.name {
        case "Welcome":
            Text("1. Choose your speakers or headphones in Mac Sound settings. Pause playback and set a comfortable hardware volume before starting.")
            Text("2. Sonoir needs system sound to apply EQ. Audio from other apps is processed on this Mac. Sonoir stores measurements, not recordings. Before macOS 14.4, use BlackHole 2ch and allow audio input.")
            Text("You can skip Music access and keyboard control. The equaliser and volume slider still work. Sonoir never needs Full Disk Access.")
            Button(e.isRunning ? "Continue":"Start processing"){
                e.startDefault()
                if e.isRunning {UserDefaults.standard.set(true,forKey:"sm164_setup");selection.offerComparison=true;selection.name="Audio"}
            }
            if let error=e.errorMessage {Text(error).foregroundStyle(.red)}
            Text("For speakers connected to a headphone jack, display or interface, choose their model under Audio → Listening through.")
            Text("3. Choose Calibrate to compare three familiar songs, or Skip for the 16.11 sound. You can repeat this in Personalisation.")
            Text("Click the Sonoir S in the menu bar to open the equaliser. Pause before stopping EQ or quitting as volume may rise.")
        case "General":
            #if PUBLIC_RELEASE
            Button("Setup guide"){selection.name="Welcome"}
            #endif
            Button("Open Login Items"){login.settings()}
            Toggle("Check GitHub for Beta updates at launch and daily", isOn: $automaticChecks)
            Button("Check for Updates…"){ BetaUpdates.shared.checkNow() }
            Text("Checks send no listening data. You choose when to download and install.")
            Toggle("Launch at login",isOn:$login.isEnabled)
            Text(login.status).foregroundStyle(.secondary)
            Text("Left-click the menu bar icon for playback controls. Right-click for quick actions and Quit.")
            Button("Show running app in Finder"){NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])}
        case "Audio":
            Text(e.outputDeviceName ?? "Select an output").font(.headline)
            if e.outputDeviceUID == nil {
                Text("Choose Output in the menu bar player first. For speakers connected to the Mac headphone jack, select External Headphones.")
            } else {
                equipmentPanel
                if selection.offerComparison {
                    Divider()
                    Text("Which sound do you prefer?").font(.headline)
                    Text("Try a three-track bass comparison or skip to use the 16.11 reference sound. Each speaker keeps its own limits.").font(.caption)
                    HStack {
                        Button("Calibrate") {
                            selection.offerComparison=false
                            useReference()
                            selection.trial=BassTrial(key:e.bassPreferenceKey)
                            selection.name="Personalisation"
                        }
                        Button("Skip") { useReference(); selection.offerComparison=false }
                    }
                }
            }
            if m.hasDeviceProfile {
                Button("Delete output profile…",role:.destructive){
                    let a=NSAlert();a.messageText="Delete the saved profile for this output?"
                    a.addButton(withTitle:"Cancel");a.addButton(withTitle:"Delete")
                    if a.runModal() == .alertSecondButtonReturn {m.deleteCurrentDeviceProfile()}
                }
            } else {Button("Save output profile"){m.saveCurrentAsDeviceProfile()}.disabled(m.currentDeviceUID==nil)}
            Divider()
            if #available(macOS 14.4,*) {
                Toggle("Native capture",isOn:Binding(get:{e.native},set:{e.selectNative($0)})).disabled(e.isRunning)
                if e.isRunning { Text("Stop processing to change capture mode.").foregroundStyle(.secondary)}
            }
            if e.systemVolumeAvailable {
                Toggle("Use software volume for this output", isOn: Binding(
                    get: { e.systemVolume == nil }, set: { e.preferSoftware($0) }))
                    .disabled(e.isRunning)
                Text(e.systemVolume == nil
                     ? "Switching back to Mac volume removes software attenuation and mute. Pause first and lower Mac volume."
                     : "macOS controls volume and mute. If your monitor or hub ignores the slider, stop processing and enable software volume.")
            }
            if e.softwareKeysAvailable {
                Text("Optional keyboard control").font(.headline)
                Text("macOS grants broad control of your Mac for this feature. Sonoir uses it to intercept volume up, down and mute. It does not record what you type. You can use the slider without granting access.")
                volumeAccess
                Toggle("Use volume keys for this output",isOn:Binding(get:{e.keysWanted},set:{_ in e.toggleKeys();e.objectWillChange.send()}))
            }

        case "Intelligence":
            #if !PUBLIC_RELEASE
            Toggle("Learn recordings independently",isOn:Binding(get:{r.independent},set:{_ in r.switchMode()}))
            #endif
            feature("enhanced","Output enhancements with Auto EQ")
            Group {
                feature("match","Track level matching")
                feature("contour","Quiet listening compensation")
                feature("reserve","Predictive headroom")
                feature("bassGuard","Adaptive bass protection")
                if e.endpoint.family == .mr5 {
                    Text("On MR5, repeated bass attacks can reduce the 64 Hz boost to keep them distinct from sustained bass.").font(.caption)
                }
            }.disabled(!e.feature("enhanced"))
            #if PUBLIC_RELEASE
            Toggle("Adapt to each track",isOn:$r.adaptiveEnabled)
            #else
            GenreSettingsView(learning:true)
            #endif
        case "Personalisation":
            calibration.onChange(of:r.matchingID) { _ in
                if e.listenMode != "Normal" {e.listen("Normal")}
                selection.trial?.restartPair()
                selection.song=""
            }.onDisappear {
                if e.listenMode != "Normal" {e.listen("Normal")}
                selection.trial=nil
                selection.song=""
            }
            Divider()
            Text("Depth and warmth").font(.headline)
            Toggle("Adapt bass and warmth to each recording",isOn:$r.signature)
            Text("Uses the recording’s own low-frequency energy and dynamics. Leaves absent bass alone. Requires Auto EQ, independent learning and track adaptation.")
        case "Accounts":
            Text("Apple Music").font(.headline)
            Toggle("Read Music details and artwork",isOn:$r.musicDetails)
            Text("Play a song in the Mac Music app. Allow Automation if prompted. Without permission, Sonoir relies on playback notifications.")
            Text(r.musicStatus)
            #if !PUBLIC_RELEASE
            GenreSettingsView()
            #else
            Text("No account required. Other apps receive system EQ. Spotify account integration is unavailable in this beta.")
            #endif
        case "Storage":
            let db=r.recordings.database
            Text(db.summary).font(.headline)
            Text(db.message)
            Text(db.total)
            Text("Older learning files stay available for rollback. No raw audio is saved.")
            Button("Back up database"){db.backup();selection.objectWillChange.send()}.disabled(!db.ready)
            Button("Show profiles and backups"){NSWorkspace.shared.open(db.root)}
        default:
            Text(e.isRunning ? "Processing · "+(e.outputDeviceName ?? ""):"Processing stopped").font(.headline)
            if let error=e.errorMessage {Text(error).foregroundStyle(.red)}
            if e.native && e.keysWanted {
                if e.keyPermissionMissing {volumeAccess}
                else {
                    Text(e.volumeKeys.status)
                    Button("Retry volume keys"){e.retryKeys()}.disabled(!e.isRunning)
                }
            }
            Divider()
            Text("Recording").font(.headline)
            Text(r.status);Text(r.auditNote)
            Divider()
            listeningPanel
            Text("Engine and protection").font(.headline)
            if e.isRunning {ForEach(e.audioDiagnostics,id:\.self){Text($0).monospacedDigit()}}
            Divider()
            #if !PUBLIC_RELEASE
            Text(r.spotifyProblem ?? (r.isConnected ? "Spotify connected":"Spotify disconnected"))
            #endif
            Button("Save technical report…"){
                let panel=NSSavePanel()
                panel.nameFieldStringValue="Sonoir-report.txt"
                if panel.runModal() == .OK,let url=panel.url {
                    let rows=["Sonoir 16.11.2",ProcessInfo.processInfo.operatingSystemVersionString,e.native ? "Native":"Virtual input",e.isRunning ? "Active":"Stopped"]+e.audioDiagnostics
                    do {try rows.joined(separator:"\n").write(to:url,atomically:true,encoding:.utf8)}
                    catch {NSAlert(error:error).runModal()}
                }
            }
            Text(r.musicStatus)
            if r.track != nil {Text("Cover art · "+r.coverStatus)}
        }
    }
}
