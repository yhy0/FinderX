import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// 零轮询事件驱动的系统 HUD 监听服务：
/// 1. CoreAudio 默认输出设备音量 & 静音变化（无需辅助功能权限）
/// 2. Apple Music / Spotify 正在播放分布式通知（原生零权限）
/// 3. 系统亮度快捷键变化（仅在按键瞬间通过 DisplayServices 读取当前亮度）
@MainActor
final class SystemHUDMonitorService {
    static let shared = SystemHUDMonitorService()

    private var isStarted = false
    private var settingsObserver: NSObjectProtocol?

    // CoreAudio listeners
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var activeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var activeVolumeAddress: AudioObjectPropertyAddress?
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var muteListenerBlock: AudioObjectPropertyListenerBlock?
    private var hasSeededVolumeBaseline = false
    private var lastReportedVolume: Float = -1
    private var lastReportedMute: Bool?

    // Media DistributedNotificationCenter observers
    private var musicObserver: NSObjectProtocol?
    private var spotifyObserver: NSObjectProtocol?
    private var lastMediaSignature: String = ""

    // Brightness key monitors (global + local when Finder X is frontmost)
    private var brightnessKeyMonitor: Any?
    private var brightnessLocalKeyMonitor: Any?
    private typealias DisplayServicesGetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private var getBrightnessFunc: DisplayServicesGetBrightnessFunc?
    private var didProbeDisplayServices = false

    private init() {}

    func start() {
        if settingsObserver == nil {
            settingsObserver = NotificationCenter.default.addObserver(
                forName: .appSettingsDidChange,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard note.affectsSettingsDomain(.hud) else { return }
                Task { @MainActor in
                    self?.syncEnabledState()
                }
            }
        }
        syncEnabledState()
    }

    func stop() {
        if let obs = settingsObserver {
            NotificationCenter.default.removeObserver(obs)
            settingsObserver = nil
        }
        teardownListeners()
    }

    private func syncEnabledState() {
        let shouldRun = AppSettings.shared.dynamicIslandHUDEnabled && AppSettings.shared.systemMediaVolumeHUDEnabled
        if shouldRun && !isStarted {
            setupListeners()
        } else if !shouldRun && isStarted {
            teardownListeners()
        }
    }

    private func setupListeners() {
        isStarted = true
        installAudioListeners()
        installMediaListeners()
        installBrightnessMonitor()
    }

    private func teardownListeners() {
        isStarted = false
        removeAudioListeners()
        removeMediaListeners()
        removeBrightnessMonitor()
    }

    // MARK: - CoreAudio Volume & Mute

    private func installAudioListeners() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.rebindDefaultOutputDevice()
            }
        }
        defaultDeviceListenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            block
        )

        rebindDefaultOutputDevice()
    }

    private func removeAudioListeners() {
        unbindActiveDevice()
        if let block = defaultDeviceListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                DispatchQueue.main,
                block
            )
            defaultDeviceListenerBlock = nil
        }
        hasSeededVolumeBaseline = false
        lastReportedVolume = -1
        lastReportedMute = nil
    }

    private func rebindDefaultOutputDevice() {
        unbindActiveDevice()

        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return }

        activeDeviceID = deviceID
        hasSeededVolumeBaseline = false

        let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.handleAudioStateChanged()
            }
        }
        let muteBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.handleAudioStateChanged()
            }
        }
        volumeListenerBlock = volBlock
        muteListenerBlock = muteBlock

        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if !AudioObjectHasProperty(deviceID, &volAddr) {
            volAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            )
        }
        activeVolumeAddress = volAddr
        AudioObjectAddPropertyListenerBlock(deviceID, &volAddr, DispatchQueue.main, volBlock)

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, muteBlock)

        // Seed baseline silently so launching the app never pops a spurious volume HUD
        let (vol, muted) = readCurrentVolumeAndMute(deviceID: deviceID)
        lastReportedVolume = vol ?? -1
        lastReportedMute = muted
        hasSeededVolumeBaseline = true
    }

    private func unbindActiveDevice() {
        guard activeDeviceID != kAudioObjectUnknown else { return }
        if let volBlock = volumeListenerBlock {
            var volAddr = activeVolumeAddress ?? AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(activeDeviceID, &volAddr, DispatchQueue.main, volBlock)
            volumeListenerBlock = nil
            activeVolumeAddress = nil
        }
        if let muteBlock = muteListenerBlock {
            var muteAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(activeDeviceID, &muteAddr, DispatchQueue.main, muteBlock)
            muteListenerBlock = nil
        }
        activeDeviceID = kAudioObjectUnknown
    }

    private func handleAudioStateChanged() {
        guard isStarted, activeDeviceID != kAudioObjectUnknown else { return }
        let (volOpt, muted) = readCurrentVolumeAndMute(deviceID: activeDeviceID)
        guard let vol = volOpt else { return }

        if !hasSeededVolumeBaseline {
            lastReportedVolume = vol
            lastReportedMute = muted
            hasSeededVolumeBaseline = true
            return
        }

        let volumeDelta = abs(vol - lastReportedVolume)
        let muteChanged = (lastReportedMute != muted)
        guard volumeDelta >= 0.005 || muteChanged else { return }

        lastReportedVolume = vol
        lastReportedMute = muted

        // 佩戴耳机（AirPods / 蓝牙耳机 / 有线耳机）时，系统会弹出原生耳机音量胶囊，
        // 避免同时出现两个重叠的音量胶囊，仅保留耳机原生胶囊。
        if isHeadphoneOutputDevice(activeDeviceID) {
            return
        }

        let symbol: String
        if muted || vol <= 0.001 {
            symbol = "speaker.slash.fill"
        } else if vol < 0.33 {
            symbol = "speaker.wave.1.fill"
        } else if vol < 0.67 {
            symbol = "speaker.wave.2.fill"
        } else {
            symbol = "speaker.wave.3.fill"
        }

        DynamicIslandHUD.shared.showMeter(
            symbol: symbol,
            label: L("音量", "Volume"),
            level: Double(vol),
            accentColor: .controlAccentColor,
            isMuted: muted
        )
    }

    private func isHeadphoneOutputDevice(_ deviceID: AudioDeviceID) -> Bool {
        // 1. Check transport type (Bluetooth / Bluetooth LE audio devices like AirPods, Beats, headphones)
        var transportType: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &transportAddr, 0, nil, &transportSize, &transportType) == noErr {
            if transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE {
                return true
            }
        }

        // 2. Check active output data source (wired 3.5mm headphones report 'hdpn')
        var dataSource: UInt32 = 0
        var dataSourceSize = UInt32(MemoryLayout<UInt32>.size)
        var dataSourceAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &dataSourceAddr, 0, nil, &dataSourceSize, &dataSource) == noErr {
            // 'hdpn' == kIOAudioOutputPortSubTypeHeadphones
            if dataSource == 0x6864706E {
                return true
            }
        }

        // 3. Fallback: inspect localized device name for common headphone keywords
        var unmanagedName: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nameAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let gotName = withUnsafeMutablePointer(to: &unmanagedName) { ptr in
            AudioObjectGetPropertyData(deviceID, &nameAddr, 0, nil, &nameSize, ptr) == noErr
        }
        if gotName, let name = unmanagedName?.takeRetainedValue() as String? {
            let lower = name.lowercased()
            let keywords = ["airpods", "headphone", "headset", "earphone", "earbuds", "beats", "bose", "耳机"]
            if keywords.contains(where: { lower.contains($0) }) {
                return true
            }
        }

        return false
    }

    private func readCurrentVolumeAndMute(deviceID: AudioDeviceID) -> (Float?, Bool) {
        var volume: Float32 = 0
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var volOK = AudioObjectGetPropertyData(deviceID, &volAddr, 0, nil, &volSize, &volume) == noErr
        if !volOK {
            var ch1Addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            )
            volOK = AudioObjectGetPropertyData(deviceID, &ch1Addr, 0, nil, &volSize, &volume) == noErr
        }

        var muteVal: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let muteOK = AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &muteVal) == noErr

        return (volOK ? max(0, min(1, volume)) : nil, muteOK && muteVal != 0)
    }

    // MARK: - Media Now Playing (Apple Music & Spotify)

    private func installMediaListeners() {
        let dnc = DistributedNotificationCenter.default()
        musicObserver = dnc.addObserver(
            forName: Notification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let title = (note.userInfo?["Name"] as? String) ?? ""
            let artist = (note.userInfo?["Artist"] as? String) ?? ""
            let state = (note.userInfo?["Player State"] as? String) ?? ""
            Task { @MainActor in
                self?.handleMediaNotification(title: title, artist: artist, state: state, appName: "Music")
            }
        }

        spotifyObserver = dnc.addObserver(
            forName: Notification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let title = (note.userInfo?["Name"] as? String) ?? ""
            let artist = (note.userInfo?["Artist"] as? String) ?? ""
            let state = (note.userInfo?["Player State"] as? String) ?? ""
            Task { @MainActor in
                self?.handleMediaNotification(title: title, artist: artist, state: state, appName: "Spotify")
            }
        }
    }

    private func removeMediaListeners() {
        let dnc = DistributedNotificationCenter.default()
        if let obs = musicObserver {
            dnc.removeObserver(obs)
            musicObserver = nil
        }
        if let obs = spotifyObserver {
            dnc.removeObserver(obs)
            spotifyObserver = nil
        }
        lastMediaSignature = ""
    }

    private func handleMediaNotification(title: String, artist: String, state: String, appName: String) {
        guard isStarted, !title.isEmpty else { return }
        let lower = state.lowercased()
        guard lower == "playing" || lower == "paused" else { return }

        let signature = "\(appName)|\(title)|\(artist)|\(lower)"
        guard signature != lastMediaSignature else { return }
        lastMediaSignature = signature

        DynamicIslandHUD.shared.showMedia(
            title: title,
            artist: artist,
            isPlaying: lower == "playing",
            appName: appName
        )
    }

    // MARK: - Display Brightness (Key-Event Triggered, Zero Polling)

    private func installBrightnessMonitor() {
        probeDisplayServicesIfNeeded()
        guard getBrightnessFunc != nil else { return }

        brightnessKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            self?.handleBrightnessSystemEvent(event)
        }
        brightnessLocalKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            self?.handleBrightnessSystemEvent(event)
            return event
        }
    }

    private func handleBrightnessSystemEvent(_ event: NSEvent) {
        // NX_SUBTYPE_AUX_CONTROL_BUTTONS == 8
        guard event.subtype.rawValue == 8 else { return }
        let data1 = event.data1
        let keyCode = (data1 & 0xFFFF_0000) >> 16
        let keyFlags = data1 & 0x0000_FFFF
        let isKeyDown = ((keyFlags & 0xFF00) >> 8) == 0xA
        // NX_KEYTYPE_BRIGHTNESS_UP == 2, NX_KEYTYPE_BRIGHTNESS_DOWN == 3
        guard isKeyDown, keyCode == 2 || keyCode == 3 else { return }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 65_000_000)
            self.reportCurrentDisplayBrightness()
        }
    }

    private func removeBrightnessMonitor() {
        if let monitor = brightnessKeyMonitor {
            NSEvent.removeMonitor(monitor)
            brightnessKeyMonitor = nil
        }
        if let monitor = brightnessLocalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            brightnessLocalKeyMonitor = nil
        }
    }

    private func probeDisplayServicesIfNeeded() {
        guard !didProbeDisplayServices else { return }
        didProbeDisplayServices = true
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let sym = dlsym(handle, "DisplayServicesGetBrightness") else {
            return
        }
        getBrightnessFunc = unsafeBitCast(sym, to: DisplayServicesGetBrightnessFunc.self)
    }

    private func reportCurrentDisplayBrightness() {
        guard isStarted, let fn = getBrightnessFunc else { return }
        var brightness: Float = 0
        let err = fn(CGMainDisplayID(), &brightness)
        guard err == 0, brightness >= 0, brightness <= 1 else { return }

        let symbol = brightness < 0.45 ? "sun.min.fill" : "sun.max.fill"
        DynamicIslandHUD.shared.showMeter(
            symbol: symbol,
            label: L("亮度", "Brightness"),
            level: Double(brightness),
            accentColor: .systemYellow,
            isMuted: false
        )
    }
}
