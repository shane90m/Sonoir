import SwiftUI
import CoreAudio

final class ContentViewUIState: ObservableObject {
    @Published var selectedInputID: AudioDeviceID? = nil
    @Published var selectedOutputID: AudioDeviceID? = nil
    @Published var showingSavePreset = false
    @Published var showingAutoEQ = false
    @Published var showingHelp = false
    @Published var newPresetName = ""
}

struct ContentView: View {
    // Plain StateObject instead of @State: @State is a compiler macro in recent SDKs
    // and the Command Line Tools can't expand it.
    @StateObject private var ui = ContentViewUIState()
    @EnvironmentObject var audioEngine: AudioEngine
    @EnvironmentObject var eqModel: EQModel
    @StateObject private var deviceManager = AudioDeviceManager()
    @StateObject private var presetManager = PresetManager()

    @StateObject private var launchAtLogin = LaunchAtLogin()

    @EnvironmentObject var router: GenreRouter
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            header
            NowPlayingView()
                .padding(.top, 23)
            curveControls
                .padding(.top, 20)
            EQPlotView(gains: eqModel.bands,
                       assigned: router.enabled ? router.baseGains : nil,
                       curveName: curveName,
                       enabled: eqModel.isEnabled) { band, gain in
                router.userDidAdjust()
                eqModel.bands[band] = gain
            }
            .padding(.top, 17)
            volumeControl
                .padding(.top, 20)
            Rectangle()
                .fill(FlowPalette(scheme).divider)
                .frame(height: 1)
                .padding(.top, 17)
            autoRow
                .padding(.top, 14)
            deviceControls
                .padding(.top, 14)
        }
        .padding(.horizontal, 22)
        .padding(.top, 21)
        .padding(.bottom, 18)
        .frame(width: 434)
        .onAppear {
            deviceManager.refreshDevices()
            setupDeviceChangeCallback()
            syncEQToEngine()
            autoSelectDevices()
            ui.selectedOutputID = audioEngine.selectedOutputDeviceID
        }
        // Keep the menus in step when the engine reconnects devices by itself.
        .onReceive(audioEngine.$selectedOutputDeviceID) { id in
            deviceManager.refreshDevices()
            if ui.selectedOutputID != id { ui.selectedOutputID = id }
        }
        .onReceive(audioEngine.$selectedInputDeviceID) { id in
            if ui.selectedInputID != id { ui.selectedInputID = id }
        }
        .onChange(of: eqModel.bands) { newValue in
            audioEngine.setAllGains(newValue)
        }
        .onChange(of: eqModel.isEnabled) { newValue in
            audioEngine.setBypass(!newValue)
        }
        .onChange(of: eqModel.volume) { newValue in
            audioEngine.setVolume(newValue)
        }
        .sheet(isPresented: $ui.showingSavePreset) {
            savePresetSheet
        }
    }

    private func setupDeviceChangeCallback() {
        audioEngine.onOutputDeviceChanged = { _, uid, name in
            DispatchQueue.main.async {
                eqModel.onDeviceChanged(deviceUID: uid, deviceName: name)
                // Sync volume from profile to engine
                audioEngine.setVolume(eqModel.volume)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 17))
                .accessibilityHidden(true)

            Text("SoundMax")
                .font(.system(size: 15, weight: .semibold))
                .popover(isPresented: $ui.showingHelp) {
                    helpView
                }

            Spacer()

            Image(systemName: "gearshape")
                .font(.system(size: 15))
                .foregroundColor(.secondary)
                .frame(width: 26, height: 26)
                .overlay(PopupOverlay(accessibilityName: "Settings", help: "Settings", items: gearItems))
                .popover(isPresented: $router.showingSettings) {
                    GenreSettingsView()
                        .environmentObject(router)
                        .environmentObject(eqModel)
                }

            Toggle("Enable EQ", isOn: $eqModel.isEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()
                .help("EQ on or off")
        }
        .frame(height: 26)
    }

    private func gearItems() -> [PopupItem] {
        var items: [PopupItem] = [
            PopupItem(title: "Accounts, curves and learning…") { router.showingSettings = true },
            .separator
        ]
        if let device = eqModel.currentDeviceName {
            if eqModel.hasDeviceProfile {
                items.append(PopupItem(title: "Profile saved for \(device)"))
                items.append(PopupItem(title: "Delete output profile") { eqModel.deleteCurrentDeviceProfile() })
            } else {
                items.append(PopupItem(title: "Save output profile for \(device)") { eqModel.saveCurrentAsDeviceProfile() })
            }
            items.append(.separator)
        }
        items.append(PopupItem(title: "Launch at login", checked: launchAtLogin.isEnabled) {
            launchAtLogin.isEnabled.toggle()
        })
        items.append(PopupItem(title: audioEngine.isRunning ? "Stop processing" : "Start processing") {
            if audioEngine.isRunning { audioEngine.stop() } else { audioEngine.start() }
        })
        // Where Spotify and the cover art stand, so a problem isn't silent.
        items.append(.separator)
        if !router.isConnected {
            items.append(PopupItem(title: "Spotify: not connected (playlist rules are off)"))
        } else if let problem = router.spotifyProblem {
            items.append(PopupItem(title: "Spotify problem: " + String(problem.prefix(70))))
        } else {
            items.append(PopupItem(title: "Spotify: connected"))
        }
        if let track = router.track {
            items.append(PopupItem(title: track.artworkURL == nil ? "Cover art: no address found" : "Cover art: address found"))
        }
        // What the app is doing, in its own words.
        let diagnostics = [router.enabled ? router.status : "",
                           router.enabled ? router.adaptiveNote : "",
                           audioEngine.errorMessage ?? ""].filter { !$0.isEmpty }
        if !diagnostics.isEmpty {
            items.append(.separator)
            items += diagnostics.map { PopupItem(title: String($0.prefix(90))) }
        }
        items.append(.separator)
        items.append(PopupItem(title: "Help") { ui.showingHelp = true })
        items.append(PopupItem(title: "Quit SoundMax") { NSApplication.shared.terminate(nil) })
        return items
    }

    private var helpView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Help")
                .font(.headline)

            Divider()

            Group {
                helpRow(icon: "slider.vertical.3", title: "EQ curve", desc: "Drag a point, or use the arrow keys. Double-click to centre it")
                helpRow(icon: "speaker.wave.2", title: "Volume", desc: "Software volume for HDMI outputs")
                helpRow(icon: "square.and.arrow.down", title: "Presets", desc: "Select or save EQ configurations")
                helpRow(icon: "headphones", title: "AutoEQ", desc: "Apply headphone correction curves")
                helpRow(icon: "hifispeaker", title: "Device Profiles", desc: "EQ settings saved per output device")
                helpRow(icon: "power", title: "Start/Stop", desc: "In the gear menu")
            }

            Divider()

            HStack {
                Text("Tip: Set system output to BlackHole 2ch")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding()
        .frame(width: 280)
    }

    private func helpRow(icon: String, title: String, desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundColor(.accentColor)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
            }
        }
    }

    // MARK: - Curve name, presets, headphones, reset

    private var presetName: String {
        if let preset = eqModel.selectedBuiltInPreset, preset.values == eqModel.bands { return preset.rawValue }
        if let preset = eqModel.selectedCustomPreset, preset.values == eqModel.bands { return preset.name }
        return "Custom"
    }

    /// With Auto EQ on, the curve chosen for this track; once you change it, what you chose.
    private var curveName: String {
        guard router.enabled else { return presetName }
        // A preset picked for now shows its name; a dragged band keeps the assigned name.
        if router.temporarilyAdjusted && presetName != "Custom" { return presetName }
        return router.activeCurve?.title ?? "Normal"
    }

    private var curveControls: some View {
        HStack(spacing: 5) {
            HStack(spacing: 8) {
                Text(curveName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(FlowPalette(scheme).field))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(FlowPalette(scheme).divider))
            .overlay(PopupOverlay(accessibilityName: "Curve: \(curveName)", help: curveName, items: presetItems))
            .frame(maxWidth: 210, alignment: .leading)

            FlowIconButton(symbol: "plus", name: "Save preset") {
                ui.newPresetName = ""
                ui.showingSavePreset = true
            }

            FlowIconButton(symbol: "headphones", name: "Headphone correction") {
                ui.showingAutoEQ = true
            }
            .popover(isPresented: $ui.showingAutoEQ) {
                AutoEQView()
                    .environmentObject(eqModel)
                    .environmentObject(router)
            }

            Spacer()

            Button {
                router.userDidAdjust()
                eqModel.reset()
            } label: {
                Label("Reset", systemImage: "arrow.counterclockwise")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Reset all bands to 0 dB")
        }
    }

    private func presetItems() -> [PopupItem] {
        var items: [PopupItem] = BuiltInPreset.allCases.map { preset in
            PopupItem(title: preset.rawValue, checked: presetName == preset.rawValue) {
                router.userDidAdjust()
                eqModel.applyBuiltInPreset(preset)
            }
        }
        if !presetManager.customPresets.isEmpty {
            items.append(.separator)
            items += presetManager.customPresets.map { preset in
                PopupItem(title: preset.name, checked: presetName == preset.name) {
                    router.userDidAdjust()
                    eqModel.applyCustomPreset(preset)
                }
            }
        }
        if let custom = eqModel.selectedCustomPreset, custom.values == eqModel.bands {
            items.append(.separator)
            items.append(PopupItem(title: "Delete “\(custom.name)”") {
                presetManager.deletePreset(custom)
                router.userDidAdjust()
                eqModel.applyBuiltInPreset(.flat)
            })
        }
        return items
    }

    // MARK: - Volume

    private var volumeControl: some View {
        let available = audioEngine.outputDeviceNeedsVolumeControl
        return VStack(spacing: 3) {
            HStack(spacing: 12) {
                Button(action: toggleMute) {
                    Image(systemName: available && eqModel.volume == 0 ? "speaker.slash.fill" : "speaker.fill")
                        .foregroundColor(.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!available)
                .help(eqModel.volume == 0 ? "Unmute" : "Mute")
                .accessibilityLabel(eqModel.volume == 0 ? "Unmute" : "Mute")

                Slider(value: $eqModel.volume, in: 0...1)
                    .controlSize(.small)
                    .disabled(!available)
                    .help(available ? "Software volume" : "This output has its own volume control")
                    .accessibilityLabel("Volume")

                Image(systemName: "speaker.wave.2.fill")
                    .foregroundColor(.secondary)
                    .accessibilityHidden(true)

                Text(available ? "\(Int(eqModel.volume * 100))%" : "—")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
            if !available {
                Text("Use this output’s own volume control")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }
        }
    }

    /// Mute is software volume at zero. The level to return to is remembered per output,
    /// so it survives closing the app while muted.
    private func toggleMute() {
        let key = "mute_previous_volume_" + (audioEngine.outputDeviceUID ?? "default")
        if eqModel.volume > 0 {
            UserDefaults.standard.set(eqModel.volume, forKey: key)
            eqModel.volume = 0
        } else {
            let previous = UserDefaults.standard.float(forKey: key)
            eqModel.volume = previous > 0 ? previous : 0.25     // nothing remembered: come back quietly
        }
    }

    // MARK: - Auto EQ

    private var sourceText: String {
        guard router.enabled else { return "Manual" }
        if let source = router.matchSource, let curve = router.activeCurve {
            return "\(source) · \(curve.title)"
        }
        return "Playlist & genre"
    }

    private var autoRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .foregroundColor(FlowPalette(scheme).accent)
                .accessibilityHidden(true)
            Text("Auto EQ")
                .font(.system(size: 12.5, weight: .medium))
            Text(sourceText)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(router.status)
            Toggle("Auto EQ", isOn: $router.enabled)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
    }

    // MARK: - Routing

    private var deviceControls: some View {
        HStack(spacing: 10) {
            deviceField(title: "Input", symbol: "arrow.right.to.line",
                        selected: ui.selectedInputID, devices: deviceManager.inputDevices,
                        items: { deviceItems(input: true) })
            deviceField(title: "Output", symbol: "display",
                        selected: ui.selectedOutputID, devices: deviceManager.outputDevices,
                        items: { deviceItems(input: false) })
        }
    }

    private func deviceField(title: String, symbol: String, selected: AudioDeviceID?,
                             devices: [AudioDevice], items: @escaping () -> [PopupItem]) -> some View {
        let name = devices.first { $0.id == selected }?.name ?? "Select…"
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundColor(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                Text(name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundColor(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 11).fill(FlowPalette(scheme).field))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(FlowPalette(scheme).divider))
        .overlay(PopupOverlay(accessibilityName: "\(title): \(name)", help: name, items: items))
    }

    private func deviceItems(input: Bool) -> [PopupItem] {
        deviceManager.refreshDevices()
        let devices = input ? deviceManager.inputDevices : deviceManager.outputDevices
        let selected = input ? ui.selectedInputID : ui.selectedOutputID
        return devices.map { device in
            PopupItem(title: device.name, checked: device.id == selected) {
                if input {
                    ui.selectedInputID = device.id
                    audioEngine.setInputDevice(device.id)
                } else {
                    ui.selectedOutputID = device.id
                    audioEngine.setOutputDevice(device.id)
                }
            }
        }
    }

    private var savePresetSheet: some View {
        VStack(spacing: 16) {
            Text("Save Preset")
                .font(.headline)

            TextField("Preset Name", text: $ui.newPresetName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)

            HStack {
                Button("Cancel") {
                    ui.showingSavePreset = false
                }

                Button("Save") {
                    if !ui.newPresetName.isEmpty {
                        presetManager.savePreset(name: ui.newPresetName, values: eqModel.bands)
                        ui.showingSavePreset = false
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(ui.newPresetName.isEmpty)
            }
        }
        .padding()
        .frame(width: 280)
    }

    private func syncEQToEngine() {
        audioEngine.setAllGains(eqModel.bands)
        audioEngine.setBypass(!eqModel.isEnabled)
    }

    private func autoSelectDevices() {
        if let blackhole = deviceManager.findBlackHole() {
            ui.selectedInputID = blackhole.id
            audioEngine.setInputDevice(blackhole.id)
        }
    }
}

#if DEBUG
#Preview {
    ContentView()
        .environmentObject(AudioEngine())
        .environmentObject(EQModel())
        .environmentObject(GenreRouter(eqModel: EQModel(), analyzer: SpectrumAnalyzer()))
}
#endif

