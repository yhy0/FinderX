import Foundation

/// 极简单设备 BLE 信号滤波器：
/// - 独立 1 秒时间桶，保留最近 8 秒内至多 8 个独立桶并取中位数，防突发重复广播污染；
/// - 宽施密特回差（默认 Near -65 dBm / Away -78 dBm，13 dB 保护带）；
/// - 取消 8 秒 weakFreshness 强制降级，弱信号确认离开后若静默则平稳保持 away 直至超时转为 lossConfirmed，根除震荡风暴；
/// - 自适应失联超时 `clamp(3 * p90, 30s, 60s)`。
final class DeviceSignalFilter {
    private struct Bucket {
        let index: Int64
        var time: TimeInterval
        var value: Double
    }

    private struct DeviceTrack {
        var buckets: [Bucket] = []
        var intervals: [TimeInterval] = []
        var raw: Int?
        var median: Double?
        var lastSampleTime: TimeInterval?
        var state: PresenceState = .unknown
        var lastNearConfirmedAt: TimeInterval?
        var nearSince: TimeInterval?
        var nearBuckets = 0
        var awaySince: TimeInterval?
        var awayBuckets = 0

        mutating func clearNearCandidate() { nearSince = nil; nearBuckets = 0 }
        mutating func clearAwayCandidate() { awaySince = nil; awayBuckets = 0 }
    }

    private static let bucketSeconds: TimeInterval = 1.0
    private static let windowSeconds: TimeInterval = 8.0
    private static let maxBuckets = 8
    private static let maxIntervals = 16

    private var tracks: [UUID: DeviceTrack] = [:]

    func reset() { tracks.removeAll() }

    func pruneTracks(keeping validIDs: Set<UUID>) {
        tracks = tracks.filter { validIDs.contains($0.key) }
    }

    static func isValidRSSI(_ rssi: Int) -> Bool {
        rssi >= -110 && rssi <= -1
    }

    func lastNearConfirmedTimestamps() -> [UUID: TimeInterval] {
        var result: [UUID: TimeInterval] = [:]
        for (id, track) in tracks {
            if let ts = track.lastNearConfirmedAt {
                result[id] = ts
            }
        }
        return result
    }

    private func percentile90(_ values: [TimeInterval]) -> TimeInterval? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let idx = min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * 0.9)) - 1))
        return sorted[idx]
    }

    private func lossTimeout(for track: DeviceTrack, config: PresenceConfig) -> TimeInterval {
        let p90 = percentile90(track.intervals) ?? 0
        let adaptive = 3.0 * p90
        return min(config.maxLossTimeoutSeconds, max(config.minLossTimeoutSeconds, adaptive))
    }

    /// 摄入单条有效 BLE 广播样本（时间戳须为单调 `systemUptime`）。
    func ingest(deviceID: UUID, rawRSSI: Int, timestamp: TimeInterval, config: PresenceConfig) {
        guard Self.isValidRSSI(rawRSSI), timestamp.isFinite else { return }
        var track = tracks[deviceID] ?? DeviceTrack()
        if let last = track.lastSampleTime, timestamp < last { return }

        let oldTimeout = lossTimeout(for: track, config: config)
        if let last = track.lastSampleTime {
            let gap = timestamp - last
            if gap >= oldTimeout {
                // 超过失联窗口后归来：丢弃陈旧样本，等待新样本重新建立结论
                track.buckets.removeAll()
                track.median = nil
                track.state = .unknown
                track.clearNearCandidate()
                track.clearAwayCandidate()
            }
            if gap >= Self.bucketSeconds, gap <= 120.0 {
                track.intervals.append(gap)
                if track.intervals.count > Self.maxIntervals {
                    track.intervals.removeFirst()
                }
            }
        }

        let near = Double(config.nearThresholdDBm)
        let away = Double(config.effectiveAwayThresholdDBm)
        let raw = Double(rawRSSI)

        track.lastSampleTime = timestamp
        track.raw = rawRSSI

        // 任何高于离开阈值的强/中信号立即否决弱信号离开，防止设备回桌后滞留 away
        if raw > away {
            track.clearAwayCandidate()
            if track.state == .away {
                track.state = .unknown
            }
        }
        if raw < near {
            track.clearNearCandidate()
        }

        // 独立 1 秒时间桶：同一秒内重复广播覆盖同桶，不虚增独立观测次数
        let bucketIdx = Int64(floor(timestamp / Self.bucketSeconds))
        let isNewBucket: Bool
        if let lastBucket = track.buckets.last, lastBucket.index == bucketIdx {
            track.buckets[track.buckets.count - 1].time = timestamp
            track.buckets[track.buckets.count - 1].value = raw
            isNewBucket = false
        } else {
            track.buckets.append(Bucket(index: bucketIdx, time: timestamp, value: raw))
            isNewBucket = true
        }
        track.buckets.removeAll { timestamp - $0.time > Self.windowSeconds }
        if track.buckets.count > Self.maxBuckets {
            track.buckets.removeFirst(track.buckets.count - Self.maxBuckets)
        }

        let sortedValues = track.buckets.map(\.value).sorted()
        let median = sortedValues.count.isMultiple(of: 2)
            ? (sortedValues[sortedValues.count / 2 - 1] + sortedValues[sortedValues.count / 2]) / 2.0
            : sortedValues[sortedValues.count / 2]
        track.median = median

        // 靠近确认：连续独立强包启动计时，最终晋升必须同时满足当前包与 8s 窗口中位数均 >= near
        if raw >= near {
            if track.state == .near {
                if median >= near {
                    track.lastNearConfirmedAt = timestamp
                }
            } else if isNewBucket || track.nearSince == nil {
                if track.nearSince == nil {
                    track.nearSince = timestamp
                    track.nearBuckets = 1
                } else if isNewBucket {
                    track.nearBuckets += 1
                }
                if median >= near,
                   (config.nearConfirmSeconds <= 0 ||
                    (track.nearBuckets >= 2 && (timestamp - (track.nearSince ?? timestamp)) >= config.nearConfirmSeconds)) {
                    track.state = .near
                    track.lastNearConfirmedAt = timestamp
                    track.clearNearCandidate()
                    track.clearAwayCandidate()
                }
            }
        }

        // 弱信号离开确认：连续独立弱包启动计时，任何 > away 的包已在上文立即清零；
        // 最终确认离开必须同时满足当前包与 8s 窗口中位数均 <= away、至少 3 个独立秒桶且跨度 >= awayConfirmSeconds。
        if raw <= away {
            if isNewBucket || track.awaySince == nil {
                if track.awaySince == nil {
                    track.awaySince = timestamp
                    track.awayBuckets = 1
                } else if isNewBucket {
                    track.awayBuckets += 1
                }
                if median <= away,
                   (config.awayConfirmSeconds <= 0 ||
                    (track.awayBuckets >= 3 && (timestamp - (track.awaySince ?? timestamp)) >= config.awayConfirmSeconds)) {
                    track.state = .away
                    track.clearNearCandidate()
                }
            }
        }

        tracks[deviceID] = track
    }

    /// 按当前单调时间评估所有已绑定设备的信号状态与整体聚合结果。
    func evaluate(
        trustedDevices: [PresenceTrustedDevice],
        now: TimeInterval,
        config: PresenceConfig
    ) -> (overall: PresenceState, telemetry: [PresenceTrustedDeviceTelemetry]) {
        pruneTracks(keeping: Set(trustedDevices.map(\.id)))
        var results: [PresenceTrustedDeviceTelemetry] = []
        results.reserveCapacity(trustedDevices.count)

        for device in trustedDevices {
            let track = tracks[device.id] ?? DeviceTrack()
            let timeout = lossTimeout(for: track, config: config)
            let age = track.lastSampleTime.map { max(0, now - $0) }
            let timedOut = age.map { $0 >= timeout } ?? false

            let state: PresenceState
            let evidence: PresenceSignalEvidence
            if timedOut {
                state = .away
                evidence = .lossConfirmed
            } else if track.lastSampleTime == nil {
                state = .unknown
                evidence = .waiting
            } else if track.state == .away {
                // 关键防震荡规则：已确认弱信号离开后，在失联超时前持续保持 weakConfirmed，不再跌回 unknown
                state = .away
                evidence = .weakConfirmed
            } else if track.state == .near {
                state = .near
                evidence = .near
            } else {
                state = .unknown
                evidence = .deadband
            }

            let lastSeen = age.map { Date().addingTimeInterval(-$0) }
            results.append(PresenceTrustedDeviceTelemetry(
                device: device,
                rawRSSI: track.raw,
                smoothedRSSI: track.median,
                state: state,
                lastSeen: lastSeen,
                isTimedOut: timedOut,
                evidence: evidence,
                ageSeconds: age,
                lossTimeoutSeconds: timeout
            ))
        }

        return (Self.aggregate(results, mode: config.matchMode), results)
    }

    static func aggregate(_ devices: [PresenceTrustedDeviceTelemetry], mode: PresenceDeviceMatchMode) -> PresenceState {
        guard !devices.isEmpty else { return .unknown }
        switch mode {
        case .anyTrustedNear:
            if devices.contains(where: { $0.state == .near }) { return .near }
            return devices.allSatisfy { $0.state == .away } ? .away : .unknown
        case .allTrustedNear:
            if devices.allSatisfy({ $0.state == .near }) { return .near }
            return devices.contains(where: { $0.state == .away }) ? .away : .unknown
        }
    }

    /// 严格按精确 CoreBluetooth UUID 或独立验证过的蓝牙 MAC 匹配可信设备，绝不按名称猜测。
    static func matchTrustedDevice(
        peripheralUUID: String,
        bluetoothAddress: String?,
        in trustedDevices: [PresenceTrustedDevice]
    ) -> Int? {
        if let exactIdx = trustedDevices.firstIndex(where: {
            $0.peripheralUUID.caseInsensitiveCompare(peripheralUUID) == .orderedSame
        }) {
            return exactIdx
        }
        if let normalized = PresenceTrustedDevice.normalizedAddress(bluetoothAddress),
           let macIdx = trustedDevices.firstIndex(where: { $0.bluetoothAddress == normalized }) {
            return macIdx
        }
        return nil
    }
}

// MARK: - 单一 5 状态单调时钟有限状态机

/// 自动落锁核心有限状态（5 个顶层状态，唯一真相源）。
enum AwayLockState: Equatable {
    enum InactiveReason: String, Equatable {
        case disabled
        case bluetoothUnavailable
        case systemAsleep
        case screenLocked
    }

    case inactive(InactiveReason)
    case disarmed(
        since: TimeInterval,
        suspiciousQuickUnlock: Bool,
        priorArmedIDs: Set<UUID>,
        relockAttempted: Bool,
        cancelledByActivity: Bool
    )
    case armedPresent(armedDeviceIDs: Set<UUID>, since: TimeInterval)
    case confirmingDeparture(armedDeviceIDs: Set<UUID>, startedAt: TimeInterval, byLossOnly: Bool)
    case lockPending(requestedAt: TimeInterval, armedDeviceIDs: Set<UUID>, relockAttempted: Bool)
}

/// 状态机每次评估的不可变输入快照。
struct AwayLockTickInput: Equatable {
    let now: TimeInterval
    let enabled: Bool
    let systemAsleep: Bool
    let displayAsleep: Bool
    let osScreenLocked: Bool
    let scanHealthy: Bool
    /// 物理 HID 闲置秒数（`.hidSystemState`），无法获取时为 nil。
    let physicalHIDIdle: TimeInterval?
    let config: PresenceConfig
    let telemetry: [PresenceTrustedDeviceTelemetry]
    let lastNearConfirmedAt: [UUID: TimeInterval]
}

/// 状态机输出的纯副作用指令，由协调器统一执行。
enum AwayLockEffect: Equatable {
    case lockScreen(pauseMedia: Bool, isSafetyRelock: Bool)
    case wakeDisplay
    case logSuspiciousQuickUnlock(elapsedSinceLock: TimeInterval, physicalIdle: TimeInterval?)
    case logLockRequestTimedOut
}

/// 单次评估结果：包含用户可读状态、会话进度与待执行副作用。
struct AwayLockTickOutput: Equatable {
    let state: AwayLockState
    let lockStatus: PresenceLockStatus
    let session: PresenceLockSession
    let effects: [AwayLockEffect]
    let isManualLockGuarded: Bool
}

/// 确定性纯逻辑 5 状态自动落锁内核：
/// 1. 物理 `.hidSystemState` 活动拥有绝对一票否决权（人在桌前绝不误锁）；
/// 2. 弱信号路径等待用户所选 5/10/15s，同时物理闲置强制 >= 15s；纯失联路径等待 >=15s 且物理闲置 >=45s；
/// 3. 自动锁屏后 <5s 内若无物理输入却收到解锁通知，标记 `suspiciousQuickUnlock` 告警，持续 60s 无物理输入且仍离席时安全补锁 1 次（防死循环）。
struct AwayLockStateMachine {
    static let suspiciousUnlockWindowSeconds: TimeInterval = 5.0
    static let safetyRelockDelaySeconds: TimeInterval = 60.0
    static let lockPendingTimeoutSeconds: TimeInterval = 3.0
    static let lossOnlyMinimumDelaySeconds: TimeInterval = 15.0
    static let lossOnlyRequiredIdleSeconds: TimeInterval = 45.0
    static let activeInputVetoThresholdSeconds: TimeInterval = 3.0

    private(set) var state: AwayLockState = .inactive(.disabled)
    private(set) var isManualLockGuarded = false
    private(set) var lastWakeTimestamp: TimeInterval?

    private var lastAutoLockContext: (lockedAt: TimeInterval, armedIDs: Set<UUID>, wasRelock: Bool)?
    private var previousPhysicalState: PresenceState = .unknown

    /// 启发式判定手动锁屏：非 FinderX 主动发起且最近 8s 内存在物理键鼠输入。
    static func isLikelyManualLock(wasTriggeredByFinderX: Bool, physicalIdleSeconds: TimeInterval?) -> Bool {
        guard !wasTriggeredByFinderX, let idle = physicalIdleSeconds, idle.isFinite else { return false }
        return idle >= 0 && idle < 8.0
    }

    mutating func reset(reason: AwayLockState.InactiveReason = .disabled) {
        state = .inactive(reason)
        isManualLockGuarded = false
        lastAutoLockContext = nil
        previousPhysicalState = .unknown
    }

    /// 记录 OS 确认锁屏事件，返回是否触发了手动锁屏防误唤醒保护。
    @discardableResult
    mutating func handleScreenLocked(
        at now: TimeInterval,
        wasTriggeredByFinderX: Bool,
        physicalIdle: TimeInterval?,
        config: PresenceConfig
    ) -> Bool {
        if case .lockPending(_, let armedIDs, let relockAttempted) = state {
            lastAutoLockContext = (lockedAt: now, armedIDs: armedIDs, wasRelock: relockAttempted)
        } else if wasTriggeredByFinderX {
            // 若调用方已绕过 tick 直接锁屏，保留已有上下文但不伪造布防集
            if lastAutoLockContext == nil {
                lastAutoLockContext = (lockedAt: now, armedIDs: [], wasRelock: false)
            }
        } else {
            lastAutoLockContext = nil
        }

        state = .inactive(.screenLocked)
        let manualGuarded = config.manualLockGuardEnabled &&
            Self.isLikelyManualLock(wasTriggeredByFinderX: wasTriggeredByFinderX, physicalIdleSeconds: physicalIdle)
        if manualGuarded {
            isManualLockGuarded = true
        }
        return manualGuarded
    }

    /// 处理 OS 解锁通知，识别锁屏后 < 5s 内物理输入未归零的假解锁弹回。
    mutating func handleScreenUnlocked(
        at now: TimeInterval,
        physicalIdle: TimeInterval?
    ) -> [AwayLockEffect] {
        isManualLockGuarded = false
        var effects: [AwayLockEffect] = []

        if let ctx = lastAutoLockContext, now >= ctx.lockedAt {
            let elapsed = now - ctx.lockedAt
            let noPhysicalInput = physicalIdle == nil || (physicalIdle ?? 0) > Self.suspiciousUnlockWindowSeconds
            if elapsed < Self.suspiciousUnlockWindowSeconds && noPhysicalInput && !ctx.armedIDs.isEmpty {
                state = .disarmed(
                    since: now,
                    suspiciousQuickUnlock: true,
                    priorArmedIDs: ctx.armedIDs,
                    relockAttempted: ctx.wasRelock,
                    cancelledByActivity: false
                )
                effects.append(.logSuspiciousQuickUnlock(elapsedSinceLock: elapsed, physicalIdle: physicalIdle))
                lastAutoLockContext = nil
                return effects
            }
        }

        lastAutoLockContext = nil
        state = .disarmed(
            since: now,
            suspiciousQuickUnlock: false,
            priorArmedIDs: [],
            relockAttempted: false,
            cancelledByActivity: false
        )
        return effects
    }

    mutating func markDidWakeDisplay(at now: TimeInterval) {
        lastWakeTimestamp = now
    }

    /// 单调时钟评估主入口（纯函数风格，零外部 I/O）。
    mutating func tick(_ input: AwayLockTickInput) -> AwayLockTickOutput {
        let now = input.now
        let physicalOverall = DeviceSignalFilter.aggregate(input.telemetry, mode: input.config.matchMode)
        defer { previousPhysicalState = physicalOverall }

        var effects: [AwayLockEffect] = []
        let validIDs = Set(input.telemetry.map(\.device.id))
        let idle = input.physicalHIDIdle.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }

        // 1. 最高优先级硬边界：关闭 / 休眠 / 屏幕已锁 / 扫描不健康
        guard input.enabled else {
            state = .inactive(.disabled)
            return makeOutput(lockStatus: .disabled, session: PresenceLockSession(), effects: effects)
        }
        guard !input.systemAsleep else {
            state = .inactive(.systemAsleep)
            return makeOutput(lockStatus: .unavailable, session: PresenceLockSession(), effects: effects)
        }
        if input.osScreenLocked {
            if case .lockPending(_, let armedIDs, let relockAttempted) = state {
                lastAutoLockContext = (lockedAt: now, armedIDs: armedIDs, wasRelock: relockAttempted)
            }
            state = .inactive(.screenLocked)
            // 息屏且锁屏状态下，仅在显式开启实验性靠近唤醒时处理唤醒逻辑
            if physicalOverall == .away && previousPhysicalState != .away &&
                input.telemetry.contains(where: { $0.evidence == .weakConfirmed }) {
                isManualLockGuarded = false
            }
            if input.config.wakeOnApproachEnabled,
               input.displayAsleep,
               physicalOverall == .near,
               previousPhysicalState == .away,
               !(input.config.manualLockGuardEnabled && isManualLockGuarded) {
                let cooldownOK = lastWakeTimestamp.map { (now - $0) >= max(3.0, input.config.wakeCooldownSeconds) } ?? true
                if cooldownOK {
                    effects.append(.wakeDisplay)
                }
            }
            let status: PresenceLockStatus = input.config.lockOnAwayEnabled ? .locked : .disabled
            return makeOutput(lockStatus: status, session: PresenceLockSession(), effects: effects)
        }
        guard input.config.lockOnAwayEnabled else {
            state = .inactive(.disabled)
            return makeOutput(lockStatus: .disabled, session: PresenceLockSession(), effects: effects)
        }
        guard input.scanHealthy, !validIDs.isEmpty else {
            state = .inactive(.bluetoothUnavailable)
            return makeOutput(lockStatus: .unavailable, session: PresenceLockSession(), effects: effects)
        }

        // 若从 inactive 恢复到可运行解锁态，进入干净的 disarmed 基线
        if case .inactive = state {
            state = .disarmed(
                since: now,
                suspiciousQuickUnlock: false,
                priorArmedIDs: [],
                relockAttempted: false,
                cancelledByActivity: false
            )
        }

        // 2. 按当前有限状态执行确定性转移
        switch state {
        case .inactive:
            return makeOutput(lockStatus: .unavailable, session: PresenceLockSession(), effects: effects)

        case .lockPending(let requestedAt, let armedIDs, let relockAttempted):
            if now - requestedAt >= Self.lockPendingTimeoutSeconds {
                // 3 秒内 OS 仍未进入锁屏态：记录超时并转为 disarmed，防止永久卡死
                effects.append(.logLockRequestTimedOut)
                let noPhysicalInput = idle == nil || (idle ?? 0) > Self.suspiciousUnlockWindowSeconds
                state = .disarmed(
                    since: now,
                    suspiciousQuickUnlock: noPhysicalInput && !armedIDs.isEmpty,
                    priorArmedIDs: armedIDs.intersection(validIDs),
                    relockAttempted: relockAttempted,
                    cancelledByActivity: false
                )
                let session = PresenceLockSession(
                    monitoredDeviceIDs: [],
                    state: physicalOverall,
                    progress: nil,
                    suspiciousQuickUnlock: noPhysicalInput && !armedIDs.isEmpty,
                    cancelledByActivity: false
                )
                return makeOutput(lockStatus: .waitingForDevice, session: session, effects: effects)
            }
            let session = PresenceLockSession(monitoredDeviceIDs: armedIDs.intersection(validIDs), state: .away)
            return makeOutput(lockStatus: .confirming, session: session, effects: effects)

        case .disarmed(let since, var suspiciousQuickUnlock, var priorArmedIDs, let relockAttempted, let cancelledByActivity):
            priorArmedIDs.formIntersection(validIDs)

            // 一旦在 disarmed 之后检测到真实物理输入，说明真人已回到桌前，立刻解除假解锁告警与补锁候选
            if let idle, (now - idle) > (since + 0.5) {
                suspiciousQuickUnlock = false
                priorArmedIDs.removeAll()
            }

            // 本会话新确认在场的设备自动建立布防基线
            let freshNearIDs = Set(input.telemetry.compactMap { item -> UUID? in
                guard item.state == .near,
                      let confirmedAt = input.lastNearConfirmedAt[item.device.id],
                      confirmedAt > since else { return nil }
                return item.device.id
            })
            if !freshNearIDs.isEmpty {
                state = .armedPresent(armedDeviceIDs: freshNearIDs, since: now)
                let scoped = input.telemetry.filter { freshNearIDs.contains($0.device.id) }
                let session = PresenceLockSession(
                    monitoredDeviceIDs: freshNearIDs,
                    state: DeviceSignalFilter.aggregate(scoped, mode: input.config.matchMode)
                )
                return makeOutput(lockStatus: .armed, session: session, effects: effects)
            }

            // 假解锁安全补锁通道：持续 60s 无任何物理输入且原布防设备仍离席，仅补锁 1 次
            if suspiciousQuickUnlock && !relockAttempted && !priorArmedIDs.isEmpty {
                let eval = evaluateDeparture(
                    armedIDs: priorArmedIDs,
                    telemetry: input.telemetry,
                    mode: input.config.matchMode
                )
                if eval.isDeparted,
                   (now - since) >= Self.safetyRelockDelaySeconds,
                   let idle, idle >= Self.safetyRelockDelaySeconds {
                    state = .lockPending(requestedAt: now, armedDeviceIDs: priorArmedIDs, relockAttempted: true)
                    effects.append(.lockScreen(pauseMedia: input.config.pauseMediaOnAway, isSafetyRelock: true))
                    let session = PresenceLockSession(
                        monitoredDeviceIDs: priorArmedIDs,
                        state: .away,
                        progress: nil,
                        suspiciousQuickUnlock: true,
                        cancelledByActivity: false
                    )
                    return makeOutput(lockStatus: .confirming, session: session, effects: effects)
                }
            }

            state = .disarmed(
                since: since,
                suspiciousQuickUnlock: suspiciousQuickUnlock,
                priorArmedIDs: priorArmedIDs,
                relockAttempted: relockAttempted,
                cancelledByActivity: cancelledByActivity
            )
            let session = PresenceLockSession(
                monitoredDeviceIDs: [],
                state: physicalOverall,
                progress: nil,
                suspiciousQuickUnlock: suspiciousQuickUnlock,
                cancelledByActivity: cancelledByActivity
            )
            return makeOutput(lockStatus: .waitingForDevice, session: session, effects: effects)

        case .armedPresent(var armedIDs, let since):
            armedIDs.formIntersection(validIDs)
            for item in input.telemetry where item.state == .near {
                if let confirmedAt = input.lastNearConfirmedAt[item.device.id], confirmedAt >= since {
                    armedIDs.insert(item.device.id)
                }
            }
            guard !armedIDs.isEmpty else {
                state = .disarmed(since: now, suspiciousQuickUnlock: false, priorArmedIDs: [], relockAttempted: false, cancelledByActivity: false)
                return makeOutput(lockStatus: .waitingForDevice, session: PresenceLockSession(state: physicalOverall), effects: effects)
            }

            let eval = evaluateDeparture(armedIDs: armedIDs, telemetry: input.telemetry, mode: input.config.matchMode)
            if eval.isDeparted {
                state = .confirmingDeparture(armedDeviceIDs: armedIDs, startedAt: now, byLossOnly: eval.byLossOnly)
                let progress = departureProgress(
                    now: now,
                    startedAt: now,
                    byLossOnly: eval.byLossOnly,
                    physicalIdle: idle,
                    config: input.config
                )
                let session = PresenceLockSession(monitoredDeviceIDs: armedIDs, state: .away, progress: progress)
                return makeOutput(lockStatus: .confirming, session: session, effects: effects)
            }

            state = .armedPresent(armedDeviceIDs: armedIDs, since: since)
            let session = PresenceLockSession(monitoredDeviceIDs: armedIDs, state: eval.scopedState)
            return makeOutput(lockStatus: .armed, session: session, effects: effects)

        case .confirmingDeparture(var armedIDs, let startedAt, _):
            armedIDs.formIntersection(validIDs)
            guard !armedIDs.isEmpty else {
                state = .disarmed(since: now, suspiciousQuickUnlock: false, priorArmedIDs: [], relockAttempted: false, cancelledByActivity: false)
                return makeOutput(lockStatus: .waitingForDevice, session: PresenceLockSession(state: physicalOverall), effects: effects)
            }

            let eval = evaluateDeparture(armedIDs: armedIDs, telemetry: input.telemetry, mode: input.config.matchMode)
            if !eval.isDeparted {
                // 设备回归或信号回升：取消倒计时，平滑回到在场布防
                for item in input.telemetry where item.state == .near {
                    armedIDs.insert(item.device.id)
                }
                state = .armedPresent(armedDeviceIDs: armedIDs, since: startedAt)
                let session = PresenceLockSession(monitoredDeviceIDs: armedIDs, state: eval.scopedState)
                return makeOutput(lockStatus: .armed, session: session, effects: effects)
            }

            // 物理 HID 一票否决：离开确认期间出现真实硬件键鼠操作，立即取消本次离席
            if let idle,
               idle < Self.activeInputVetoThresholdSeconds || (now - idle) > (startedAt + 0.5) {
                state = .disarmed(
                    since: now,
                    suspiciousQuickUnlock: false,
                    priorArmedIDs: [],
                    relockAttempted: false,
                    cancelledByActivity: true
                )
                let session = PresenceLockSession(
                    monitoredDeviceIDs: [],
                    state: physicalOverall,
                    progress: nil,
                    suspiciousQuickUnlock: false,
                    cancelledByActivity: true
                )
                return makeOutput(lockStatus: .waitingForDevice, session: session, effects: effects)
            }

            let requiredDelay = eval.byLossOnly
                ? max(Self.lossOnlyMinimumDelaySeconds, input.config.effectiveProtectionSeconds)
                : input.config.effectiveProtectionSeconds
            let requiredIdle = eval.byLossOnly
                ? Self.lossOnlyRequiredIdleSeconds
                : input.config.effectivePhysicalIdleSeconds
            let elapsed = max(0, now - startedAt)

            if let idle, elapsed >= requiredDelay, idle >= requiredIdle {
                state = .lockPending(requestedAt: now, armedDeviceIDs: armedIDs, relockAttempted: false)
                effects.append(.lockScreen(pauseMedia: input.config.pauseMediaOnAway, isSafetyRelock: false))
                let session = PresenceLockSession(monitoredDeviceIDs: armedIDs, state: .away)
                return makeOutput(lockStatus: .confirming, session: session, effects: effects)
            }

            state = .confirmingDeparture(armedDeviceIDs: armedIDs, startedAt: startedAt, byLossOnly: eval.byLossOnly)
            let progress = departureProgress(
                now: now,
                startedAt: startedAt,
                byLossOnly: eval.byLossOnly,
                physicalIdle: idle,
                config: input.config
            )
            let session = PresenceLockSession(monitoredDeviceIDs: armedIDs, state: .away, progress: progress)
            return makeOutput(lockStatus: .confirming, session: session, effects: effects)
        }
    }

    // MARK: - 内部纯辅助函数

    private func evaluateDeparture(
        armedIDs: Set<UUID>,
        telemetry: [PresenceTrustedDeviceTelemetry],
        mode: PresenceDeviceMatchMode
    ) -> (isDeparted: Bool, byLossOnly: Bool, scopedState: PresenceState) {
        let scoped = telemetry.filter { armedIDs.contains($0.device.id) }
        guard !scoped.isEmpty else { return (false, false, .unknown) }

        switch mode {
        case .anyTrustedNear:
            // 任一注册设备明确在场（即便尚未入网）立即否决离席
            if telemetry.contains(where: { $0.state == .near }) {
                return (false, false, .near)
            }
            let allAway = scoped.allSatisfy { $0.state == .away }
            guard allAway else { return (false, false, .unknown) }
            let hasMeasuredWeak = scoped.contains { $0.evidence == .weakConfirmed }
            return (true, !hasMeasuredWeak, .away)

        case .allTrustedNear:
            if scoped.allSatisfy({ $0.state == .near }) {
                return (false, false, .near)
            }
            let departed = scoped.filter { $0.state == .away }
            guard !departed.isEmpty else { return (false, false, .unknown) }
            let hasMeasuredWeak = departed.contains { $0.evidence == .weakConfirmed }
            return (true, !hasMeasuredWeak, .away)
        }
    }

    private func departureProgress(
        now: TimeInterval,
        startedAt: TimeInterval,
        byLossOnly: Bool,
        physicalIdle: TimeInterval?,
        config: PresenceConfig
    ) -> PresenceLockSession.Progress {
        let requiredDelay = byLossOnly
            ? max(Self.lossOnlyMinimumDelaySeconds, config.effectiveProtectionSeconds)
            : config.effectiveProtectionSeconds
        let requiredIdle = byLossOnly
            ? Self.lossOnlyRequiredIdleSeconds
            : config.effectivePhysicalIdleSeconds
        let confirmationRemaining = Int(ceil(max(0, requiredDelay - max(0, now - startedAt))))
        let idleRemaining = physicalIdle.map { Int(ceil(max(0, requiredIdle - $0))) }
        return PresenceLockSession.Progress(
            confirmationRemaining: confirmationRemaining,
            idleRemaining: idleRemaining
        )
    }

    private func makeOutput(
        lockStatus: PresenceLockStatus,
        session: PresenceLockSession,
        effects: [AwayLockEffect]
    ) -> AwayLockTickOutput {
        AwayLockTickOutput(
            state: state,
            lockStatus: lockStatus,
            session: session,
            effects: effects,
            isManualLockGuarded: isManualLockGuarded
        )
    }
}
