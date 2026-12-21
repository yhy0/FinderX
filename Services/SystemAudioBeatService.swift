import AppKit
import AudioToolbox
import CoreAudio
import Foundation

// MARK: - System Audio Beat Snapshot & Status

enum AudioBeatStatus: Equatable, Sendable {
    case idle
    case running
    case permissionRequired
    case unsupportedOS
    case failed(String)
}

struct AudioBeatSnapshot: Sendable {
    let isActive: Bool
    /// Normalized overall loudness (0.0 ... 1.0)
    let level: Double
    /// Normalized low-frequency (kick/bass, <180 Hz) energy (0.0 ... 1.0)
    let bassLevel: Double
    /// Normalized mid-frequency (vocals/melody, 180...1800 Hz) energy (0.0 ... 1.0)
    let midLevel: Double
    /// Normalized high-frequency (treble/sparkle, >1800 Hz) energy (0.0 ... 1.0)
    let trebleLevel: Double
    /// Normalized melodic contour / upward spectral lift (0.0 ... 1.0)
    let melodyLift: Double
    /// Estimated live tempo in beats per minute (0 when indeterminate, else 60...190)
    let bpm: Double
    /// Real-time musical mood classification with hysteresis
    let mood: AudioMusicMood
    /// Decaying beat impulse (0.0 ... 1.0), spikes on detected rhythm hits
    let beatPulse: Double
    /// Monotonically increasing count of detected beats in this session
    let beatCount: UInt64
    /// Monotonically increasing musical phrase counter (advances every 8 beats or on strong drops)
    let phraseCount: UInt64
    let status: AudioBeatStatus

    init(
        isActive: Bool,
        level: Double,
        bassLevel: Double,
        midLevel: Double = 0,
        trebleLevel: Double = 0,
        melodyLift: Double = 0,
        bpm: Double = 0,
        mood: AudioMusicMood = .calm,
        beatPulse: Double,
        beatCount: UInt64,
        phraseCount: UInt64 = 0,
        status: AudioBeatStatus
    ) {
        self.isActive = isActive
        self.level = level
        self.bassLevel = bassLevel
        self.midLevel = midLevel
        self.trebleLevel = trebleLevel
        self.melodyLift = melodyLift
        self.bpm = bpm
        self.mood = mood
        self.beatPulse = beatPulse
        self.beatCount = beatCount
        self.phraseCount = phraseCount
        self.status = status
    }

    static let silent = AudioBeatSnapshot(
        isActive: false,
        level: 0,
        bassLevel: 0,
        midLevel: 0,
        trebleLevel: 0,
        melodyLift: 0,
        bpm: 0,
        mood: .calm,
        beatPulse: 0,
        beatCount: 0,
        phraseCount: 0,
        status: .idle
    )
}

// MARK: - Lightweight Real-Time 3-Band Rhythm & Melody Analyzer (Pure In-Memory, Zero Recording, Zero Heap Alloc)

private final class AudioBeatAnalyzer: @unchecked Sendable {
    private var sampleRate: Double = 48_000.0
    private var lp180State: Float = 0
    private var lp1800State: Float = 0

    private var avgBassEnergy: Double = 0.012
    private var avgMidEnergy: Double = 0.010
    private var avgLevel: Double = 0.012
    private var prevMelodicRms: Double = 0

    private var smoothedLevel: Double = 0
    private var smoothedBass: Double = 0
    private var smoothedMid: Double = 0
    private var smoothedTreble: Double = 0
    private var smoothedMelodyLift: Double = 0

    private var beatPulse: Double = 0
    private var beatCount: UInt64 = 0
    private var phraseCount: UInt64 = 0
    private var lastBeatTime: TimeInterval = 0
    private var lastSoundTime: TimeInterval = 0
    private var lastEmitTime: TimeInterval = 0
    private var wasActiveOnLastEmit: Bool = false

    // Fixed 8-slot IBI ring buffer (zero heap allocation on audio IOProc queue)
    private var ibi0: Double = 0, ibi1: Double = 0, ibi2: Double = 0, ibi3: Double = 0
    private var ibi4: Double = 0, ibi5: Double = 0, ibi6: Double = 0, ibi7: Double = 0
    private var ibiWriteIdx: Int = 0
    private var ibiCount: Int = 0
    private var smoothedBpm: Double = 0

    // Mood state with hysteresis
    private var currentMood: AudioMusicMood = .calm
    private var lastMoodChangeTime: TimeInterval = 0

    func configure(sampleRate: Double) {
        if sampleRate >= 8_000 && sampleRate <= 384_000 {
            self.sampleRate = sampleRate
        }
    }

    func reset() {
        lp180State = 0
        lp1800State = 0
        avgBassEnergy = 0.012
        avgMidEnergy = 0.010
        avgLevel = 0.012
        prevMelodicRms = 0
        smoothedLevel = 0
        smoothedBass = 0
        smoothedMid = 0
        smoothedTreble = 0
        smoothedMelodyLift = 0
        beatPulse = 0
        beatCount = 0
        phraseCount = 0
        lastBeatTime = 0
        lastSoundTime = 0
        lastEmitTime = 0
        wasActiveOnLastEmit = false
        ibi0 = 0; ibi1 = 0; ibi2 = 0; ibi3 = 0
        ibi4 = 0; ibi5 = 0; ibi6 = 0; ibi7 = 0
        ibiWriteIdx = 0
        ibiCount = 0
        smoothedBpm = 0
        currentMood = .calm
        lastMoodChangeTime = 0
    }

    private func pushIBI(_ interval: Double) {
        switch ibiWriteIdx {
        case 0: ibi0 = interval
        case 1: ibi1 = interval
        case 2: ibi2 = interval
        case 3: ibi3 = interval
        case 4: ibi4 = interval
        case 5: ibi5 = interval
        case 6: ibi6 = interval
        default: ibi7 = interval
        }
        ibiWriteIdx = (ibiWriteIdx + 1) & 7
        if ibiCount < 8 { ibiCount += 1 }
    }

    private func estimateBpm() -> Double {
        guard ibiCount >= 3 else { return smoothedBpm }
        var sum: Double = 0
        var minV: Double = 10.0
        var maxV: Double = 0.0
        for i in 0..<ibiCount {
            let v: Double
            switch i {
            case 0: v = ibi0
            case 1: v = ibi1
            case 2: v = ibi2
            case 3: v = ibi3
            case 4: v = ibi4
            case 5: v = ibi5
            case 6: v = ibi6
            default: v = ibi7
            }
            sum += v
            if v < minV { minV = v }
            if v > maxV { maxV = v }
        }
        // Trimmed mean (drop highest & lowest outlier once >= 5 samples)
        let avgIbi: Double = (ibiCount >= 5)
            ? (sum - minV - maxV) / Double(ibiCount - 2)
            : sum / Double(ibiCount)
        guard avgIbi > 0.24 else { return smoothedBpm }
        var rawBpm = 60.0 / avgIbi
        while rawBpm < 68.0 { rawBpm *= 2.0 }
        while rawBpm > 188.0 { rawBpm *= 0.5 }
        let clamped = min(190.0, max(60.0, rawBpm))
        return smoothedBpm == 0 ? clamped : (smoothedBpm * 0.72 + clamped * 0.28)
    }

    /// Processes a Core Audio input buffer list in-place (zero heap allocations) and returns a throttled snapshot (~20 Hz).
    func process(bufferList: UnsafePointer<AudioBufferList>, now: TimeInterval) -> AudioBeatSnapshot? {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        var sumSq: Double = 0
        var bassSumSq: Double = 0
        var midSumSq: Double = 0
        var trebleSumSq: Double = 0
        var sampleCount: Int = 0
        var lp180 = lp180State
        var lp1800 = lp1800State

        for buf in abl {
            guard let raw = buf.mData, buf.mDataByteSize >= MemoryLayout<Float>.size else { continue }
            let count = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let channels = max(1, Int(buf.mNumberChannels))
            let frames = count / channels
            guard frames > 0 else { continue }
            let ptr = raw.assumingMemoryBound(to: Float.self)

            // Downsample stride for ultra-low CPU (< 0.12%) while preserving 3-band envelope accuracy
            let step = frames > 512 ? 2 : 1
            let effectiveRate = sampleRate / Double(step)
            let dt = 1.0 / max(1_000.0, effectiveRate)
            let rc180 = 1.0 / (2.0 * Double.pi * 180.0)
            let rc1800 = 1.0 / (2.0 * Double.pi * 1800.0)
            let a180 = Float(min(0.85, max(0.005, dt / (rc180 + dt))))
            let a1800 = Float(min(0.92, max(0.02, dt / (rc1800 + dt))))

            var f = 0
            while f < frames {
                var mono: Float = 0
                let base = f * channels
                for c in 0..<channels {
                    mono += ptr[base + c]
                }
                mono /= Float(channels)
                let d = Double(mono)
                sumSq += d * d

                lp180 += a180 * (mono - lp180)
                lp1800 += a1800 * (mono - lp1800)

                let bass = Double(lp180)
                let mid = Double(lp1800 - lp180)
                let high = Double(mono - lp1800)

                bassSumSq += bass * bass
                midSumSq += mid * mid
                trebleSumSq += high * high

                sampleCount += 1
                f += step
            }
        }
        lp180State = lp180
        lp1800State = lp1800

        guard sampleCount > 0 else { return nil }
        let invN = 1.0 / Double(sampleCount)
        let rms = sqrt(sumSq * invN)
        let bassRms = sqrt(bassSumSq * invN)
        let midRms = sqrt(midSumSq * invN)
        let trebleRms = sqrt(trebleSumSq * invN)

        // Noise floor gate: ignore silence / idle DAC noise
        let soundDetected = rms > 0.0045
        if soundDetected {
            lastSoundTime = now
        }
        let isActive = (now - lastSoundTime) < 2.4

        // Reset tempo buffer after prolonged silence so the next song locks cleanly
        if !isActive {
            ibiCount = 0
            ibiWriteIdx = 0
            smoothedBpm = 0
        }

        // Adaptive moving averages so both quiet acoustic tracks and loud EDM hit beats accurately
        avgLevel = avgLevel * 0.965 + max(rms, 0.004) * 0.035
        avgBassEnergy = avgBassEnergy * 0.94 + max(bassRms, 0.004) * 0.06
        avgMidEnergy = avgMidEnergy * 0.945 + max(midRms, 0.0035) * 0.055

        // Normalize into perceptual 0...1 range
        let normLevel = min(1.0, max(0.0, pow(rms * 5.2, 0.72)))
        let normBass = min(1.0, max(0.0, pow(bassRms * 6.8, 0.75)))
        let normMid = min(1.0, max(0.0, pow(midRms * 7.8, 0.75)))
        let normTreble = min(1.0, max(0.0, pow(trebleRms * 10.5, 0.78)))

        smoothedLevel = smoothedLevel * 0.65 + normLevel * 0.35
        smoothedBass = smoothedBass * 0.60 + normBass * 0.40
        smoothedMid = smoothedMid * 0.62 + normMid * 0.38
        smoothedTreble = smoothedTreble * 0.58 + normTreble * 0.42

        // Melodic contour / upward spectral lift (bright vocals, piano, guitar & synth leads)
        let melodicRms = midRms + trebleRms * 1.35
        let positiveFlux = max(0.0, melodicRms - prevMelodicRms)
        prevMelodicRms = prevMelodicRms * 0.72 + melodicRms * 0.28
        let fluxBoost = min(1.0, positiveFlux * 24.0)
        let brightness = min(1.0, smoothedMid * 0.48 + smoothedTreble * 0.72)
        let rawMelodyLift = min(1.0, brightness * 0.70 + fluxBoost * 0.48)
        smoothedMelodyLift = smoothedMelodyLift * 0.68 + rawMelodyLift * 0.32

        // Exponential decay on beat pulse
        beatPulse *= 0.80
        if beatPulse < 0.02 { beatPulse = 0 }

        // Beat onset detection (minimum 0.21s refractory period -> up to ~285 BPM)
        if soundDetected && (now - lastBeatTime) >= 0.21 {
            let bassSpike = bassRms > max(0.011, avgBassEnergy * 1.34)
            let broadSpike = rms > max(0.016, avgLevel * 1.46)
            let melodicSpike = midRms > max(0.012, avgMidEnergy * 1.48) && trebleRms > 0.005
            if bassSpike || broadSpike || melodicSpike {
                let ratio: Double
                if bassSpike {
                    ratio = bassRms / max(avgBassEnergy, 0.008)
                } else if broadSpike {
                    ratio = rms / max(avgLevel, 0.008)
                } else {
                    ratio = midRms / max(avgMidEnergy, 0.008)
                }
                let intensity = min(1.0, max(0.40, (ratio - 1.12) * 0.85))
                beatPulse = max(beatPulse, intensity)

                let ibi = now - lastBeatTime
                if lastBeatTime > 0 && ibi >= 0.26 && ibi <= 1.05 {
                    pushIBI(ibi)
                    smoothedBpm = estimateBpm()
                }

                beatCount &+= 1
                if beatCount % 8 == 0 {
                    phraseCount &+= 1
                }
                lastBeatTime = now
            }
        }

        // Real-time musical mood classification with hysteresis (instant jump on intense drops)
        if isActive {
            let candidateMood: AudioMusicMood
            if (smoothedBass > 0.52 && smoothedLevel > 0.48) || (smoothedBpm >= 126 && smoothedLevel > 0.44) {
                candidateMood = .intense
            } else if (smoothedMid + smoothedTreble) > (smoothedBass * 1.42 + 0.14)
                && smoothedBass < 0.35
                && (smoothedBpm == 0 || smoothedBpm < 112) {
                candidateMood = .ethereal
            } else if (smoothedTreble > 0.36 || smoothedMelodyLift > 0.54)
                && (smoothedBpm >= 102 || smoothedLevel > 0.34) {
                candidateMood = .bright
            } else if smoothedBass > 0.28 || beatPulse > 0.30 || smoothedBpm >= 86 {
                candidateMood = .groove
            } else {
                candidateMood = .calm
            }

            if candidateMood != currentMood {
                let isStrongDrop = (candidateMood == .intense && (now - lastMoodChangeTime) >= 0.9)
                if isStrongDrop || (now - lastMoodChangeTime) >= 2.2 {
                    currentMood = candidateMood
                    lastMoodChangeTime = now
                    phraseCount &+= 1
                }
            }
        } else {
            currentMood = .calm
        }

        // Suppress continuous MainActor wakeups during silence: emit once on active -> silent transition, then stay quiet.
        if !isActive && !wasActiveOnLastEmit {
            return nil
        }

        // Throttle active MainActor emissions to ~20 Hz (every 50ms)
        guard (now - lastEmitTime) >= 0.048 else { return nil }
        lastEmitTime = now
        wasActiveOnLastEmit = isActive

        return AudioBeatSnapshot(
            isActive: isActive,
            level: isActive ? smoothedLevel : 0,
            bassLevel: isActive ? smoothedBass : 0,
            midLevel: isActive ? smoothedMid : 0,
            trebleLevel: isActive ? smoothedTreble : 0,
            melodyLift: isActive ? smoothedMelodyLift : 0,
            bpm: isActive ? smoothedBpm : 0,
            mood: isActive ? currentMood : .calm,
            beatPulse: isActive ? beatPulse : 0,
            beatCount: beatCount,
            phraseCount: phraseCount,
            status: .running
        )
    }
}

// MARK: - Core Audio Process Tap Backend (macOS 14.2+, Zero Virtual Audio Drivers)

@available(macOS 14.2, *)
private final class CoreAudioProcessTapCapture: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.local.FinderX.audioBeatTap", qos: .utility)
    private let analyzer = AudioBeatAnalyzer()
    private var tapID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var isRunning = false
    private let onSnapshot: @Sendable (AudioBeatSnapshot) -> Void

    init(onSnapshot: @escaping @Sendable (AudioBeatSnapshot) -> Void) {
        self.onSnapshot = onSnapshot
    }

    deinit {
        stop()
    }

    func start() -> AudioBeatStatus {
        stop()
        analyzer.reset()

        let tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        tapDesc.name = "FinderX Pet Rhythm Tap"
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .unmuted

        var createdTapID = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(tapDesc, &createdTapID)
        guard tapStatus == noErr, createdTapID != AudioObjectID(kAudioObjectUnknown) else {
            DebugLog.info("AudioBeat", "AudioHardwareCreateProcessTap failed: OSStatus=\(tapStatus)")
            return .permissionRequired
        }
        tapID = createdTapID

        // Fetch tap UID string
        var uidAddress = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var unmanagedUID: Unmanaged<CFString>?
        let uidStatus = AudioObjectGetPropertyData(tapID, &uidAddress, 0, nil, &uidSize, &unmanagedUID)
        guard uidStatus == noErr, let tapUID = unmanagedUID?.takeRetainedValue() as String? else {
            DebugLog.info("AudioBeat", "Failed to read tap UID: OSStatus=\(uidStatus)")
            stop()
            return .failed("Tap UID unavailable (\(uidStatus))")
        }

        // Create a private, tap-only aggregate device (no virtual driver needed)
        let aggUID = "com.local.FinderX.petRhythmAgg.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "FinderX Pet Rhythm Device",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: tapUID,
                    kAudioSubTapDriftCompensationKey: true
                ]
            ]
        ]

        var createdAggID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &createdAggID)
        guard aggStatus == noErr, createdAggID != AudioObjectID(kAudioObjectUnknown) else {
            DebugLog.info("AudioBeat", "AudioHardwareCreateAggregateDevice failed: OSStatus=\(aggStatus)")
            stop()
            return .failed("Aggregate device error (\(aggStatus))")
        }
        aggregateDeviceID = createdAggID

        // Verify stream format is 32-bit float PCM and configure analyzer sample rate
        var formatAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamFormat,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var asbdSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        if AudioObjectGetPropertyData(aggregateDeviceID, &formatAddress, 0, nil, &asbdSize, &asbd) == noErr {
            let isFloat32PCM = asbd.mFormatID == kAudioFormatLinearPCM
                && (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
                && asbd.mBitsPerChannel == 32
            if !isFloat32PCM {
                DebugLog.info("AudioBeat", "Unsupported tap stream format: id=\(asbd.mFormatID) bits=\(asbd.mBitsPerChannel) flags=\(asbd.mFormatFlags)")
                stop()
                return .failed("Unsupported audio stream format")
            }
            analyzer.configure(sampleRate: asbd.mSampleRate)
        }

        // Register real-time IOProc block on the private queue
        let analyzerRef = analyzer
        let emit = onSnapshot
        var procID: AudioDeviceIOProcID?
        let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateDeviceID, queue) { _, inInputData, _, _, _ in
            let now = Date().timeIntervalSince1970
            if let snap = analyzerRef.process(bufferList: inInputData, now: now) {
                emit(snap)
            }
        }
        guard ioStatus == noErr, let validProcID = procID else {
            DebugLog.info("AudioBeat", "AudioDeviceCreateIOProcIDWithBlock failed: OSStatus=\(ioStatus)")
            stop()
            return .failed("Audio IOProc error (\(ioStatus))")
        }
        ioProcID = validProcID

        let startStatus = AudioDeviceStart(aggregateDeviceID, validProcID)
        guard startStatus == noErr else {
            DebugLog.info("AudioBeat", "AudioDeviceStart failed: OSStatus=\(startStatus)")
            stop()
            return .permissionRequired
        }

        isRunning = true
        DebugLog.info("AudioBeat", "Started Core Audio Process Tap successfully")
        return .running
    }

    func stop() {
        if isRunning, aggregateDeviceID != AudioObjectID(kAudioObjectUnknown), let proc = ioProcID {
            AudioDeviceStop(aggregateDeviceID, proc)
        }
        isRunning = false
        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown), let proc = ioProcID {
            AudioDeviceDestroyIOProcID(aggregateDeviceID, proc)
            ioProcID = nil
        }
        if aggregateDeviceID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyAggregateDevice(aggregateDeviceID)
            aggregateDeviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }
}

// MARK: - MainActor Shared Service

/// Streams live system-audio beat/loudness envelopes to desktop pets using Core Audio Process Tap (macOS 14.2+).
/// Runs purely in memory (zero audio recording or disk I/O) and tears down immediately when unsubscribed.
@MainActor
final class SystemAudioBeatService {
    static let shared = SystemAudioBeatService()

    static var isSupportedOnCurrentOS: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    private var subscribers: [UUID: (AudioBeatSnapshot) -> Void] = [:]
    private var captureHandle: AnyObject?
    private var isSystemAsleep = false
    private var isScreenAsleep = false
    private var isSessionLocked = false
    private var isSessionOrScreenPaused: Bool {
        isSystemAsleep || isScreenAsleep || isSessionLocked
    }
    private var workspaceTokens: [NSObjectProtocol] = []
    private(set) var latestSnapshot: AudioBeatSnapshot = .silent

    private init() {
        installWorkspaceObservers()
    }

    private func installWorkspaceObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        let pause: () -> Void = { [weak self] in
            guard let self else { return }
            if self.captureHandle != nil {
                self.stopCapture()
                for cb in self.subscribers.values {
                    cb(self.latestSnapshot)
                }
            }
        }
        let resumeIfActive: () -> Void = { [weak self] in
            guard let self, !self.isSessionOrScreenPaused else { return }
            if !self.subscribers.isEmpty && self.captureHandle == nil {
                self.startCapture()
            }
        }

        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSystemAsleep = true
                pause()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSystemAsleep = false
                resumeIfActive()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isScreenAsleep = true
                pause()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isScreenAsleep = false
                resumeIfActive()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.isSessionLocked = true
                pause()
            }
        })
        workspaceTokens.append(ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.isSystemAsleep = false
                self.isScreenAsleep = false
                self.isSessionLocked = false
                resumeIfActive()
            }
        })
    }

    @discardableResult
    func subscribe(_ handler: @escaping (AudioBeatSnapshot) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        if captureHandle == nil && !isSessionOrScreenPaused {
            startCapture()
        }
        handler(latestSnapshot)
        return id
    }

    func unsubscribe(_ id: UUID) {
        subscribers.removeValue(forKey: id)
        if subscribers.isEmpty {
            stopCapture()
        }
    }

    func openAudioCapturePermissionSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private func startCapture() {
        guard captureHandle == nil else { return }
        if #available(macOS 14.2, *) {
            let capture = CoreAudioProcessTapCapture { [weak self] snap in
                Task { @MainActor [weak self] in
                    guard let self, !self.subscribers.isEmpty else { return }
                    self.latestSnapshot = snap
                    for cb in self.subscribers.values {
                        cb(snap)
                    }
                }
            }
            let status = capture.start()
            if status == .running {
                captureHandle = capture
                latestSnapshot = AudioBeatSnapshot(
                    isActive: false,
                    level: 0,
                    bassLevel: 0,
                    beatPulse: 0,
                    beatCount: 0,
                    status: .running
                )
            } else {
                capture.stop()
                latestSnapshot = AudioBeatSnapshot(
                    isActive: false,
                    level: 0,
                    bassLevel: 0,
                    beatPulse: 0,
                    beatCount: 0,
                    status: status
                )
                for cb in subscribers.values {
                    cb(latestSnapshot)
                }
            }
        } else {
            latestSnapshot = AudioBeatSnapshot(
                isActive: false,
                level: 0,
                bassLevel: 0,
                beatPulse: 0,
                beatCount: 0,
                status: .unsupportedOS
            )
            for cb in subscribers.values {
                cb(latestSnapshot)
            }
        }
    }

    private func stopCapture() {
        if #available(macOS 14.2, *), let capture = captureHandle as? CoreAudioProcessTapCapture {
            capture.stop()
        }
        captureHandle = nil
        latestSnapshot = .silent
    }
}
