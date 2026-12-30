import AppKit
import AudioToolbox
import CoreAudio
import Foundation

/// 零轮询事件驱动的系统 HUD 监听服务：
/// 1. CoreAudio 默认输出设备音量 & 静音变化（无需辅助功能权限）
/// 2. Apple Music / Spotify 正在播放分布式通知；QQ 音乐复用已有辅助功能权限与 CoreAudio 输出状态通知
/// 3. 系统亮度快捷键变化（仅在按键瞬间通过 DisplayServices 读取当前亮度）
@MainActor
final class SystemHUDMonitorService {
    static let shared = SystemHUDMonitorService()
    /// 默认输出设备、音量或静音状态变化通知（由 CoreAudio PropertyListener 零轮询触发）。
    static let audioOutputStateDidChange = Notification.Name("FinderX.audioOutputStateDidChange")

    struct AudioOutputDevice: Equatable, Sendable {
        let id: AudioDeviceID
        let name: String
        let symbol: String
        let isDefault: Bool
    }

    struct AudioOutputState: Equatable, Sendable {
        let deviceID: AudioDeviceID
        let deviceName: String
        let symbol: String
        let volume: Float?
        let isMuted: Bool
        let supportsVolumeControl: Bool
    }

    nonisolated private static let audioControlQueue = DispatchQueue(
        label: "com.local.FinderX.audioControl",
        qos: .userInitiated
    )

    private var isStarted = false
    private var isMonitoringActive = false
    private var controlCenterAudioObserverCount = 0
    private var settingsGeneration: UInt64 = 0
    private var settingsObserver: NSObjectProtocol?

    // CoreAudio listeners
    private var audioGeneration: UInt64 = 0
    private var defaultDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var activeDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var lastDefaultOutputDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var lastBluetoothDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var lastBluetoothNotificationAt: TimeInterval = -.infinity
    private var activeVolumeAddress: AudioObjectPropertyAddress?
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var muteListenerBlock: AudioObjectPropertyListenerBlock?
    private var hasSeededVolumeBaseline = false
    private var lastReportedVolume: Float = -1
    private var lastReportedMute: Bool?

    // Media DistributedNotificationCenter observers
    private var mediaSubscription: UUID?
    private var lastMediaSignature: String = ""

    // Brightness key monitors (global + local when Finder X is frontmost)
    private var brightnessKeyMonitor: Any?
    private var brightnessLocalKeyMonitor: Any?
    private typealias DisplayServicesGetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private var getBrightnessFunc: DisplayServicesGetBrightnessFunc?
    private var didProbeDisplayServices = false

    private init() {}

    func start() {
        isMonitoringActive = true
        settingsGeneration &+= 1
        let currentSettingsGen = settingsGeneration
        if settingsObserver == nil {
            settingsObserver = NotificationCenter.default.addObserver(
                forName: .appSettingsDidChange,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard note.affectsSettingsDomain(.hud) else { return }
                Task { @MainActor in
                    guard let self, self.isMonitoringActive, self.settingsGeneration == currentSettingsGen else { return }
                    self.syncEnabledState()
                }
            }
        }
        syncEnabledState()
    }

    func stop() {
        isMonitoringActive = false
        settingsGeneration &+= 1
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
        if defaultDeviceListenerBlock == nil {
            installAudioListeners()
        }
        installMediaListeners()
        installBrightnessMonitor()
    }

    private func teardownListeners() {
        isStarted = false
        if controlCenterAudioObserverCount == 0 {
            removeAudioListeners()
        }
        removeMediaListeners()
        removeBrightnessMonitor()
    }

    /// 控制中心展开期间按需临时挂接 CoreAudio PropertyListener；面板关闭即注销，坚守零后台轮询。
    func beginControlCenterAudioObservation() {
        controlCenterAudioObserverCount += 1
        if defaultDeviceListenerBlock == nil {
            installAudioListeners()
        }
    }

    func endControlCenterAudioObservation() {
        controlCenterAudioObserverCount = max(0, controlCenterAudioObserverCount - 1)
        if controlCenterAudioObserverCount == 0 && !isStarted {
            removeAudioListeners()
        }
    }

    // MARK: - CoreAudio Volume & Mute

    private func installAudioListeners() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        audioGeneration &+= 1
        let currentAudioGen = audioGeneration
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.isStarted, self.audioGeneration == currentAudioGen else { return }
                self.rebindDefaultOutputDevice(isInitialBind: false)
            }
        }
        defaultDeviceListenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            block
        )

        rebindDefaultOutputDevice(isInitialBind: true)
    }

    private func removeAudioListeners() {
        audioGeneration &+= 1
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
        lastDefaultOutputDeviceID = kAudioObjectUnknown
        lastBluetoothDeviceID = kAudioObjectUnknown
        hasSeededVolumeBaseline = false
        lastReportedVolume = -1
        lastReportedMute = nil
    }

    private func rebindDefaultOutputDevice(isInitialBind: Bool) {
        guard isStarted else { return }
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

        let previousDeviceID = lastDefaultOutputDeviceID
        lastDefaultOutputDeviceID = deviceID
        activeDeviceID = deviceID
        hasSeededVolumeBaseline = false

        if !isInitialBind && previousDeviceID != kAudioObjectUnknown && previousDeviceID != deviceID {
            notifyBluetoothAudioSwitchIfNeeded(deviceID)
        }

        let currentAudioGen = audioGeneration
        let volBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.isStarted, self.audioGeneration == currentAudioGen else { return }
                self.handleAudioStateChanged()
            }
        }
        let muteBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.isStarted, self.audioGeneration == currentAudioGen else { return }
                self.handleAudioStateChanged()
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
        NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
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
        guard (isStarted || controlCenterAudioObserverCount > 0), activeDeviceID != kAudioObjectUnknown else { return }
        let (volOpt, muted) = readCurrentVolumeAndMute(deviceID: activeDeviceID)
        guard let vol = volOpt else {
            NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
            return
        }

        if !hasSeededVolumeBaseline {
            lastReportedVolume = vol
            lastReportedMute = muted
            hasSeededVolumeBaseline = true
            NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
            return
        }

        let volumeDelta = abs(vol - lastReportedVolume)
        let muteChanged = (lastReportedMute != muted)
        guard volumeDelta >= 0.005 || muteChanged else { return }

        lastReportedVolume = vol
        lastReportedMute = muted
        NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)

        guard isStarted else { return }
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
        if let name = audioDeviceName(deviceID) {
            let lower = name.lowercased()
            let keywords = ["airpods", "headphone", "headset", "earphone", "earbuds", "beats", "bose", "耳机"]
            if keywords.contains(where: { lower.contains($0) }) {
                return true
            }
        }

        return false
    }

    private func isBluetoothAudioDevice(_ deviceID: AudioDeviceID) -> Bool {
        var transportType: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(deviceID, &transportAddr, 0, nil, &transportSize, &transportType) == noErr else {
            return false
        }
        return transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    private func audioDeviceName(_ deviceID: AudioDeviceID) -> String? {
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
        guard gotName, let name = unmanagedName?.takeRetainedValue() as String? else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func bluetoothAudioSymbol(for deviceName: String) -> String {
        let lower = deviceName.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods.gen3" }
        if lower.contains("beats") { return "beats.headphones" }
        if lower.contains("homepod") || lower.contains("speaker") || lower.contains("音箱") { return "hifispeaker.fill" }
        return "headphones"
    }

    private func notifyBluetoothAudioSwitchIfNeeded(_ deviceID: AudioDeviceID) {
        guard isStarted else { return }
        guard isBluetoothAudioDevice(deviceID), let name = audioDeviceName(deviceID) else {
            // Leaving Bluetooth (e.g. A -> Built-in -> A) clears the debounce so reconnecting to A notifies again.
            lastBluetoothDeviceID = kAudioObjectUnknown
            lastBluetoothNotificationAt = -.infinity
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // Debounce duplicate events for the same device only; rapid switches to a different device must notify.
        if lastBluetoothDeviceID == deviceID && now - lastBluetoothNotificationAt < 1.2 {
            return
        }
        lastBluetoothDeviceID = deviceID
        lastBluetoothNotificationAt = now
        DynamicIslandHUD.shared.tryShowNonInterruptingStatus(
            symbol: bluetoothAudioSymbol(for: name),
            title: name,
            detail: L("已连接", "Connected"),
            accentColor: .systemBlue,
            duration: 1.8
        )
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

    // MARK: - 控制中心异步音频控制（全在后台串行队列执行，绝不阻塞主线程）

    func readCurrentAudioOutputState(completion: @escaping @MainActor (AudioOutputState) -> Void) {
        Self.audioControlQueue.async {
            let state = Self.readCurrentOutputStateOffMain()
            DispatchQueue.main.async { completion(state) }
        }
    }

    /// 仅在用户点击展开音频输出切换区时按需枚举一次系统中所有具备输出声道的音频设备。
    func listAudioOutputDevices(completion: @escaping @MainActor ([AudioOutputDevice]) -> Void) {
        Self.audioControlQueue.async {
            let devices = Self.enumerateOutputDevicesOffMain()
            DispatchQueue.main.async { completion(devices) }
        }
    }

    func setOutputVolume(_ volume: Float, completion: (@MainActor (AudioOutputState) -> Void)? = nil) {
        let clamped = max(0, min(1, volume))
        Self.audioControlQueue.async {
            let deviceID = Self.defaultOutputDeviceIDOffMain()
            if deviceID != kAudioObjectUnknown {
                _ = Self.writeVolumeOffMain(clamped, deviceID: deviceID)
                if clamped > 0.005 {
                    _ = Self.writeMuteOffMain(false, deviceID: deviceID)
                }
            }
            let state = Self.readCurrentOutputStateOffMain()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
                completion?(state)
            }
        }
    }

    /// 供顶部灵动岛悬停滚轮微调音量使用：在后台音频串行队列原子读当前音量并按步进增减，绝不阻塞主线程。
    func adjustOutputVolume(by delta: Float, completion: (@MainActor (AudioOutputState) -> Void)? = nil) {
        Self.audioControlQueue.async {
            let deviceID = Self.defaultOutputDeviceIDOffMain()
            if deviceID != kAudioObjectUnknown {
                let (curVol, _) = Self.readVolumeAndMuteOffMain(deviceID: deviceID)
                let next = max(0, min(1, (curVol ?? 0) + delta))
                _ = Self.writeVolumeOffMain(next, deviceID: deviceID)
                if next > 0.005 {
                    _ = Self.writeMuteOffMain(false, deviceID: deviceID)
                }
            }
            let state = Self.readCurrentOutputStateOffMain()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
                completion?(state)
            }
        }
    }

    func toggleOutputMute(completion: (@MainActor (AudioOutputState) -> Void)? = nil) {
        Self.audioControlQueue.async {
            let deviceID = Self.defaultOutputDeviceIDOffMain()
            if deviceID != kAudioObjectUnknown {
                let (_, muted) = Self.readVolumeAndMuteOffMain(deviceID: deviceID)
                _ = Self.writeMuteOffMain(!muted, deviceID: deviceID)
            }
            let state = Self.readCurrentOutputStateOffMain()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
                completion?(state)
            }
        }
    }

    func setDefaultOutputDevice(_ deviceID: AudioDeviceID, completion: (@MainActor (AudioOutputState) -> Void)? = nil) {
        Self.audioControlQueue.async {
            var target = deviceID
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            _ = AudioObjectSetPropertyData(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                0,
                nil,
                UInt32(MemoryLayout<AudioDeviceID>.size),
                &target
            )
            let state = Self.readCurrentOutputStateOffMain()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.audioOutputStateDidChange, object: nil)
                completion?(state)
            }
        }
    }

    nonisolated private static func defaultOutputDeviceIDOffMain() -> AudioDeviceID {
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
        return status == noErr ? deviceID : AudioDeviceID(kAudioObjectUnknown)
    }

    nonisolated private static func readVolumeAndMuteOffMain(deviceID: AudioDeviceID) -> (Float?, Bool) {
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

    nonisolated private static func supportsVolumeSetOffMain(deviceID: AudioDeviceID) -> Bool {
        var mainAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(deviceID, &mainAddr),
           AudioObjectIsPropertySettable(deviceID, &mainAddr, &settable) == noErr,
           settable.boolValue {
            return true
        }
        var ch1Addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: 1
        )
        if AudioObjectHasProperty(deviceID, &ch1Addr),
           AudioObjectIsPropertySettable(deviceID, &ch1Addr, &settable) == noErr,
           settable.boolValue {
            return true
        }
        return false
    }

    nonisolated private static func writeVolumeOffMain(_ volume: Float, deviceID: AudioDeviceID) -> Bool {
        var value = Float32(max(0, min(1, volume)))
        let size = UInt32(MemoryLayout<Float32>.size)
        var mainAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        if AudioObjectHasProperty(deviceID, &mainAddr),
           AudioObjectIsPropertySettable(deviceID, &mainAddr, &settable) == noErr,
           settable.boolValue,
           AudioObjectSetPropertyData(deviceID, &mainAddr, 0, nil, size, &value) == noErr {
            return true
        }
        var wrote = false
        for channel: UInt32 in [1, 2] {
            var chAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: channel
            )
            if AudioObjectHasProperty(deviceID, &chAddr),
               AudioObjectIsPropertySettable(deviceID, &chAddr, &settable) == noErr,
               settable.boolValue,
               AudioObjectSetPropertyData(deviceID, &chAddr, 0, nil, size, &value) == noErr {
                wrote = true
            }
        }
        return wrote
    }

    nonisolated private static func writeMuteOffMain(_ muted: Bool, deviceID: AudioDeviceID) -> Bool {
        var value: UInt32 = muted ? 1 : 0
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(deviceID, &addr),
              AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
              settable.boolValue else { return false }
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }

    nonisolated private static func deviceNameOffMain(_ deviceID: AudioDeviceID) -> String {
        var unmanagedName: Unmanaged<CFString>?
        var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var nameAddr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let ok = withUnsafeMutablePointer(to: &unmanagedName) { ptr in
            AudioObjectGetPropertyData(deviceID, &nameAddr, 0, nil, &nameSize, ptr) == noErr
        }
        if ok, let cfName = unmanagedName?.takeRetainedValue() {
            return cfName as String
        }
        return L("输出设备", "Output")
    }

    nonisolated private static func deviceSymbolOffMain(_ deviceID: AudioDeviceID, name: String) -> String {
        var transportType: UInt32 = 0
        var transportSize = UInt32(MemoryLayout<UInt32>.size)
        var transportAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &transportAddr, 0, nil, &transportSize, &transportType) == noErr {
            if transportType == kAudioDeviceTransportTypeBluetooth || transportType == kAudioDeviceTransportTypeBluetoothLE {
                let lower = name.lowercased()
                if lower.contains("airpods max") { return "airpodsmax" }
                if lower.contains("airpods pro") { return "airpodspro" }
                if lower.contains("airpods") { return "airpods.gen3" }
                if lower.contains("speaker") || lower.contains("homepod") { return "hifispeaker.fill" }
                return "headphones"
            }
            if transportType == kAudioDeviceTransportTypeDisplayPort || transportType == kAudioDeviceTransportTypeHDMI {
                return "display"
            }
            if transportType == kAudioDeviceTransportTypeAirPlay {
                return "airplayaudio"
            }
        }
        var dataSource: UInt32 = 0
        var dataSourceSize = UInt32(MemoryLayout<UInt32>.size)
        var dataSourceAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDataSource,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &dataSourceAddr, 0, nil, &dataSourceSize, &dataSource) == noErr,
           dataSource == 0x6864706E { // 'hdpn'
            return "headphones"
        }
        return "speaker.wave.2.fill"
    }

    nonisolated private static func hasOutputStreamsOffMain(_ deviceID: AudioDeviceID) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &addr, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size) else { return false }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, raw) == noErr else { return false }
        let listPtr = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return listPtr.contains { $0.mNumberChannels > 0 }
    }

    nonisolated private static func readCurrentOutputStateOffMain() -> AudioOutputState {
        let deviceID = defaultOutputDeviceIDOffMain()
        guard deviceID != kAudioObjectUnknown else {
            return AudioOutputState(
                deviceID: kAudioObjectUnknown,
                deviceName: L("无输出设备", "No Output"),
                symbol: "speaker.slash",
                volume: nil,
                isMuted: true,
                supportsVolumeControl: false
            )
        }
        let name = deviceNameOffMain(deviceID)
        let symbol = deviceSymbolOffMain(deviceID, name: name)
        let (vol, muted) = readVolumeAndMuteOffMain(deviceID: deviceID)
        let settable = supportsVolumeSetOffMain(deviceID: deviceID)
        return AudioOutputState(
            deviceID: deviceID,
            deviceName: name,
            symbol: symbol,
            volume: vol,
            isMuted: muted,
            supportsVolumeControl: settable && vol != nil
        )
    }

    nonisolated private static func enumerateOutputDevicesOffMain() -> [AudioOutputDevice] {
        let defaultID = defaultOutputDeviceIDOffMain()
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        let stride = MemoryLayout<AudioDeviceID>.stride
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              Int(size) >= stride, Int(size) % stride == 0 else { return [] }
        var ids = [AudioDeviceID](repeating: kAudioObjectUnknown, count: Int(size) / stride)
        let status = ids.withUnsafeMutableBytes { buf in
            AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, buf.baseAddress!)
        }
        guard status == noErr else { return [] }
        var result: [AudioOutputDevice] = []
        for id in ids where id != kAudioObjectUnknown && hasOutputStreamsOffMain(id) {
            let name = deviceNameOffMain(id)
            let symbol = deviceSymbolOffMain(id, name: name)
            result.append(AudioOutputDevice(id: id, name: name, symbol: symbol, isDefault: id == defaultID))
        }
        return result.sorted { lhs, rhs in
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    // MARK: - Media Now Playing (Apple Music / Spotify / QQ 音乐 / 通用系统媒体)

    private func installMediaListeners() {
        guard mediaSubscription == nil else { return }
        mediaSubscription = SpatialDockMediaService.shared.subscribeEvents { [weak self] track in
            self?.handleMediaTrack(track)
        }

    }

    private func removeMediaListeners() {
        if let mediaSubscription { SpatialDockMediaService.shared.unsubscribe(mediaSubscription); self.mediaSubscription = nil }
        lastMediaSignature = ""
    }

    private func handleMediaTrack(_ track: SpatialMediaTrack) {
        guard isStarted, !track.title.isEmpty else { return }
        let appName = track.source == .music ? "Music" : track.displaySourceName
        let state = track.playing ? "playing" : "paused"
        let signature = "\(track.resolvedBundleID ?? appName)|\(track.title)|\(track.artist)|\(state)"
        guard signature != lastMediaSignature else {
            DynamicIslandHUD.shared.refreshCurrentMediaTrack(track)
            return
        }
        lastMediaSignature = signature

        DynamicIslandHUD.shared.showMedia(track: track)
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
