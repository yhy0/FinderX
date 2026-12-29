import Foundation

/// A bounded, time-aware median + EMA and Schmitt hysteresis estimator. Only
/// independent fresh samples can complete a weak/near dwell; periodic ticks
/// never stretch one old RSSI value into sustained departure evidence.
final class ProximityEstimator {
    private struct Sample { let time: TimeInterval; let value: Double }
    private struct DeviceTrack {
        var samples: [Sample] = []
        var intervals: [TimeInterval] = []
        var raw: Int?
        var validPacketCount = 0
        var median: Double?
        var ema: Double?
        var lastSample: TimeInterval?
        var lastFilter: TimeInterval?
        var state: PresenceState = .unknown
        var everNear = false
        var recoveringNear = false
        var nearSince: TimeInterval?
        var nearCount = 0
        var nearLast: TimeInterval?
        var weakSince: TimeInterval?
        var weakLast: TimeInterval?
        var weakCount = 0
        var weakReturnGap: PresenceRadioGapEvidence?
        var consecutiveWeakBuckets = 0

        mutating func clearWeak() { weakSince = nil; weakLast = nil; weakCount = 0 }
        mutating func clearNear() { nearSince = nil; nearLast = nil; nearCount = 0 }
    }

    static let defaultTimeConstant: TimeInterval = 1.5
    private static let bucketSeconds: TimeInterval = 0.40
    private let timeConstant: TimeInterval
    private var tracks: [UUID: DeviceTrack] = [:]

    init(timeConstant: TimeInterval = ProximityEstimator.defaultTimeConstant) {
        self.timeConstant = max(0.2, timeConstant)
    }
    func reset() { tracks.removeAll() }
    func pruneTracks(keeping validIDs: Set<UUID>) { tracks = tracks.filter { validIDs.contains($0.key) } }
    static func isValidRSSI(_ rssi: Int) -> Bool { rssi >= -110 && rssi <= -1 }

    private func percentile90(_ values: [TimeInterval]) -> TimeInterval? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[min(sorted.count - 1, max(0, Int(ceil(Double(sorted.count) * 0.9)) - 1))]
    }

    private func lossWindows(_ track: DeviceTrack, config: PresenceConfig) -> (soft: TimeInterval, hard: TimeInterval) {
        // Passive BLE peers (especially background mobile/wearable devices) can
        // legitimately stop advertising for several seconds. Adapt to gaps, not
        // packet bursts. Silence first means uncertain, not proven distant.
        let cadence = percentile90(track.intervals) ?? 0
        let soft = max(3, config.signalLossTimeoutSeconds, min(60, 3 * cadence))
        return (soft, max(60, soft * 2, 2 * config.effectiveProtectionSeconds))
    }

    private func nearGapAnchor(_ track: DeviceTrack, softLoss: TimeInterval,
                               config: PresenceConfig) -> PresenceRadioGapAnchor? {
        // A hysteretic near label alone is insufficient: demand a real strong
        // last packet and a strong filtered baseline before the silence.
        guard track.state == .near, let last = track.lastSample,
              let raw = track.raw, let ema = track.ema,
              raw >= config.nearThresholdDBm, ema >= Double(config.nearThresholdDBm) else { return nil }
        return .init(lastNearPacketTime: last, softLossOnset: last + softLoss,
                     nearRSSI: min(Double(raw), ema))
    }

    static func isExtremeWeak(_ raw: Double, relativeTo baseline: Double, config: PresenceConfig) -> Bool {
        raw <= Double(min(-85, config.effectiveAwayThresholdDBm - 10)) && baseline - raw >= 20
    }

    func ingest(deviceID: UUID, rawRSSI: Int, timestamp: TimeInterval, config: PresenceConfig) {
        guard Self.isValidRSSI(rawRSSI), timestamp.isFinite else { return }
        var track = tracks[deviceID] ?? DeviceTrack()
        if let last = track.lastSample, timestamp < last { return }
        let away = Double(config.effectiveAwayThresholdDBm)
        let near = Double(config.nearThresholdDBm)
        let raw = Double(rawRSSI)
        let oldWindows = lossWindows(track, config: config)
        if let last = track.lastSample, timestamp - last >= oldWindows.soft {
            // The gate must already have observed this exact near-to-gap
            // anchor before a weak return can corroborate a second peer.
            if let anchor = nearGapAnchor(track, softLoss: oldWindows.soft, config: config),
               Self.isExtremeWeak(raw, relativeTo: anchor.nearRSSI, config: config) {
                track.weakReturnGap = .init(anchor: anchor, weakReturnTime: timestamp)
            } else {
                track.weakReturnGap = nil
            }

            // Old smoothed RSSI/dwell is no longer evidence. A previously near
            // device returning in the Schmitt deadband is eligible to re-confirm
            // without needing to cross the stricter first-detection threshold.
            track.recoveringNear = track.state == .near || (track.recoveringNear && track.everNear)
            track.state = .unknown
            track.samples.removeAll(); track.ema = nil; track.median = nil; track.lastFilter = nil
            track.clearWeak(); track.clearNear(); track.consecutiveWeakBuckets = 0
        } else if let gap = track.weakReturnGap {
            // No new weak sample may renew an expired witness. Any mid/strong
            // receipt revokes the entire witness, even before bucket filtering.
            if let previous = gap.weakReturnTime,
               timestamp - previous <= PresenceCorroboratedDepartureGate.weakFreshness,
               Self.isExtremeWeak(raw, relativeTo: gap.anchor.nearRSSI, config: config) {
                if timestamp - previous >= Self.bucketSeconds {
                    track.weakReturnGap?.weakReturnTime = timestamp
                }
            } else {
                track.weakReturnGap = nil
            }
        }
        if let last = track.lastSample {
            let gap = timestamp - last
            if gap >= Self.bucketSeconds, gap <= 120 {
                track.intervals.append(gap)
                if track.intervals.count > 16 { track.intervals.removeFirst() }
            }
        }
        track.lastSample = timestamp
        track.raw = rawRSSI
        track.validPacketCount &+= 1

        // A fresh strong/deadband recovery is a veto against stale weak evidence
        // even if it arrives inside a coalesced advertisement burst.
        if raw > away {
            track.consecutiveWeakBuckets = 0
            track.clearWeak()
            if track.state == .away {
                track.state = .unknown
                track.clearNear()
                // Measured departure retains the strict near threshold; only
                // recovery from a radio gap gets the relaxed deadband.
                track.recoveringNear = false
            }
        }
        if raw < near && !(track.recoveringNear && raw >= away + 6) { track.clearNear() }

        if let previous = track.lastFilter, timestamp - previous < Self.bucketSeconds {
            tracks[deviceID] = track
            return
        }

        if raw <= away { track.consecutiveWeakBuckets = min(5, track.consecutiveWeakBuckets + 1) }
        track.samples.removeAll { timestamp - $0.time > 8 }
        track.samples.append(Sample(time: timestamp, value: raw))
        if track.samples.count > 5 { track.samples.removeFirst() }
        let sorted = track.samples.map(\.value).sorted()
        let median = sorted.count.isMultiple(of: 2)
            ? (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
            : sorted[sorted.count / 2]
        track.median = median
        if let previous = track.ema, let last = track.lastFilter {
            let dt = max(0.05, min(2, timestamp - last))
            track.ema = previous + (median - previous) * (1 - exp(-dt / timeConstant))
        } else { track.ema = median }
        track.lastFilter = timestamp
        let filtered = track.ema ?? median
        let nearThreshold = track.recoveringNear ? min(near, away + 6) : near
        let cadence = percentile90(track.intervals) ?? 0
        let continuity = max(2.5, min(8, cadence * 2.5))

        if track.state != .near, raw >= nearThreshold, median >= nearThreshold, filtered >= nearThreshold {
            if let last = track.nearLast, timestamp - last > continuity { track.clearNear() }
            if track.nearSince == nil { track.nearSince = timestamp; track.nearCount = 0 }
            track.nearLast = timestamp; track.nearCount += 1
            if config.nearConfirmSeconds <= 0 || (track.nearCount >= 2 && timestamp - (track.nearSince ?? timestamp) >= config.nearConfirmSeconds) {
                track.state = .near; track.everNear = true; track.recoveringNear = false; track.clearNear(); track.clearWeak()
            }
        } else if track.state != .near {
            track.clearNear()
        }

        if raw <= away, median <= away, filtered <= away {
            if let last = track.weakLast, timestamp - last > continuity { track.clearWeak() }
            if track.weakSince == nil { track.weakSince = timestamp; track.weakCount = 0 }
            track.weakLast = timestamp; track.weakCount += 1
            if config.awayConfirmSeconds <= 0 || (track.weakCount >= 3 && timestamp - (track.weakSince ?? timestamp) >= config.awayConfirmSeconds) {
                track.state = .away; track.recoveringNear = false; track.clearNear()
            }
        } else { track.clearWeak() }
        tracks[deviceID] = track
    }

    func evaluate(trustedDevices: [PresenceTrustedDevice], now: TimeInterval, config: PresenceConfig)
        -> (overall: PresenceState, telemetry: [PresenceTrustedDeviceTelemetry]) {
        pruneTracks(keeping: Set(trustedDevices.map(\.id)))
        var results: [PresenceTrustedDeviceTelemetry] = []
        for device in trustedDevices {
            let track = tracks[device.id] ?? DeviceTrack()
            let windows = lossWindows(track, config: config)
            let age = track.lastSample.map { max(0, now - $0) }
            // A previously nearby peer whose last independent buckets were
            // all weak is no longer positively present after a bounded gap.
            // Keep the normal hard-loss deadline; this is uncertainty, not away.
            let weakGapCandidate = track.everNear && track.consecutiveWeakBuckets >= 2 && track.samples.count >= 2 &&
                track.raw.map { $0 <= config.effectiveAwayThresholdDBm } == true &&
                track.samples.allSatisfy { $0.value <= Double(config.effectiveAwayThresholdDBm) }
            let weakGap = config.matchMode == .allTrustedNear && trustedDevices.count == 2 &&
                weakGapCandidate && age.map { $0 >= PresenceWeakGapDepartureGate.minimumGap } == true
            let timedOut = weakGap || (age.map { $0 >= windows.soft } ?? false)
            var state = track.state
            let evidence: PresenceSignalEvidence
            if let age, age >= windows.hard {
                state = .away; evidence = .lossConfirmed
            } else if timedOut {
                state = .unknown; evidence = .signalGap
            } else if track.lastSample == nil {
                state = .unknown; evidence = .waiting
            } else if track.state == .away, track.weakSince != nil {
                // The last independent weak measurement must still be fresh.
                // The overall scan timer cannot extend a weak sample's validity.
                let weakFreshness = max(2.5, min(8, (percentile90(track.intervals) ?? 0) * 2.5))
                if let last = track.weakLast, now - last <= weakFreshness { evidence = .weakConfirmed }
                else { state = .unknown; evidence = .signalGap }
            } else if track.weakSince != nil {
                evidence = .weakPending
            } else if track.state == .near {
                evidence = .near
            } else {
                if state == .away { state = .unknown }
                evidence = .deadband
            }
            let lastSeen = age.map { Date().addingTimeInterval(-$0) }
            let windowValues = track.samples.map(\.value)
            let trend: Double? = {
                guard let first = track.samples.first, let last = track.samples.last, last.time - first.time >= 0.4 else { return nil }
                // Diagnostic secant across independent recent buckets, not a
                // security decision or a distance measurement.
                return (last.value - first.value) / (last.time - first.time)
            }()
            let radioGap: PresenceRadioGapEvidence?
            if evidence == .signalGap || evidence == .lossConfirmed,
               let anchor = nearGapAnchor(track, softLoss: windows.soft, config: config) {
                radioGap = .init(anchor: anchor)
            } else if (evidence == .weakPending || evidence == .weakConfirmed),
                      let gap = track.weakReturnGap, let returned = gap.weakReturnTime,
                      now >= returned, now - returned <= PresenceCorroboratedDepartureGate.weakFreshness {
                radioGap = gap
            } else { radioGap = nil }
            results.append(PresenceTrustedDeviceTelemetry(device: device, rawRSSI: track.raw,
                smoothedRSSI: track.ema, state: state, lastSeen: lastSeen, isTimedOut: timedOut,
                evidence: evidence, medianRSSI: track.median, ageSeconds: age, intervalP90: percentile90(track.intervals),
                softLossSeconds: windows.soft, hardLossSeconds: windows.hard,
                weakSamples: track.weakCount, weakDwellSeconds: track.weakSince.flatMap { start in track.weakLast.map { max(0, $0 - start) } } ?? 0,
                validPacketCount: track.validPacketCount, windowBucketCount: windowValues.count,
                windowMinRSSI: windowValues.min(), windowMaxRSSI: windowValues.max(), trendDBPerSecond: trend,
                radioGapEvidence: radioGap, weakGapCandidate: weakGapCandidate,
                strongNearPacket: track.state == .near &&
                    track.raw.map { $0 >= config.nearThresholdDBm } == true &&
                    track.ema.map { $0 >= Double(config.nearThresholdDBm) } == true))
        }
        return (config.matchMode.aggregate(results), results)
    }
}

private extension PresenceTrustedDeviceTelemetry {
    var confirmedAway: Bool {
        state == .away && (evidence == .weakConfirmed || evidence == .lossConfirmed)
    }
}

private extension PresenceDeviceMatchMode {
    func aggregate(_ devices: [PresenceTrustedDeviceTelemetry]) -> PresenceState {
        guard !devices.isEmpty else { return .unknown }
        switch self {
        case .anyTrustedNear:
            if devices.contains(where: { $0.state == .near }) { return .near }
            return devices.allSatisfy(\.confirmedAway) ? .away : .unknown
        case .allTrustedNear:
            if devices.allSatisfy({ $0.state == .near }) { return .near }
            // Strict mode is intentionally asymmetric with Any Device: leaving
            // a phone on the desk must not defeat a departing Watch (or vice versa).
            return devices.contains(where: \.confirmedAway) ? .away : .unknown
        }
    }
}

/// Extra evidence, not a relaxed signal-loss rule. Only exactly two previously
/// confirmed-near peers in strict mode may use this path. Observe their original
/// independent adaptive soft gaps and new other BLE advertisements during the
/// selected protection interval. In strict two-peer mode the joint absence is
/// stronger evidence than a single loss; the raw estimator still says unknown.
/// An actual extreme weak receipt after both gaps restarts a separate fresh
/// corroboration interval. Any nonqualifying receipt or user input cancels.
private struct PresenceCorroboratedDepartureGate {
    static let weakFreshness: TimeInterval = 8
    static let ambientFreshness: TimeInterval = 20
    private static let maximumObservationGap: TimeInterval = 4
    private static let maximumPacketTimeDifference: TimeInterval = 10
    private static let maximumSoftOnsetDifference: TimeInterval = 12

    private var expectedIDs: Set<UUID> = []
    private var anchors: [UUID: PresenceRadioGapAnchor] = [:]
    private var bothGapsObservedAt: TimeInterval?
    private var lastObservation: TimeInterval?
    private var lastAmbientReceipt: TimeInterval?
    private var weakID: UUID?
    private var weakSince: TimeInterval?
    private var invalidated = false

    struct Decision {
        let timing: PresenceAutoLockGate.Timing
        let eligible: Bool
    }

    mutating func arm(ids: Set<UUID>) {
        self = Self()
        expectedIDs = ids
    }
    mutating func cancel() { invalidated = true }

    mutating func observe(telemetry: [PresenceTrustedDeviceTelemetry], now: TimeInterval,
                          hidIdle: TimeInterval?, otherAdvertisementTime: TimeInterval?,
                          protectionSeconds: TimeInterval)
        -> Decision? {
        guard !invalidated else { return nil }
        guard expectedIDs.count == 2, telemetry.count == 2,
              Set(telemetry.map { $0.device.id }) == expectedIDs else { cancel(); return nil }
        guard now.isFinite else { cancel(); return nil }
        let hasGap = telemetry.contains { item in
            item.radioGapEvidence?.weakReturnTime == nil &&
                item.radioGapEvidence != nil && (item.evidence == .signalGap || item.evidence == .lossConfirmed)
        }
        guard !anchors.isEmpty || hasGap else { cancel(); return nil }
        guard let idle = hidIdle, idle.isFinite, idle >= 0,
              let ambient = otherAdvertisementTime, ambient.isFinite,
              ambient <= now, now - ambient < Self.ambientFreshness else { cancel(); return nil }
        if let previous = lastObservation,
           now < previous || now - previous > Self.maximumObservationGap { cancel(); return nil }
        if let previous = lastAmbientReceipt,
           ambient < previous || ambient - previous >= Self.ambientFreshness { cancel(); return nil }
        lastObservation = now; lastAmbientReceipt = ambient

        // Capture absent-peer anchors before considering any weak return. A
        // snapshot after a scheduler/scanner gap cannot manufacture history.
        let observedBothBefore = bothGapsObservedAt
        var stillMissing: [UUID] = []
        var weakReturns: [(UUID, TimeInterval)] = []
        for item in telemetry {
            let id = item.device.id
            if let gap = item.radioGapEvidence, gap.weakReturnTime == nil,
               item.evidence == .signalGap || item.evidence == .lossConfirmed {
                let anchor = gap.anchor
                guard anchor.lastNearPacketTime.isFinite, anchor.softLossOnset.isFinite,
                      anchor.softLossOnset > anchor.lastNearPacketTime, anchor.softLossOnset <= now else {
                    cancel(); return nil
                }
                if let earlier = anchors[id], earlier != anchor { cancel(); return nil }
                anchors[id] = anchor
                stillMissing.append(id)
            } else if let gap = item.radioGapEvidence, let returned = gap.weakReturnTime,
                      item.evidence == .weakPending || item.evidence == .weakConfirmed {
                guard let both = observedBothBefore, let earlier = anchors[id], earlier == gap.anchor,
                      returned.isFinite, returned >= both, returned <= now,
                      now - returned <= Self.weakFreshness else { cancel(); return nil }
                weakReturns.append((id, returned))
            } else if anchors[id] != nil || item.state != .near || item.evidence != .near {
                // Any mid/strong reappearance, nonqualifying weak receipt or
                // missing anchor cancels this accelerated path until both near.
                cancel(); return nil
            }
        }
        guard let first = anchors.values.map(\.lastNearPacketTime).min(),
              now - idle <= first + 0.5 else { cancel(); return nil }
        if anchors.count == 2 {
            let values = Array(anchors.values)
            guard abs(values[0].lastNearPacketTime - values[1].lastNearPacketTime) <= Self.maximumPacketTimeDifference,
                  abs(values[0].softLossOnset - values[1].softLossOnset) <= Self.maximumSoftOnsetDifference else {
                cancel(); return nil
            }
            if bothGapsObservedAt == nil, stillMissing.count == 2 { bothGapsObservedAt = now }
        }
        if weakID != nil, weakReturns.count != 1 { cancel(); return nil }
        guard anchors.count == 2, let both = bothGapsObservedAt,
              let latestNear = anchors.values.map(\.lastNearPacketTime).max() else { return nil }
        let requiredDelay = TimeInterval(PresenceDepartureProtection.normalized(protectionSeconds))
        let evidence: PresenceAutoLockGate.EvidenceKind
        let began: TimeInterval
        if stillMissing.count == 2 && weakReturns.isEmpty {
            evidence = .dualSignalGap
            began = both
        } else if weakReturns.count == 1 && stillMissing.count == 1, let weak = weakReturns.first {
            // A new extreme weak receipt is positive radio evidence, but it
            // does not borrow elapsed time from the earlier pure-silence path.
            if let earlier = weakID, earlier != weak.0 { cancel(); return nil }
            if weakSince == nil { weakSince = now }
            weakID = weak.0
            evidence = .corroboratedLoss
            began = weakSince ?? now
        } else { cancel(); return nil }
        let age = max(0, now - began)
        // Require real unrelated scanner traffic after both last near packets
        // AND during the confirmation interval; health cached before the
        // shared gap cannot qualify. The original adaptive soft deadlines and
        // continuous, input-free observations remain mandatory.
        let eligible = age >= requiredDelay && idle >= requiredDelay &&
            ambient > latestNear && ambient > began
        return .init(timing: .init(evidence: evidence, episodeAge: max(0, now - first),
                                   confirmedAge: age, requiredDelay: requiredDelay,
                                   requiredIdle: requiredDelay),
                     eligible: eligible)
    }
}

/// Strict two-device mode only: two independent weak buckets followed by
/// sustained silence, while the other trusted peer keeps producing new
/// receipts and the scanner is healthy. No unrelated third device is required.
/// Unlike a long bare radio gap, this includes measured attenuation.
private struct PresenceWeakGapDepartureGate {
    static let minimumGap: TimeInterval = 30
    private static let observationGap: TimeInterval = 4
    private static let priorNearLimit: TimeInterval = 60
    private static let peerFreshness: TimeInterval = 15

    private struct Witness {
        let id: UUID
        let packetCount: Int
        let lastPacket: TimeInterval
        var began: TimeInterval?
    }
    private var ids: Set<UUID> = []
    private var strongReceipts: [UUID: TimeInterval] = [:]
    private var witness: Witness?
    private var lastObservation: TimeInterval?

    mutating func cancel() { self = Self() }

    mutating func observe(_ telemetry: [PresenceTrustedDeviceTelemetry], now: TimeInterval,
                          idle: TimeInterval?, protection: TimeInterval)
        -> PresenceCorroboratedDepartureGate.Decision? {
        let currentIDs = Set(telemetry.map { $0.device.id })
        guard telemetry.count == 2, currentIDs.count == 2, now.isFinite,
              let idle, idle.isFinite, idle >= 0 else {
            cancel(); return nil
        }
        if currentIDs != ids || lastObservation.map({ now < $0 || now - $0 > Self.observationGap }) == true {
            cancel()
            ids = currentIDs
        }
        lastObservation = now
        func age(_ item: PresenceTrustedDeviceTelemetry) -> TimeInterval? {
            guard let age = item.ageSeconds, age.isFinite, age >= 0 else { return nil }
            return age
        }
        func strong(_ item: PresenceTrustedDeviceTelemetry) -> Bool {
            item.state == .near && item.evidence == .near && item.strongNearPacket &&
                age(item).map { $0 <= Self.peerFreshness } == true
        }
        // Re-arm only on positive near readings for BOTH peers. A stale
        // hysteretic label, weak reappearance or manual activity is not enough.
        if telemetry.allSatisfy(strong) {
            witness = nil
            for item in telemetry { strongReceipts[item.device.id] = now - (age(item) ?? 0) }
            return nil
        }
        guard strongReceipts.count == 2,
              let weak = telemetry.first(where: { $0.weakGapCandidate }),
              let peer = telemetry.first(where: { $0.device.id != weak.device.id }),
              !peer.weakGapCandidate, strong(peer),
              let weakAge = age(weak), let peerAge = age(peer) else {
            if witness != nil { cancel() }
            return nil
        }
        let packet = now - weakAge
        if let previous = witness {
            guard previous.id == weak.device.id, previous.packetCount == weak.validPacketCount,
                  abs(previous.lastPacket - packet) < 0.01 else { cancel(); return nil }
        } else {
            guard weakAge <= Self.observationGap,
                  let prior = strongReceipts[weak.device.id], packet >= prior,
                  packet - prior <= Self.priorNearLimit else { return nil }
            witness = .init(id: weak.device.id, packetCount: weak.validPacketCount, lastPacket: packet)
        }
        // An input event after the last weak packet vetoes this entire episode;
        // a later reading pause cannot simply restart it.
        guard now - idle <= packet + 0.5 else { cancel(); return nil }
        guard weakAge >= Self.minimumGap,
              weak.evidence == .signalGap || weak.evidence == .lossConfirmed else { return nil }
        if witness?.began == nil { witness?.began = now }
        guard let began = witness?.began else { return nil }
        let delay = TimeInterval(PresenceDepartureProtection.normalized(protection))
        let elapsed = max(0, now - began)
        return .init(timing: .init(evidence: .singleWeakGap, episodeAge: weakAge,
                                   confirmedAge: elapsed, requiredDelay: delay, requiredIdle: delay),
                     eligible: elapsed >= delay && idle >= delay &&
                        now - peerAge > began)
    }
}

/// An independent action gate. No BLE label alone is sufficient to lock the Mac.
/// A canceled/attempted departure cannot re-lock after manual unlock until a
/// new confirmed near episode. Gate decisions use aggregate HID idle seconds only.
struct PresenceAutoLockGate {
    enum EvidenceKind: String, Equatable {
        case measured, mixed, loss, corroboratedLoss, dualSignalGap, singleWeakGap
        var isDualCorroboration: Bool { self == .corroboratedLoss || self == .dualSignalGap }
        var isAcceleratedRadioEvidence: Bool { isDualCorroboration || self == .singleWeakGap }
    }
    struct Timing: Equatable {
        let evidence: EvidenceKind
        let episodeAge: TimeInterval
        let confirmedAge: TimeInterval
        let requiredDelay: TimeInterval
        let requiredIdle: TimeInterval
    }
    // Ambiguous radio evidence never inherits the short user-facing delay.
    static let mixedDelaySeconds: TimeInterval = 30
    static let mixedIdleSeconds: TimeInterval = 60
    static let lostDelaySeconds: TimeInterval = 30
    static let lostIdleSeconds: TimeInterval = 90
    private var armed = false
    private var attempted = false
    private var activityVetoed = false
    private var awaySince: TimeInterval?
    private var evidenceSince: TimeInterval?
    private var lastEvidence: EvidenceKind?
    private var evidenceDeviceIDs: Set<UUID> = []
    private var nearSinceVeto: Set<UUID> = []
    private var lastMode: PresenceDeviceMatchMode?
    private var corroboration = PresenceCorroboratedDepartureGate()
    private var weakGap = PresenceWeakGapDepartureGate()
    private(set) var timing: Timing?

    mutating func reset() { self = Self() }
    mutating func markAttempted() { attempted = true; weakGap.cancel() }
    private mutating func clearEpisode() { awaySince = nil; evidenceSince = nil; lastEvidence = nil; evidenceDeviceIDs.removeAll() }

    mutating func evaluate(state: PresenceState, telemetry: [PresenceTrustedDeviceTelemetry],
                           now: TimeInterval, hidIdle: TimeInterval?, scanHealthy: Bool,
                           screenLocked: Bool, enabled: Bool,
                           protectionSeconds: TimeInterval = TimeInterval(PresenceDepartureProtection.recommendedSeconds),
                           matchMode: PresenceDeviceMatchMode = .anyTrustedNear,
                           otherAdvertisementTime: TimeInterval? = nil) -> PresenceLockStatus {
        timing = nil
        guard enabled else { reset(); return .disabled }
        guard scanHealthy else { reset(); return .unavailable }
        if let lastMode, lastMode != matchMode { reset() }
        lastMode = matchMode
        // Re-evaluate the actual device evidence using the same rule as the
        // estimator. A mismatched aggregate cannot authorize a system lock.
        let aggregate = matchMode.aggregate(telemetry)
        let nearIDs = Set(telemetry.filter { $0.state == .near && $0.evidence == .near }.map { $0.device.id })
        let singleGap: PresenceCorroboratedDepartureGate.Decision?
        if matchMode == .allTrustedNear && !screenLocked && !attempted && !activityVetoed && state == aggregate {
            singleGap = weakGap.observe(telemetry, now: now, idle: hidIdle,
                                        protection: protectionSeconds)
        } else { weakGap.cancel(); singleGap = nil }
        if state == .near && aggregate == .near {
            armed = true; attempted = false; activityVetoed = false; nearSinceVeto.removeAll(); clearEpisode()
            if matchMode == .allTrustedNear && !screenLocked && telemetry.count == 2 {
                corroboration.arm(ids: nearIDs)
            } else { corroboration.cancel() }
            return .present
        }
        if screenLocked { clearEpisode(); corroboration.cancel(); return .screenLocked }
        if matchMode == .anyTrustedNear && aggregate == .near {
            armed = true; attempted = false; activityVetoed = false; nearSinceVeto.removeAll(); clearEpisode()
            return .deviceConflict
        }
        guard armed else { return .notArmed }
        guard !attempted else { return .alreadyAttempted }
        let confirmed = telemetry.filter(\.confirmedAway)
        let measured = confirmed.filter { $0.evidence == .weakConfirmed }
        if state == aggregate, state != .near, measured.isEmpty, let singleGap {
            timing = singleGap.timing
            return singleGap.eligible ? .eligible : .confirming
        }
        if activityVetoed {
            // In strict mode a previously nearby second device may genuinely
            // depart later while the original canceled device stays distant.
            // Only a new measured departure of a positively observed device
            // re-arms; a radio gap or a longer reading pause alone cannot.
            nearSinceVeto.formUnion(nearIDs)
            if matchMode == .allTrustedNear &&
                !nearSinceVeto.isDisjoint(with: measured.map { $0.device.id }) {
                activityVetoed = false; nearSinceVeto.removeAll(); clearEpisode()
            }
        }
        let corroborated: PresenceCorroboratedDepartureGate.Decision?
        if matchMode == .allTrustedNear && !activityVetoed {
            corroborated = corroboration.observe(telemetry: telemetry, now: now, hidIdle: hidIdle,
                                                otherAdvertisementTime: otherAdvertisementTime,
                                                protectionSeconds: protectionSeconds)
        } else {
            corroboration.cancel()
            corroborated = nil
        }
        // The estimator's raw aggregate intentionally stays unknown before a
        // hard timeout. Only this independent joint gate may authorize during
        // that uncertain interval; never relabel it as measured departure, and
        // never accelerate an ordinary one-peer loss/mixed state.
        if state == aggregate, state != .near, measured.isEmpty, !activityVetoed,
           let corroborated, corroborated.eligible {
            timing = corroborated.timing
            return .eligible
        }
        guard state == .away && aggregate == .away else {
            clearEpisode()
            if state == aggregate, !activityVetoed, let corroborated {
                timing = corroborated.timing
                return .confirming
            }
            return .uncertain
        }
        guard !activityVetoed else { return .activityVeto }
        let evidence: EvidenceKind
        let witnesses: Set<UUID>
        if matchMode == .allTrustedNear && !measured.isEmpty {
            // Any independently confirmed weak measurement satisfies strict
            // departure; nearby/unknown peers do not impose a hidden 60s floor.
            evidence = .measured
            witnesses = Set(measured.map { $0.device.id })
        } else {
            evidence = measured.isEmpty ? .loss : confirmed.count == measured.count ? .measured : .mixed
            witnesses = Set(confirmed.map { $0.device.id })
        }
        if awaySince == nil { awaySince = now }
        // Require a continuously qualifying witness. Disjoint devices or a
        // different evidence class cannot borrow an earlier countdown.
        let continuousWitnesses = evidenceDeviceIDs.intersection(witnesses)
        if lastEvidence != evidence || evidenceSince == nil || continuousWitnesses.isEmpty {
            lastEvidence = evidence; evidenceSince = now; evidenceDeviceIDs = witnesses
        } else {
            evidenceDeviceIDs = continuousWitnesses
        }
        let protection = TimeInterval(PresenceDepartureProtection.normalized(protectionSeconds))
        let delay: TimeInterval
        let requiredIdle: TimeInterval
        switch evidence {
        case .measured: delay = protection; requiredIdle = protection
        case .mixed: delay = max(Self.mixedDelaySeconds, protection); requiredIdle = Self.mixedIdleSeconds
        case .loss: delay = max(Self.lostDelaySeconds, protection); requiredIdle = Self.lostIdleSeconds
        case .corroboratedLoss, .dualSignalGap, .singleWeakGap: delay = protection; requiredIdle = protection // handled independently above
        }
        timing = Timing(evidence: evidence, episodeAge: max(0, now - (awaySince ?? now)),
                        confirmedAge: max(0, now - (evidenceSince ?? now)), requiredDelay: delay, requiredIdle: requiredIdle)
        guard let hidIdle, hidIdle.isFinite, hidIdle >= 0 else { return .activityUnavailable }
        // Input occurring AFTER the alleged departure is affirmative presence
        // evidence. It cancels the whole episode, including a future mode change.
        if now - hidIdle > (awaySince ?? now) + 0.5 {
            activityVetoed = true
            corroboration.cancel()
            nearSinceVeto = nearIDs
            return .activityVeto
        }
        // "Recent activity" specifically refers to the selected 5/10/15s
        // interval, not to a hidden 60/90s radio-loss safety floor.
        guard hidIdle >= protection else { return .activeUser }
        guard hidIdle >= requiredIdle else { return .extendedProtection }
        guard now - (evidenceSince ?? now) >= delay else { return evidence == .measured ? .confirming : .extendedProtection }
        return .eligible
    }
}

/// Which registered devices have actually been confirmed near during this
/// unlocked session. Physical proximity (all registered devices) remains
/// independent of the action gate (only devices in the session's baseline).
struct PresenceLockSession: Equatable {
    struct Progress: Equatable {
        let confirmationRemaining: Int
        let idleRemaining: Int?
    }
    var monitoredDeviceIDs: Set<UUID> = []
    var state: PresenceState = .unknown
    var progress: Progress? = nil
}

/// Session-level arming, above the existing measured/loss protection rules.
/// An absent registered device is never itself a new departure. It joins
/// automatically after independent fresh near receipts. A successful OS
/// unlock or HID cancellation consumes the old departure and starts a new
/// baseline, even when neither device has returned (e.g. delegated access).
struct PresenceSessionAutoLockGate {
    private var gate = PresenceAutoLockGate()
    private var epoch: TimeInterval?
    private var registeredIDs: Set<UUID>?
    private var previousMode: PresenceDeviceMatchMode?
    private var candidateReceipts: [UUID: TimeInterval] = [:]
    private var cancelledByActivity = false
    private(set) var session = PresenceLockSession()
    var timing: PresenceAutoLockGate.Timing? { gate.timing }

    mutating func reset(at now: TimeInterval) {
        self = Self()
        if now.isFinite { epoch = now }
    }

    mutating func markAttempted() { gate.markAttempted() }

    mutating func evaluate(state: PresenceState, telemetry: [PresenceTrustedDeviceTelemetry],
                           now: TimeInterval, hidIdle: TimeInterval?, scanHealthy: Bool,
                           screenLocked: Bool, enabled: Bool,
                           protectionSeconds: TimeInterval = TimeInterval(PresenceDepartureProtection.recommendedSeconds),
                           matchMode: PresenceDeviceMatchMode = .anyTrustedNear,
                           otherAdvertisementTime: TimeInterval? = nil) -> PresenceLockStatus {
        guard enabled else { reset(at: now); return .disabled }
        guard now.isFinite, scanHealthy else { reset(at: now); return .unavailable }
        // Never enroll a device while the screen is locked. A later OS
        // unlock starts a fresh epoch; old packets cannot be reused.
        guard !screenLocked else { reset(at: now); return .screenLocked }

        session.progress = nil
        let ids = Set(telemetry.map { $0.device.id })
        guard !ids.isEmpty, ids.count == telemetry.count else {
            reset(at: now); return .notArmed
        }
        if (registeredIDs != nil && registeredIDs != ids) ||
            (previousMode != nil && previousMode != matchMode) ||
            (epoch.map { now < $0 } == true) {
            reset(at: now)
        }
        registeredIDs = ids
        previousMode = matchMode
        if epoch == nil { epoch = now }
        guard let epoch else { return .notArmed }

        // The estimator's aggregate is an independent input invariant. Never
        // use a contradictory snapshot to make a session departure eligible.
        guard state == matchMode.aggregate(telemetry) else {
            reset(at: now); return .uncertain
        }

        for item in telemetry where !session.monitoredDeviceIDs.contains(item.device.id) {
            let id = item.device.id
            let freshness = max(2.5, min(8.0, (item.intervalP90 ?? 0) * 2.5))
            let continuity = max(freshness, min(60, item.softLossSeconds))
            guard item.state == .near, item.evidence == .near,
                  let age = item.ageSeconds, age.isFinite, age >= 0, age < continuity else {
                candidateReceipts.removeValue(forKey: id); continue
            }
            let receipt = now - age
            guard receipt > epoch else { candidateReceipts.removeValue(forKey: id); continue }
            if let candidate = candidateReceipts[id], now - candidate > continuity {
                candidateReceipts.removeValue(forKey: id)
            }
            // A wearable may advertise only every tens of seconds. Keep the
            // first receipt across its learned normal cadence, but never
            // count a stale snapshot or a contradictory new packet as near.
            guard age <= freshness else { continue }
            guard item.strongNearPacket else {
                if let candidate = candidateReceipts[id], receipt - candidate >= 0.40 - 0.001 {
                    candidateReceipts.removeValue(forKey: id)
                }
                continue
            }
            if let candidate = candidateReceipts[id] {
                let delta = receipt - candidate
                if delta < -0.01 || delta > continuity {
                    candidateReceipts[id] = receipt
                } else if delta >= 0.40 - 0.001 {
                    session.monitoredDeviceIDs.insert(id)
                    candidateReceipts.removeValue(forKey: id)
                }
            } else {
                candidateReceipts[id] = receipt
            }
        }

        let monitored = telemetry.filter { session.monitoredDeviceIDs.contains($0.device.id) }
        session.state = matchMode.aggregate(monitored)
        guard !monitored.isEmpty else {
            return cancelledByActivity ? .activityVeto : .notArmed
        }
        cancelledByActivity = false

        // Any-device mode retains its hard veto for a nearby registered peer,
        // even during the two-receipt enrollment window. Never lock merely
        // because the returning peer hasn't been added to the session yet.
        if matchMode == .anyTrustedNear, state == .near, session.state != .near {
            // Consume the old departure instead of letting one transient
            // returning receipt restart a lock against the already-absent
            // monitored peer. The returning peer must establish a new baseline.
            reset(at: now)
            session.state = .near
            return .deviceConflict
        }

        // Unlock/reset is affirmative permission to use the Mac. Do not
        // borrow idle seconds from the previous locked session.
        let sessionIdle = hidIdle.map { $0.isFinite && $0 >= 0 ? min($0, max(0, now - epoch)) : $0 }
        let status = gate.evaluate(state: session.state, telemetry: monitored, now: now,
                                   hidIdle: sessionIdle, scanHealthy: true, screenLocked: false,
                                   enabled: true, protectionSeconds: protectionSeconds,
                                   matchMode: matchMode, otherAdvertisementTime: otherAdvertisementTime)
        if let timing = gate.timing {
            let confirmation = Int(ceil(max(0, timing.requiredDelay - timing.confirmedAge)))
            let idleRemaining = sessionIdle.flatMap { idle in
                idle.isFinite && idle >= 0 ? Int(ceil(max(0, timing.requiredIdle - idle))) : nil
            }
            session.progress = .init(confirmationRemaining: confirmation, idleRemaining: idleRemaining)
        }
        if status == .activityVeto {
            // Input after departure consumes that episode. Rebuild using
            // new independent nearby receipts, not the distant device's
            // continued weak signal. Other present peers can rejoin promptly.
            reset(at: now)
            cancelledByActivity = true
        }
        return status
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
    var autoLockAuthorized = false
    var autoLockEvidence: PresenceAutoLockGate.EvidenceKind? = nil
    var confirmedDepartureForWakeGuard = false
    var autoLockState: PresenceState? = nil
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

        // Clear the manual-wake guard only on a confirmed departure. The
        // independent lock gate can authorize on a later tick after HID idle,
        // never merely from a near/away transition.
        if input.currentState == .away {
            if input.isManualLockGuarded && input.confirmedDepartureForWakeGuard && input.previousState != .away {
                clearManualGuard = true
            }
        }
        // An explicit independent accelerated gate may authorize while BLE state
        // remains unknown. The wake/manual-guard transition above remains
        // unchanged and an unknown state alone can never authorize a lock.
        let lockState = input.autoLockState ?? input.currentState
        let corroboratedAuthorization = lockState == .unknown &&
            input.config.matchMode == .allTrustedNear && input.autoLockEvidence?.isAcceleratedRadioEvidence == true
        if (lockState == .away || corroboratedAuthorization) && input.autoLockAuthorized &&
            input.config.lockOnAwayEnabled && !input.isScreenLocked {
            actions.append(.lockScreen(pauseMedia: input.config.pauseMediaOnAway))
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
