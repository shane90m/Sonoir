import AudioToolbox
import Foundation
import CoreAudio

// MARK: - Device Profile

struct DeviceProfile: Codable, Identifiable {
    var id: String { deviceUID }
    let deviceUID: String
    let deviceName: String
    var eqBands: [Double]  // 10 bands, -12 to +12
    var volume: Float      // 0.0 to 1.0 (for HDMI/software volume)
    var isEQEnabled: Bool

    init(deviceUID: String, deviceName: String, eqBands: [Double] = Array(repeating: 0.0, count: 10), volume: Float = 1.0, isEQEnabled: Bool = true) {
        self.deviceUID = deviceUID
        self.deviceName = deviceName
        self.eqBands = eqBands
        self.volume = volume
        self.isEQEnabled = isEQEnabled
    }
}

// MARK: - Device Profile Manager

class DeviceProfileManager: ObservableObject {
    static let shared = DeviceProfileManager()

    @Published private(set) var profiles: [String: DeviceProfile] = [:]

    private let profilesKey = "SoundMax.DeviceProfiles"

    init() {
        loadProfiles()
    }

    // MARK: - Profile Management

    func profile(for deviceUID: String) -> DeviceProfile? {
        return profiles[deviceUID]
    }

    func saveProfile(_ profile: DeviceProfile) {
        profiles[profile.deviceUID] = profile
        persistProfiles()
    }

    func saveCurrentSettings(for deviceUID: String, deviceName: String, eqBands: [Double], volume: Float, isEQEnabled: Bool) {
        let profile = DeviceProfile(
            deviceUID: deviceUID,
            deviceName: deviceName,
            eqBands: eqBands,
            volume: volume,
            isEQEnabled: isEQEnabled
        )
        saveProfile(profile)
    }

    func deleteProfile(for deviceUID: String) {
        profiles.removeValue(forKey: deviceUID)
        persistProfiles()
    }

    func hasProfile(for deviceUID: String) -> Bool {
        return profiles[deviceUID] != nil
    }

    // MARK: - Persistence

    private func loadProfiles() {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([String: DeviceProfile].self, from: data) else {
            return
        }
        profiles = decoded
    }

    private func persistProfiles() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        UserDefaults.standard.set(data, forKey: profilesKey)
    }
}

// MARK: - Device Info Helper

struct DeviceInfo {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let hasVolumeControl: Bool
    let isHDMI: Bool

    static func getDeviceUID(_ id: AudioDeviceID) -> String? {
        stringProperty(id, kAudioDevicePropertyDeviceUID)
    }

    static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var result: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: result))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr,
              let result else { return nil }
        return result.takeRetainedValue() as String
    }
    enum Route {
        case bluetooth, headphoneJack, other

        init(uid: String, transport: UInt32?) {
            if transport == kAudioDeviceTransportTypeBluetooth {
                self = .bluetooth
            } else if uid == "BuiltInHeadphoneOutputDevice" {
                self = .headphoneJack
            } else {
                self = .other
            }
        }

        func follows(_ previous: Route) -> Bool {
            (previous == .bluetooth && self == .headphoneJack) ||
            (previous == .headphoneJack && self == .bluetooth)
        }
    }

    static func transport(_ deviceID: AudioDeviceID) -> UInt32? {
        // Check transport type
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var transportType: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)

        let status = AudioObjectGetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &size,
            &transportType
        )

        return status == noErr ? transportType : nil
    }

    static func isHDMIDevice(_ deviceID: AudioDeviceID) -> Bool {
        let type = transport(deviceID)
        return type == kAudioDeviceTransportTypeHDMI || type == kAudioDeviceTransportTypeDisplayPort
    }

    static func getInfo(for deviceID: AudioDeviceID, name: String) -> DeviceInfo? {
        guard let uid = getDeviceUID(deviceID) else { return nil }

        let hasVolume = OutputVolume.read(deviceID) != nil
        let isHDMI = isHDMIDevice(deviceID)

        return DeviceInfo(
            id: deviceID,
            uid: uid,
            name: name,
            hasVolumeControl: hasVolume,
            isHDMI: isHDMI
        )
    }
}

// Only use a whole-output control. Writing individual channels can destroy stereo balance.
struct OutputVolume: Equatable {
    let device: AudioDeviceID
    let selector: AudioObjectPropertySelector
    let scalar: Float
    let muted: Bool

    static func useSystem(available: Bool, softwareOverride: Bool?, savedLevel: Float, keys: Bool) -> Bool {
        // Preserve existing attenuation, mute and opt-in keys on upgrade.
        available && !(softwareOverride ?? (savedLevel < 1 || keys))
    }

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    static func read(_ device: AudioDeviceID) -> OutputVolume? {
        func readBits(_ selector: AudioObjectPropertySelector) -> UInt32? {
            var property = address(selector)
            var writable: DarwinBoolean = false
            var bits: UInt32 = 0
            var size: UInt32 = 4
            guard AudioObjectHasProperty(device, &property),
                  AudioObjectIsPropertySettable(device, &property, &writable) == noErr, writable.boolValue,
                  AudioObjectGetPropertyData(device, &property, 0, nil, &size, &bits) == noErr,
                  size == 4 else { return nil }
            return bits
        }
        guard let mute = readBits(kAudioDevicePropertyMute), mute <= 1 else { return nil }
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            if let bits = readBits(selector) {
                let value = Float(bitPattern: bits)
                if (0...1).contains(value) {
                    return OutputVolume(device: device, selector: selector, scalar: value, muted: mute == 1)
                }
            }
        }
        return nil
    }

    func write(scalar value: Float?) -> Bool {
        var property = Self.address(value == nil ? kAudioDevicePropertyMute : selector)
        var bits: UInt32 = value?.bitPattern ?? (muted ? 0 : 1)
        return AudioObjectSetPropertyData(device, &property, 0, nil, 4, &bits) == noErr
    }
}
