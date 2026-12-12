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
    /// Normalized low-frequency (kick/bass) energy (0.0 ... 1.0)
    let bassLevel: Double
    /// Decaying beat impulse (0.0 ... 1.0), spikes on detected rhythm hits
    let beatPulse: Double
    /// Monotonically increasing count of detected beats in this session
    let beatCount: UInt64
    let status: AudioBeatStatus

    static let silent = AudioBeatSnapshot(
        isActive: false,
        level: 0,
        bassLevel: 0,
        beatPulse: 0,
        beatCount: 0,
        status: .idle
    )
}

// MARK: - Lightweight Real-Time Beat Detector (Pure In-Memory, Zero Recording)

private final class AudioBeatAnalyzer: @unchecked Sendable {
    private var sampleRate: Double = 48_000.0
    private var lowPassState: Float = 0
    private var avgBassEnergy: Double = 0.012
    private var avgLevel: Double = 0.012
    private var smoothedLevel: Double = 0
    private var smoothedBass: Double = 0
    private var beatPulse: Double = 0
    private var beatCount: UInt64 = 0
    private var lastBeatTime: TimeInterval = 0
    private var lastSoundTime: TimeInterval = 0
    private var lastEmitTime: TimeInterval = 0
    private var wasActiveOnLastEmit: Bool = false

    func configure(sampleRate: Double) {
        if sampleRate >= 8_000 && sampleRate <= 384_000 {
            self.sampleRate = sampleRate
        }
    }

    func reset() {
        lowPassState = 0
        avgBassEnergy = 0.012
        avgLevel = 0.012
        smoothedLevel = 0
        smoothedBass = 0
        beatPulse = 0
        beatCount = 0
        lastBeatTime = 0
        lastSoundTime = 0
        lastEmitTime = 0
        wasActiveOnLastEmit = false
    }

    /// Processes a Core Audio input buffer list in-place (zero heap allocations) and returns a throttled snapshot (~20 Hz).
    func process(bufferList: UnsafePointer<AudioBufferList>, now: TimeInterval) -> AudioBeatSnapshot? {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: bufferList))
        var sumSq: Double = 0
        var bassSumSq: Double = 0
        var sampleCount: Int = 0
        var lp = lowPassState

        for buf in abl {
            guard let raw = buf.mData, buf.mDataByteSize >= MemoryLayout<Float>.size else { continue }
            let count = Int(buf.mDataByteSize) / MemoryLayout<Float>.size
            let channels = max(1, Int(buf.mNumberChannels))
            let frames = count / channels
            guard frames > 0 else { continue }
            let ptr = raw.assumingMemoryBound(to: Float.self)

            // Downsample stride for ultra-low CPU (< 0.1%) while preserving beat envelope accuracy
            let step = frames > 512 ? 2 : 1
            // First-order IIR low-pass (~180 Hz cutoff) adapted to actual stream sample rate and stride
            let effectiveRate = sampleRate / Double(step)
            let rc = 1.0 / (2.0 * Double.pi * 180.0)
            let dt = 1.0 / max(1_000.0, effectiveRate)
            let lpAlpha = Float(min(0.85, max(0.005, dt / (rc + dt))))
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

                lp += lpAlpha * (mono - lp)
                let ld = Double(lp)
                bassSumSq += ld * ld

                sampleCount += 1
                f += step
            }
        }
        lowPassState = lp

        guard sampleCount > 0 else { return nil }
        let rms = sqrt(sumSq / Double(sampleCount))
        let bassRms = sqrt(bassSumSq / Double(sampleCount))

        // Noise floor gate: ignore silence / idle DAC noise
        let soundDetected = rms > 0.0045
        if soundDetected {
            lastSoundTime = now
        }
        let isActive = (now - lastSoundTime) < 2.4

        // Adaptive moving averages so both quiet acoustic tracks and loud EDM hit beats accurately
        avgLevel = avgLevel * 0.965 + max(rms, 0.004) * 0.035
        avgBassEnergy = avgBassEnergy * 0.94 + max(bassRms, 0.004) * 0.06

        // Normalize into perceptual 0...1 range
        let normLevel = min(1.0, max(0.0, pow(rms * 5.2, 0.72)))
        let normBass = min(1.0, max(0.0, pow(bassRms * 6.8, 0.75)))

        smoothedLevel = smoothedLevel * 0.65 + normLevel * 0.35
        smoothedBass = smoothedBass * 0.60 + normBass * 0.40

        // Exponential decay on beat pulse
        beatPulse *= 0.80
        if beatPulse < 0.02 { beatPulse = 0 }

        // Beat onset detection (minimum 0.21s refractory period -> up to ~285 BPM)
        if soundDetected && (now - lastBeatTime) >= 0.21 {
            let bassSpike = bassRms > max(0.011, avgBassEnergy * 1.36)
            let broadSpike = rms > max(0.016, avgLevel * 1.48)
            if bassSpike || broadSpike {
                let ratio = bassSpike
                    ? (bassRms / max(avgBassEnergy, 0.008))
                    : (rms / max(avgLevel, 0.008))
                let intensity = min(1.0, max(0.42, (ratio - 1.15) * 0.85))
                beatPulse = max(beatPulse, intensity)
                beatCount &+= 1
                lastBeatTime = now
            }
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
            beatPulse: isActive ? beatPulse : 0,
            beatCount: beatCount,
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
    private(set) var latestSnapshot: AudioBeatSnapshot = .silent

    private init() {}

    @discardableResult
    func subscribe(_ handler: @escaping (AudioBeatSnapshot) -> Void) -> UUID {
        let id = UUID()
        subscribers[id] = handler
        if captureHandle == nil {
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
