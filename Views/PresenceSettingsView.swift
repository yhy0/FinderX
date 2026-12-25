import AppKit
import Foundation

/// FinderX Presence（设备临场感知 V1）面板，挂载于主界面「Finder X → 临场感知」标签页内。
@MainActor
final class PresenceSettingsView: NSView {
    private let scrollView = NSScrollView()
    private let documentView = FlippedDocumentView()
    private let stack = NSStackView()
    private let embedded: Bool

    // Master & Status
    private let enabledSwitch = NSSwitch()
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let permissionBtn = NSButton()
    private let testLockBtn = NSButton()

    // Trusted & Discovered Devices
    private let trustedStack = NSStackView()
    private let scanToggleBtn = NSButton()
    private let scanHintLabel = NSTextField(wrappingLabelWithString: "")
    private let discoveredStack = NSStackView()
    private let anonymousSummary = NSTextField(wrappingLabelWithString: "")
    private let systemNamesLabel = NSTextField(wrappingLabelWithString: "")
    private let systemNamesHeader = NSTextField(wrappingLabelWithString: "")
    private let systemBluetoothBtn = NSButton()
    private var isDiscoveryOpen = false
    private let discoveryOwner = UUID()
    private var presentationActive = false
    private var trustedRows: [String: DeviceRow] = [:]
    private var discoveredRows: [String: DeviceRow] = [:]
    private var trustedEmpty: NSTextField?
    private var discoveredEmpty: NSTextField?

    /// Controls carry the device identity captured at render time, never a sort index.
    private final class DeviceButton: NSButton { var deviceID = "" }
    @MainActor private final class DeviceRow {
        let icon = NSImageView()
        let name = NSTextField(labelWithString: "")
        let meta = NSTextField(labelWithString: "")
        let button = DeviceButton()
        let row: NSStackView
        init(id: String, trusted: Bool, target: AnyObject, action: Selector) {
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.widthAnchor.constraint(equalToConstant: 14).isActive = true
            icon.heightAnchor.constraint(equalToConstant: 14).isActive = true
            name.font = .systemFont(ofSize: 12, weight: trusted ? .medium : .regular)
            name.lineBreakMode = .byTruncatingTail
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            meta.font = .monospacedDigitSystemFont(ofSize: 11, weight: trusted ? .regular : .medium)
            button.deviceID = id
            button.target = target
            button.action = action
            button.bezelStyle = trusted ? .inline : .rounded
            button.controlSize = trusted ? .small : .mini
            row = NSStackView(views: trusted ? [icon, name, meta, NSView(), button] : [icon, name, NSView(), meta, button])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
        }
    }

    // Policies
    private let lockOnAwaySwitch = NSSwitch()
    private let manualLockGuardSwitch = NSSwitch()
    private let wakeOnApproachSwitch = NSSwitch()
    private let pauseMediaSwitch = NSSwitch()

    // Thresholds & Timings
    private let matchModePopup = NSPopUpButton()
    private let nearSlider = NSSlider(value: -62, minValue: -80, maxValue: -40, target: nil, action: nil)
    private let nearValueLabel = NSTextField(labelWithString: "-62 dBm")
    private let awaySlider = NSSlider(value: -78, minValue: -95, maxValue: -55, target: nil, action: nil)
    private let awayValueLabel = NSTextField(labelWithString: "-78 dBm")
    private let awayDelayPopup = NSPopUpButton()
    private let timeoutPopup = NSPopUpButton()

    private static let awayDelayOptions: [Int] = [3, 6, 10, 15]
    private static let timeoutOptions: [Int] = [10, 15, 30, 45]

    override var isHidden: Bool {
        didSet {
            if isHidden { stopOwnedDiscovery() }
            else if presentationActive { syncFromSettings() }
        }
    }

    init(embedded: Bool = false) {
        self.embedded = embedded
        super.init(frame: .zero)
        setupUI()
        syncFromSettings()
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshLiveState), name: BluetoothPresenceService.statusDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(relevantSettingsDidChange(_:)), name: .appSettingsDidChange, object: nil
        )
        NotificationCenter.default.addObserver(
            self, selector: #selector(refreshLiveState), name: NSApplication.didBecomeActiveNotification, object: nil
        )
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
        let owner = discoveryOwner
        Task { @MainActor in BluetoothPresenceService.shared.endDiscoverySession(owner: owner) }
    }

    func setPresentationActive(_ active: Bool) {
        guard presentationActive != active else { return }
        presentationActive = active
        if active { syncFromSettings() }
        else { stopOwnedDiscovery() }
    }

    private func stopOwnedDiscovery() {
        guard isDiscoveryOpen else { return }
        isDiscoveryOpen = false
        BluetoothPresenceService.shared.endDiscoverySession(owner: discoveryOwner)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stopOwnedDiscovery() }
        else if presentationActive { syncFromSettings() }
    }

    @objc private func relevantSettingsDidChange(_ note: Notification) {
        guard presentationActive, note.affectsSettingsDomain(.presence, .language) else { return }
        syncFromSettings()
    }

    private func setupUI() {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = embedded ? NSEdgeInsetsZero : NSEdgeInsets(top: 4, left: 0, bottom: 20, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        if embedded {
            addSubview(stack)
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: topAnchor),
                stack.bottomAnchor.constraint(equalTo: bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        } else {
            scrollView.hasVerticalScroller = true
            scrollView.hasHorizontalScroller = false
            scrollView.autohidesScrollers = true
            scrollView.drawsBackground = false
            scrollView.borderType = .noBorder
            scrollView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(scrollView)
            documentView.translatesAutoresizingMaskIntoConstraints = false
            scrollView.documentView = documentView
            documentView.addSubview(stack)
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
                scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                documentView.widthAnchor.constraint(equalTo: scrollView.contentView.widthAnchor),
                stack.topAnchor.constraint(equalTo: documentView.topAnchor),
                stack.bottomAnchor.constraint(equalTo: documentView.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: documentView.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: documentView.trailingAnchor)
            ])
        }

        // 1. Master switch + live status
        enabledSwitch.target = self
        enabledSwitch.action = #selector(enabledChanged)

        testLockBtn.title = L("测试锁屏", "Test Lock")
        testLockBtn.bezelStyle = .rounded
        testLockBtn.controlSize = .small
        testLockBtn.target = self
        testLockBtn.action = #selector(testLockClicked)

        let masterControls = NSStackView(views: [testLockBtn, enabledSwitch])
        masterControls.orientation = .horizontal
        masterControls.alignment = .centerY
        masterControls.spacing = 10

        statusLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        statusLabel.textColor = .secondaryLabelColor
        SettingsUI.configureWrappingLabel(statusLabel)

        permissionBtn.title = L("前往蓝牙设置…", "Open Bluetooth Settings…")
        permissionBtn.bezelStyle = .rounded
        permissionBtn.controlSize = .small
        permissionBtn.target = self
        permissionBtn.action = #selector(openBluetoothSettingsClicked)

        let masterRow = SettingsUI.makeRow(
            title: L("启用蓝牙设备临场感知", "Enable Bluetooth Presence Awareness"),
            subtitle: L("通过被动扫描可信设备（iPhone、Apple Watch 等）BLE 信号实现离开自动锁屏与临场联动；不保存系统密码，不依赖辅助功能。", "Passively tracks trusted BLE devices (iPhone, Apple Watch) for walk-away auto-lock and presence events. Never stores passwords or requires Accessibility."),
            control: masterControls, searchAliases: "Bluetooth BLE 蓝牙 iPhone Apple Watch 临场感知"
        )
        let masterGroup = NSStackView(views: [masterRow, statusLabel, permissionBtn])
        masterGroup.orientation = .vertical
        masterGroup.alignment = .leading
        masterGroup.spacing = 6
        masterGroup.detachesHiddenViews = true
        masterRow.widthAnchor.constraint(equalTo: masterGroup.widthAnchor).isActive = true
        statusLabel.widthAnchor.constraint(lessThanOrEqualTo: masterGroup.widthAnchor).isActive = true

        // 2. Trusted devices + nearby scanner
        scanToggleBtn.title = L("扫描附近设备", "Scan Nearby Devices")
        scanToggleBtn.bezelStyle = .rounded
        scanToggleBtn.controlSize = .small
        scanToggleBtn.target = self
        scanToggleBtn.action = #selector(toggleScanClicked)

        let devicesHeader = SettingsUI.makeRow(
            title: L("已绑定可信设备", "Trusted Devices"),
            subtitle: L("仅绑定能确认名称的 BLE 设备；名称不代表所有权。系统蓝牙标识变化后可能需要重新绑定。", "Bind only BLE devices whose names you recognize. Names do not prove ownership; rebinding may be needed after a system identifier changes."),
            control: scanToggleBtn
        )

        trustedStack.orientation = .vertical
        trustedStack.alignment = .leading
        trustedStack.spacing = 6

        scanHintLabel.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
        scanHintLabel.textColor = .secondaryLabelColor
        scanHintLabel.isHidden = true

        discoveredStack.orientation = .vertical
        discoveredStack.alignment = .leading
        discoveredStack.spacing = 6
        discoveredStack.isHidden = true

        for label in [anonymousSummary, systemNamesHeader, systemNamesLabel] {
            label.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
            label.textColor = .secondaryLabelColor
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.isHidden = true
        }
        systemNamesHeader.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary, weight: .semibold)
        systemNamesHeader.stringValue = L("系统已配对设备（仅供名称核对，不代表正在附近）", "System-paired devices (name reference only, not necessarily nearby)")
        systemBluetoothBtn.title = L("打开系统蓝牙设置核对设备…", "Check Devices in Bluetooth Settings…")
        systemBluetoothBtn.bezelStyle = .rounded
        systemBluetoothBtn.controlSize = .small
        systemBluetoothBtn.target = self
        systemBluetoothBtn.action = #selector(openBluetoothSettingsClicked)
        systemBluetoothBtn.isHidden = true

        let devicesGroup = NSStackView(views: [devicesHeader, trustedStack, scanHintLabel, discoveredStack,
                                             anonymousSummary, systemNamesHeader, systemNamesLabel, systemBluetoothBtn])
        devicesGroup.orientation = .vertical
        devicesGroup.alignment = .leading
        devicesGroup.spacing = 8
        devicesGroup.detachesHiddenViews = true
        devicesHeader.widthAnchor.constraint(equalTo: devicesGroup.widthAnchor).isActive = true
        trustedStack.widthAnchor.constraint(equalTo: devicesGroup.widthAnchor).isActive = true
        discoveredStack.widthAnchor.constraint(equalTo: devicesGroup.widthAnchor).isActive = true
        for label in [scanHintLabel, anonymousSummary, systemNamesHeader, systemNamesLabel] {
            label.widthAnchor.constraint(lessThanOrEqualTo: devicesGroup.widthAnchor).isActive = true
        }

        // 3. Behavior policies
        lockOnAwaySwitch.target = self
        lockOnAwaySwitch.action = #selector(lockOnAwayChanged)

        manualLockGuardSwitch.target = self
        manualLockGuardSwitch.action = #selector(manualLockGuardChanged)

        wakeOnApproachSwitch.target = self
        wakeOnApproachSwitch.action = #selector(wakeOnApproachChanged)

        pauseMediaSwitch.target = self
        pauseMediaSwitch.action = #selector(pauseMediaChanged)

        // 4. Thresholds & timing
        for mode in PresenceDeviceMatchMode.allCases {
            matchModePopup.addItem(withTitle: mode.title)
        }
        matchModePopup.target = self
        matchModePopup.action = #selector(matchModeChanged)

        nearSlider.isContinuous = true
        nearSlider.target = self
        nearSlider.action = #selector(nearSliderChanged)
        nearSlider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        nearValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        nearValueLabel.textColor = .secondaryLabelColor
        nearValueLabel.alignment = .right
        nearValueLabel.widthAnchor.constraint(equalToConstant: 58).isActive = true
        let nearControl = NSStackView(views: [nearSlider, nearValueLabel])
        nearControl.orientation = .horizontal
        nearControl.alignment = .centerY
        nearControl.spacing = 8

        awaySlider.isContinuous = true
        awaySlider.target = self
        awaySlider.action = #selector(awaySliderChanged)
        awaySlider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        awayValueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        awayValueLabel.textColor = .secondaryLabelColor
        awayValueLabel.alignment = .right
        awayValueLabel.widthAnchor.constraint(equalToConstant: 58).isActive = true
        let awayControl = NSStackView(views: [awaySlider, awayValueLabel])
        awayControl.orientation = .horizontal
        awayControl.alignment = .centerY
        awayControl.spacing = 8

        for sec in Self.awayDelayOptions {
            awayDelayPopup.addItem(withTitle: L("\(sec) 秒", "\(sec)s"))
            awayDelayPopup.lastItem?.tag = sec
        }
        awayDelayPopup.target = self
        awayDelayPopup.action = #selector(awayDelayChanged)

        for sec in Self.timeoutOptions {
            timeoutPopup.addItem(withTitle: L("\(sec) 秒", "\(sec)s"))
            timeoutPopup.lastItem?.tag = sec
        }
        timeoutPopup.target = self
        timeoutPopup.action = #selector(timeoutChanged)

        let card = SettingsUI.makeCard(rows: [
            masterGroup,
            devicesGroup,
            SettingsUI.makeRow(
                title: L("离开自动锁屏", "Auto-Lock on Walk-Away"),
                subtitle: L("可信设备持续超出离开阈值或信号丢失后立即锁屏（无需辅助功能权限）", "Immediately locks macOS after trusted devices stay beyond the away threshold or lose signal (no Accessibility needed)"),
                control: lockOnAwaySwitch
            ),
            SettingsUI.makeRow(
                title: L("手动锁屏保护", "Manual Lock Guard"),
                subtitle: L("手动锁屏后，须经历一次“离开 → 返回”周期才响应自动唤醒，避免刚锁屏就误亮屏", "After a manual lock, suppresses auto-wake until you walk away and return"),
                control: manualLockGuardSwitch
            ),
            SettingsUI.makeRow(
                title: L("靠近唤醒屏幕（实验性）", "Wake Display on Approach (Experimental)"),
                subtitle: L("仅在息屏且系统未进入深度休眠时生效；保留 Apple Watch / Touch ID 原生认证，不自动输入密码", "Works only from display sleep while the Mac is awake; keeps native Apple Watch / Touch ID authentication"),
                control: wakeOnApproachSwitch
            ),
            SettingsUI.makeRow(
                title: L("离开自动锁屏时暂停音乐", "Pause Music on Auto-Lock"),
                subtitle: L("仅在 Apple Music 或 Spotify 正在运行时暂停播放", "Pauses playback only when Apple Music or Spotify is already running"),
                control: pauseMediaSwitch
            )
        ])
        let advancedCard = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: L("多设备判定策略", "Multi-Device Rule"),
                subtitle: L("绑定多台可信设备时的在场判定条件", "Determines presence when multiple trusted devices are bound"),
                control: matchModePopup
            ),
            SettingsUI.makeRow(
                title: L("靠近阈值（施密特上限）", "Near Threshold (Upper Hysteresis)"),
                subtitle: L("滤波后 RSSI 高于此值并稳定约 1.2 秒判定为在场（数值越大表示需靠得越近）", "Filtered RSSI above this level for ~1.2s marks you as Present (higher = closer)"),
                control: nearControl, searchAliases: "RSSI near threshold 靠近阈值"
            ),
            SettingsUI.makeRow(
                title: L("离开阈值（施密特下限）", "Away Threshold (Lower Hysteresis)"),
                subtitle: L("自动保持与靠近阈值至少 6 dB 回差，避免临界位置反复抖动", "Automatically maintains at least a 6 dB deadband below Near to prevent oscillation"),
                control: awayControl, searchAliases: "RSSI away threshold 离开阈值"
            ),
            SettingsUI.makeRow(
                title: L("离开确认延迟", "Away Confirmation Delay"),
                subtitle: L("信号持续低于离开阈值多久后触发离开事件", "How long signal must remain below Away threshold before locking"),
                control: awayDelayPopup
            ),
            SettingsUI.makeRow(
                title: L("无信号超时", "Signal Loss Timeout"),
                subtitle: L("完全收不到蓝牙广播多久后判定为已离开", "Marks device Away if no BLE advertisements arrive within this window"),
                control: timeoutPopup
            )
        ])
        stack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        let advanced = SettingsDisclosureView(
            title: L("高级感知参数", "Advanced Presence Tuning"),
            content: advancedCard, expanded: !embedded
        )
        stack.addArrangedSubview(advanced)
        advanced.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Sync

    @objc func syncFromSettings() {
        let s = AppSettings.shared
        enabledSwitch.state = s.presenceEnabled ? .on : .off
        lockOnAwaySwitch.state = s.presenceLockOnAwayEnabled ? .on : .off
        manualLockGuardSwitch.state = s.presenceManualLockGuardEnabled ? .on : .off
        wakeOnApproachSwitch.state = s.presenceWakeOnApproachEnabled ? .on : .off
        pauseMediaSwitch.state = s.presencePauseMediaOnAway ? .on : .off

        if let idx = PresenceDeviceMatchMode.allCases.firstIndex(of: s.presenceMatchMode) {
            matchModePopup.selectItem(at: idx)
        }

        nearSlider.integerValue = s.presenceNearThresholdDBm
        nearValueLabel.stringValue = "\(s.presenceNearThresholdDBm) dBm"

        let effectiveAway = min(s.presenceAwayThresholdDBm, s.presenceNearThresholdDBm - 6)
        awaySlider.integerValue = effectiveAway
        awayValueLabel.stringValue = "\(effectiveAway) dBm"

        if let delayIdx = Self.awayDelayOptions.firstIndex(of: Int(round(s.presenceAwayConfirmSeconds))) {
            awayDelayPopup.selectItem(at: delayIdx)
        } else {
            awayDelayPopup.selectItem(at: 1)
        }

        if let timeoutIdx = Self.timeoutOptions.firstIndex(of: Int(round(s.presenceSignalLossTimeoutSeconds))) {
            timeoutPopup.selectItem(at: timeoutIdx)
        } else {
            timeoutPopup.selectItem(at: 1)
        }

        refreshLiveState()
    }

    @objc private func refreshLiveState() {
        guard presentationActive, !isHiddenOrHasHiddenAncestor else { return }
        let snap = BluetoothPresenceService.shared.liveSnapshot
        enabledSwitch.state = snap.isEnabled ? .on : .off

        permissionBtn.isHidden = true
        if !snap.isEnabled && !isDiscoveryOpen {
            statusLabel.stringValue = L("当前已关闭（零蓝牙扫描与后台耗电）", "Off (zero BLE scanning and zero background overhead)")
            statusLabel.textColor = .secondaryLabelColor
        } else if !snap.isBluetoothAuthorized && snap.bluetoothStateDescription.contains("权限") || (!snap.isBluetoothAuthorized && PermissionManager.isGranted(.bluetooth) == false && snap.isScanning == false && snap.bluetoothStateDescription.lowercased().contains("permission")) {
            statusLabel.stringValue = L("需要蓝牙权限才能扫描附近设备。", "Bluetooth permission is required to scan nearby devices.")
            statusLabel.textColor = .systemOrange
            permissionBtn.isHidden = false
        } else if !snap.isBluetoothPoweredOn {
            statusLabel.stringValue = snap.bluetoothStateDescription
            statusLabel.textColor = .systemOrange
        } else if AppSettings.shared.presenceTrustedDevices.isEmpty {
            statusLabel.stringValue = L("蓝牙已就绪 · 请点击「扫描附近设备」绑定至少一台可信设备", "Bluetooth ready · Click “Scan Nearby Devices” to bind a trusted device")
            statusLabel.textColor = .secondaryLabelColor
        } else {
            let guardTag = snap.isManualLockGuarded ? L(" · 手动锁屏保护中", " · Manual Lock Guard") : ""
            let eventTag = snap.lastEventSummary.map { " · \($0)" } ?? ""
            statusLabel.stringValue = "\(snap.overallState.title)\(guardTag)\(eventTag)"
            switch snap.overallState {
            case .near: statusLabel.textColor = .systemGreen
            case .away: statusLabel.textColor = .systemOrange
            case .unknown: statusLabel.textColor = .secondaryLabelColor
            }
        }

        scanToggleBtn.title = isDiscoveryOpen ? L("停止扫描", "Stop Scanning") : L("扫描附近设备", "Scan Nearby Devices")
        scanHintLabel.isHidden = !isDiscoveryOpen
        discoveredStack.isHidden = !isDiscoveryOpen
        anonymousSummary.isHidden = !isDiscoveryOpen || !snap.isBluetoothPoweredOn
        systemNamesHeader.isHidden = !isDiscoveryOpen || !snap.isBluetoothPoweredOn
        systemNamesLabel.isHidden = systemNamesHeader.isHidden
        systemBluetoothBtn.isHidden = !isDiscoveryOpen
        if isDiscoveryOpen {
            scanHintLabel.stringValue = snap.isBluetoothPoweredOn
                ? L("正在扫描可识别名称的 BLE 设备。优先使用系统返回的 BLE 名称，其次使用广播名称；请核对名称后绑定。", "Scanning BLE devices with recognizable names. System-provided BLE names take precedence over advertised names; confirm yours before binding.")
                : snap.bluetoothStateDescription
            anonymousSummary.stringValue = L(
                "未公开名称的广播：\(snap.anonymousObservationCount) 条标识（不等于实际设备数）。无法判断属于谁，不允许绑定。Apple 设备可能出于隐私原因隐藏名称；若设备没有出现，请尝试让它进入可发现状态并重新扫描。",
                "Unnamed broadcasts: \(snap.anonymousObservationCount) identifiers (not a physical device count). Ownership cannot be determined; binding is unavailable. Apple devices may hide their names for privacy. Try making your device discoverable and rescan."
            )
            let systemEntries = snap.systemPairedDevices
            let names = systemEntries.prefix(16).map {
                "• \($0.name) · " + ($0.isConnected ? L("已连接", "Connected") : L("未连接", "Not connected"))
            }.joined(separator: "\n")
            let truncation = systemEntries.count > 16
                ? L("\n另有 \(systemEntries.count - 16) 台，请在系统蓝牙设置查看。", "\n\(systemEntries.count - 16) more; see Bluetooth Settings.")
                : ""
            let referenceHint = L("系统名称只供核对，不能凭同名或信号强弱自动关联到 BLE 标识。", "System names are a reference only. A matching name or signal strength cannot identify a BLE peer.")
            systemNamesLabel.stringValue = (names.isEmpty ? L("系统暂无可读取的配对设备名称。", "No paired-device names available from the system.") : names + truncation) + "\n" + referenceHint
        }

        rebuildTrustedDevices(snap: snap)
        if isDiscoveryOpen {
            rebuildDiscoveredDevices(snap: snap)
        }
    }

    private func rebuildTrustedDevices(snap: PresenceRuntimeSnapshot) {
        let trusted = AppSettings.shared.presenceTrustedDevices
        let ids = trusted.map { $0.id.uuidString }
        let desired = Set(ids)
        for key in Array(trustedRows.keys) where !desired.contains(key) {
            if let row = trustedRows.removeValue(forKey: key)?.row { trustedStack.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        if trusted.isEmpty {
            if trustedEmpty == nil {
                let empty = NSTextField(labelWithString: "")
                empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                empty.textColor = .tertiaryLabelColor
                trustedStack.addArrangedSubview(empty)
                trustedEmpty = empty
            }
            trustedEmpty?.stringValue = L("尚未绑定可信设备", "No trusted devices bound yet")
            return
        }
        if let empty = trustedEmpty { trustedStack.removeArrangedSubview(empty); empty.removeFromSuperview(); trustedEmpty = nil }
        let telemetryByID = Dictionary(uniqueKeysWithValues: snap.trustedTelemetry.map { ($0.device.id, $0) })
        for (idx, device) in trusted.enumerated() {
            let key = ids[idx]
            let item: DeviceRow
            if let existing = trustedRows[key] { item = existing }
            else {
                item = DeviceRow(id: key, trusted: true, target: self, action: #selector(removeTrustedClicked(_:)))
                trustedRows[key] = item
                trustedStack.addArrangedSubview(item.row)
                item.row.widthAnchor.constraint(equalTo: trustedStack.widthAnchor).isActive = true
            }
            let t = telemetryByID[device.id]
            let symbol = device.isAppleDevice ? "iphone.radiowaves.left.and.right" : "dot.radiowaves.left.and.right"
            item.icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            switch t?.state ?? .unknown {
            case .near: item.icon.contentTintColor = .systemGreen
            case .away: item.icon.contentTintColor = .systemOrange
            case .unknown: item.icon.contentTintColor = .secondaryLabelColor
            }
            let rssiText: String
            if let smoothed = t?.smoothedRSSI {
                rssiText = "\(Int(round(smoothed))) dBm · \((t?.state ?? .unknown).title)"
            } else if t?.isTimedOut == true { rssiText = L("无信号 · 已离开", "No Signal · Away") }
            else { rssiText = snap.isEnabled ? L("等待信号…", "Waiting…") : L("已暂停", "Paused") }
            let trustedName = PresenceDiscoveryIdentity.readableName(device.name) ?? L("原绑定 · 名称未核实", "Existing binding · name unverified")
            if item.name.stringValue != trustedName { item.name.stringValue = trustedName }
            item.name.toolTip = trustedName
            if item.meta.stringValue != rssiText { item.meta.stringValue = rssiText }
            item.meta.textColor = .secondaryLabelColor
            item.button.title = L("移除", "Remove")
            moveRow(item.row, to: idx, in: trustedStack)
        }
    }

    private func rebuildDiscoveredDevices(snap: PresenceRuntimeSnapshot) {
        let items = snap.discoveredDevices
        let desired = Set(items.map(\.peripheralUUID))
        for key in Array(discoveredRows.keys) where !desired.contains(key) {
            if let row = discoveredRows.removeValue(forKey: key)?.row { discoveredStack.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        if items.isEmpty {
            if discoveredEmpty == nil {
                let empty = NSTextField(labelWithString: "")
                empty.font = .systemFont(ofSize: LiquidGlassTokens.FontSize.secondary)
                empty.textColor = .tertiaryLabelColor
                discoveredStack.addArrangedSubview(empty)
                discoveredEmpty = empty
            }
            discoveredEmpty?.stringValue = L("暂未发现可识别名称的 BLE 设备…", "No nearby BLE devices with recognizable names yet…")
            return
        }
        if let empty = discoveredEmpty { discoveredStack.removeArrangedSubview(empty); empty.removeFromSuperview(); discoveredEmpty = nil }
        for (idx, device) in items.enumerated() {
            let key = device.peripheralUUID
            let item: DeviceRow
            if let existing = discoveredRows[key] { item = existing }
            else {
                item = DeviceRow(id: key, trusted: false, target: self, action: #selector(addDiscoveredClicked(_:)))
                discoveredRows[key] = item
                discoveredStack.addArrangedSubview(item.row)
                item.row.widthAnchor.constraint(equalTo: discoveredStack.widthAnchor).isActive = true
            }
            item.icon.image = NSImage(systemSymbolName: "antenna.radiowaves.left.and.right", accessibilityDescription: nil)
            item.icon.contentTintColor = .secondaryLabelColor
            if item.name.stringValue != device.name { item.name.stringValue = device.name }
            item.name.toolTip = device.name
            let text = "\(device.nameSource.title) · \(device.rssi) dBm"
            if item.meta.stringValue != text { item.meta.stringValue = text }
            item.meta.textColor = .secondaryLabelColor
            item.button.title = device.isTrusted ? L("已绑定", "Trusted") :
                device.isNameAmbiguous ? L("重名", "Duplicate") : L("添加", "Trust")
            item.button.isEnabled = device.canBind
            item.button.toolTip = device.isNameAmbiguous
                ? L("发现同名设备，无法可靠区分。请先修改设备名称后重新扫描。", "Multiple peers have the same name. Rename your device and rescan.")
                : L("仅绑定已经核实属于您的设备。", "Only bind a device you have identified as your own.")
            moveRow(item.row, to: idx, in: discoveredStack)
        }
    }

    private func moveRow(_ row: NSView, to index: Int, in stack: NSStackView) {
        guard let old = stack.arrangedSubviews.firstIndex(where: { $0 === row }), old != index else { return }
        stack.removeArrangedSubview(row)
        stack.insertArrangedSubview(row, at: index)
    }

    // MARK: - Actions

    @objc private func enabledChanged() {
        let on = (enabledSwitch.state == .on)
        AppSettings.shared.presenceEnabled = on
        BluetoothPresenceService.shared.syncRunningState()
        refreshLiveState()
    }

    @objc private func openBluetoothSettingsClicked() {
        PermissionManager.openSettings(for: .bluetooth)
    }

    @objc private func testLockClicked() {
        BluetoothPresenceService.shared.testLockScreenNow()
    }

    @objc private func toggleScanClicked() {
        isDiscoveryOpen.toggle()
        if isDiscoveryOpen {
            BluetoothPresenceService.shared.beginDiscoverySession(owner: discoveryOwner)
        } else {
            BluetoothPresenceService.shared.endDiscoverySession(owner: discoveryOwner)
        }
        refreshLiveState()
    }

    @objc private func addDiscoveredClicked(_ sender: NSButton) {
        guard let button = sender as? DeviceButton, let window,
              isDiscoveryOpen, presentationActive,
              let device = presenceDiscoveredDevice(withID: button.deviceID, in: BluetoothPresenceService.shared.liveSnapshot.discoveredDevices),
              device.canBind else { return }

        let alert = NSAlert()
        alert.messageText = L("确认绑定「\(device.name)」？", "Trust “\(device.name)”?")
        alert.informativeText = L(
            "名称来自\(device.nameSource.title)，不证明设备属于您。请核对实际设备；绑定后它将参与离开自动锁屏等临场策略。系统标识变化后可能需要重新绑定。",
            "This name comes from the \(device.nameSource.title.lowercased()) and does not prove ownership. Confirm your actual device; it will contribute to presence policies such as auto-lock. Rebinding may be needed if its system identifier changes."
        )
        alert.addButton(withTitle: L("确认绑定", "Confirm Binding"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn, self.isDiscoveryOpen, self.presentationActive else { return }
            let bound = BluetoothPresenceService.shared.addTrustedDevice(from: device)
            self.refreshLiveState()
            if bound == nil, let window = self.window {
                let warning = NSAlert()
                warning.messageText = L("设备已变化", "Device Changed")
                warning.informativeText = L("设备已消失、名称变化或出现重名，请重新扫描确认后再绑定。", "The peer disappeared, its name changed, or a duplicate appeared. Rescan before binding.")
                warning.addButton(withTitle: L("确定", "OK"))
                warning.beginSheetModal(for: window, completionHandler: nil)
            }
        }
    }

    @objc private func removeTrustedClicked(_ sender: NSButton) {
        guard let button = sender as? DeviceButton, let id = UUID(uuidString: button.deviceID),
              AppSettings.shared.presenceTrustedDevices.contains(where: { $0.id == id }) else { return }
        BluetoothPresenceService.shared.removeTrustedDevice(id: id)
        refreshLiveState()
    }

    @objc private func lockOnAwayChanged() {
        AppSettings.shared.presenceLockOnAwayEnabled = (lockOnAwaySwitch.state == .on)
    }

    @objc private func manualLockGuardChanged() {
        AppSettings.shared.presenceManualLockGuardEnabled = (manualLockGuardSwitch.state == .on)
    }

    @objc private func wakeOnApproachChanged() {
        AppSettings.shared.presenceWakeOnApproachEnabled = (wakeOnApproachSwitch.state == .on)
    }

    @objc private func pauseMediaChanged() {
        AppSettings.shared.presencePauseMediaOnAway = (pauseMediaSwitch.state == .on)
    }

    @objc private func matchModeChanged() {
        let idx = matchModePopup.indexOfSelectedItem
        guard PresenceDeviceMatchMode.allCases.indices.contains(idx) else { return }
        AppSettings.shared.presenceMatchMode = PresenceDeviceMatchMode.allCases[idx]
    }

    @objc private func nearSliderChanged() {
        let val = nearSlider.integerValue
        nearValueLabel.stringValue = "\(val) dBm"
        let clampedAway = min(AppSettings.shared.presenceAwayThresholdDBm, val - 6)
        awaySlider.integerValue = clampedAway
        awayValueLabel.stringValue = "\(clampedAway) dBm"
        AppSettings.shared.setPresenceThresholds(near: val, away: clampedAway)
    }

    @objc private func awaySliderChanged() {
        let maxAllowed = AppSettings.shared.presenceNearThresholdDBm - 6
        let val = min(awaySlider.integerValue, maxAllowed)
        awaySlider.integerValue = val
        awayValueLabel.stringValue = "\(val) dBm"
        AppSettings.shared.setPresenceThresholds(near: AppSettings.shared.presenceNearThresholdDBm, away: val)
    }

    @objc private func awayDelayChanged() {
        let idx = awayDelayPopup.indexOfSelectedItem
        guard Self.awayDelayOptions.indices.contains(idx) else { return }
        AppSettings.shared.presenceAwayConfirmSeconds = TimeInterval(Self.awayDelayOptions[idx])
    }

    @objc private func timeoutChanged() {
        let idx = timeoutPopup.indexOfSelectedItem
        guard Self.timeoutOptions.indices.contains(idx) else { return }
        AppSettings.shared.presenceSignalLossTimeoutSeconds = TimeInterval(Self.timeoutOptions[idx])
    }
}
