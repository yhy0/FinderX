import Foundation

/// Pure, deterministic BLE proximity estimator using continuous-time EMA smoothing,
/// Schmitt trigger hysteresis, asymmetric confirmation dwell, and signal-loss timeout.
///
/// Modeled after FinderX's thermal fan observer (`SystemMonitorService.swift`) so it
/// remains sampling-interval invariant across irregular BLE advertisement intervals.
final class ProximityEstimator {
    private struct DeviceTrack {
        var smoothedRSSI: Double?
        var lastRawRSSI: Int?
        var lastSampleTime: TimeInterval?
        var state: PresenceState = .unknown
        var pendingNearSince: TimeInterval?
        var pendingAwaySince: TimeInterval?
    }

    /// Continuous-time EMA time constant (seconds). Smooths transient pocket/body dips
    /// while remaining responsive when walking away or returning.
    static let defaultTimeConstant: TimeInterval = 1.5

    private let timeConstant: TimeInterval
    private var tracks: [UUID: DeviceTrack] = [:]

    init(timeConstant: TimeInterval = ProximityEstimator.defaultTimeConstant) {
        self.timeConstant = max(0.2, timeConstant)
    }

    func reset() {
        tracks.removeAll()
    }

    func pruneTracks(keeping validIDs: Set<UUID>) {
        tracks = tracks.filter { validIDs.contains($0.key) }
    }

    /// Filters out CoreBluetooth sentinel/impossible RSSI values (e.g. `127` = unavailable).
    static func isValidRSSI(_ rssi: Int) -> Bool {
        rssi >= -110 && rssi <= -1
    }

    /// Ingests a raw BLE RSSI reading for a trusted device.
    func ingest(deviceID: UUID, rawRSSI: Int, timestamp: TimeInterval, config: PresenceConfig) {
        guard Self.isValidRSSI(rawRSSI) else { return }
        var track = tracks[deviceID] ?? DeviceTrack()
        let rawDouble = Double(rawRSSI)

        if let prev = track.smoothedRSSI, let lastTime = track.lastSampleTime {
            let dt = max(0.05, min(10.0, timestamp - lastTime))
            let alpha = 1.0 - exp(-dt / timeConstant)
            track.smoothedRSSI = prev + (rawDouble - prev) * alpha
        } else {
            track.smoothedRSSI = rawDouble
        }

        track.lastRawRSSI = rawRSSI
        track.lastSampleTime = timestamp
        updateDeviceState(&track, now: timestamp, config: config)
        tracks[deviceID] = track
    }

    /// Evaluates current state for all trusted devices (including signal-loss timeouts)
    /// and returns per-device telemetry plus the aggregated overall state.
    func evaluate(
        trustedDevices: [PresenceTrustedDevice],
        now: TimeInterval,
        config: PresenceConfig
    ) -> (overall: PresenceState, telemetry: [PresenceTrustedDeviceTelemetry]) {
        guard !trustedDevices.isEmpty else {
            return (.unknown, [])
        }

        let validIDs = Set(trustedDevices.map(\.id))
        pruneTracks(keeping: validIDs)

        var results: [PresenceTrustedDeviceTelemetry] = []
        results.reserveCapacity(trustedDevices.count)

        for device in trustedDevices {
            var track = tracks[device.id] ?? DeviceTrack()
            let timedOut = isTrackTimedOut(track, now: now, config: config)
            if timedOut {
                track.state = .away
                track.pendingNearSince = nil
                track.pendingAwaySince = nil
                tracks[device.id] = track
            } else {
                updateDeviceState(&track, now: now, config: config)
                tracks[device.id] = track
            }

            let lastSeenDate: Date? = track.lastSampleTime.map { sampleTime in
                let age = max(0, now - sampleTime)
                return Date().addingTimeInterval(-age)
            }
            results.append(PresenceTrustedDeviceTelemetry(
                device: device,
                rawRSSI: timedOut ? nil : track.lastRawRSSI,
                smoothedRSSI: timedOut ? nil : track.smoothedRSSI,
                state: track.state,
                lastSeen: lastSeenDate,
                isTimedOut: timedOut
            ))
        }

        let overall = aggregate(states: results.map(\.state), mode: config.matchMode)
        return (overall, results)
    }

    private func isTrackTimedOut(_ track: DeviceTrack, now: TimeInterval, config: PresenceConfig) -> Bool {
        guard let lastSample = track.lastSampleTime else { return false }
        return (now - lastSample) >= max(3.0, config.signalLossTimeoutSeconds)
    }

    private func updateDeviceState(_ track: inout DeviceTrack, now: TimeInterval, config: PresenceConfig) {
        guard let smoothed = track.smoothedRSSI else { return }
        let nearThreshold = Double(config.nearThresholdDBm)
        let awayThreshold = Double(config.effectiveAwayThresholdDBm)

        switch track.state {
        case .unknown:
            if smoothed >= nearThreshold {
                track.pendingAwaySince = nil
                if let since = track.pendingNearSince {
                    if (now - since) >= max(0.0, config.nearConfirmSeconds) {
                        track.state = .near
                        track.pendingNearSince = nil
                    }
                } else {
                    track.pendingNearSince = now
                    if config.nearConfirmSeconds <= 0 {
                        track.state = .near
                        track.pendingNearSince = nil
                    }
                }
            } else if smoothed <= awayThreshold {
                track.pendingNearSince = nil
                if let since = track.pendingAwaySince {
                    if (now - since) >= max(0.0, config.awayConfirmSeconds) {
                        track.state = .away
                        track.pendingAwaySince = nil
                    }
                } else {
                    track.pendingAwaySince = now
                    if config.awayConfirmSeconds <= 0 {
                        track.state = .away
                        track.pendingAwaySince = nil
                    }
                }
            } else {
                // Inside deadband on initial boot: treat as near once observed in midrange only if already above away threshold
                // Stay unknown until a clear near or away reading arrives.
                track.pendingNearSince = nil
                track.pendingAwaySince = nil
            }

        case .near:
            track.pendingNearSince = nil
            if smoothed <= awayThreshold {
                if let since = track.pendingAwaySince {
                    if (now - since) >= max(0.0, config.awayConfirmSeconds) {
                        track.state = .away
                        track.pendingAwaySince = nil
                    }
                } else {
                    track.pendingAwaySince = now
                    if config.awayConfirmSeconds <= 0 {
                        track.state = .away
                        track.pendingAwaySince = nil
                    }
                }
            } else {
                // Hysteresis deadband: stay .near and reset away dwell timer
                track.pendingAwaySince = nil
            }

        case .away:
            track.pendingAwaySince = nil
            if smoothed >= nearThreshold {
                if let since = track.pendingNearSince {
                    if (now - since) >= max(0.0, config.nearConfirmSeconds) {
                        track.state = .near
                        track.pendingNearSince = nil
                    }
                } else {
                    track.pendingNearSince = now
                    if config.nearConfirmSeconds <= 0 {
                        track.state = .near
                        track.pendingNearSince = nil
                    }
                }
            } else {
                // Hysteresis deadband: stay .away and reset near dwell timer
                track.pendingNearSince = nil
            }
        }
    }

    private func aggregate(states: [PresenceState], mode: PresenceDeviceMatchMode) -> PresenceState {
        guard !states.isEmpty else { return .unknown }
        switch mode {
        case .anyTrustedNear:
            if states.contains(.near) { return .near }
            if states.allSatisfy({ $0 == .away }) { return .away }
            return .unknown
        case .allTrustedNear:
            if states.allSatisfy({ $0 == .near }) { return .near }
            if states.contains(.away) { return .away }
            return .unknown
        }
    }
}

/// Pure policy engine deciding whether a presence transition should lock the screen,
/// wake the display, or pause media — enforcing manual-lock guard, sleep safety, and wake cooldown.
enum PresencePolicyAction: Equatable {
    case lockScreen(pauseMedia: Bool)
    case wakeDisplay
}

struct PresencePolicyInput: Equatable {
    let previousState: PresenceState
    let currentState: PresenceState
    let isScreenLocked: Bool
    let isDisplayAsleep: Bool
    let isSystemAsleep: Bool
    let isManualLockGuarded: Bool
    let lastWakeTimestamp: TimeInterval?
    let now: TimeInterval
    let config: PresenceConfig
}

struct PresencePolicyDecision: Equatable {
    let actions: [PresencePolicyAction]
    let clearManualLockGuard: Bool
}

enum PresencePolicyEngine {
    /// Heuristic: macOS does not include a lock-reason flag on `com.apple.screenIsLocked`.
    /// If FinderX did not initiate the lock and the user interacted with HID recently (< 8s),
    /// treat it as an intentional manual lock.
    static func isLikelyManualLock(wasTriggeredByFinderX: Bool, hidIdleSeconds: TimeInterval) -> Bool {
        guard !wasTriggeredByFinderX else { return false }
        return hidIdleSeconds >= 0 && hidIdleSeconds < 8.0
    }

    static func evaluate(_ input: PresencePolicyInput) -> PresencePolicyDecision {
        // Never act while the Mac is in full system sleep.
        guard !input.isSystemAsleep else {
            return PresencePolicyDecision(actions: [], clearManualLockGuard: false)
        }

        var actions: [PresencePolicyAction] = []
        var clearManualGuard = false

        // Leaving desk (.near -> .away):
        // 1. Clear manual lock guard once the user actually walks away.
        // 2. Auto-lock if enabled and screen is not already locked.
        if input.currentState == .away && input.previousState == .near {
            if input.isManualLockGuarded {
                clearManualGuard = true
            }
            if input.config.lockOnAwayEnabled && !input.isScreenLocked {
                actions.append(.lockScreen(pauseMedia: input.config.pauseMediaOnAway))
            }
        }

        // Approaching desk (.away -> .near):
        // Experimental wake: only when screen is locked, display is asleep, opt-in enabled,
        // not suppressed by manual lock guard, and outside wake cooldown.
        if input.currentState == .near && input.previousState == .away {
            let cooldownOK: Bool = {
                guard let last = input.lastWakeTimestamp else { return true }
                return (input.now - last) >= max(3.0, input.config.wakeCooldownSeconds)
            }()
            let guardBlocked = input.config.manualLockGuardEnabled && input.isManualLockGuarded
            if input.config.wakeOnApproachEnabled
                && input.isScreenLocked
                && input.isDisplayAsleep
                && !guardBlocked
                && cooldownOK {
                actions.append(.wakeDisplay)
            }
        }

        return PresencePolicyDecision(actions: actions, clearManualLockGuard: clearManualGuard)
    }

    /// Resolves a discovered peripheral to a trusted device either by exact CoreBluetooth UUID
    /// or by an independently verified Bluetooth MAC address. Never derive
    /// that address from a display-name match or from proximity/RSSI.
    static func matchTrustedDevice(
        peripheralUUID: String,
        bluetoothAddress: String?,
        in trustedDevices: [PresenceTrustedDevice]
    ) -> Int? {
        if let exactIdx = trustedDevices.firstIndex(where: { $0.peripheralUUID.caseInsensitiveCompare(peripheralUUID) == .orderedSame }) {
            return exactIdx
        }
        if let normalized = PresenceTrustedDevice.normalizedAddress(bluetoothAddress),
           let macIdx = trustedDevices.firstIndex(where: { $0.bluetoothAddress == normalized }) {
            return macIdx
        }
        return nil
    }
}
