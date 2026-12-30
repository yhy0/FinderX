import AppKit
import Foundation
import XCTest
@testable import FinderX

/// 设备感知信号滤波器与核心自动落锁回归测试（含实机调试日志确定性回放）。
final class PresenceTests: XCTestCase {
    private func device(_ name: String) -> PresenceTrustedDevice {
        PresenceTrustedDevice(name: name, peripheralUUID: UUID().uuidString, isAppleDevice: true)
    }

    private func tick(
        _ machine: inout AwayLockStateMachine,
        filter: DeviceSignalFilter,
        devices: [PresenceTrustedDevice],
        now: TimeInterval,
        physicalIdle: TimeInterval?,
        config: PresenceConfig,
        osLocked: Bool = false,
        displayAsleep: Bool = false,
        systemAsleep: Bool = false,
        scanHealthy: Bool = true
    ) -> AwayLockTickOutput {
        let reading = filter.evaluate(trustedDevices: devices, now: now, config: config)
        return machine.tick(AwayLockTickInput(
            now: now,
            enabled: true,
            systemAsleep: systemAsleep,
            displayAsleep: displayAsleep,
            osScreenLocked: osLocked,
            scanHealthy: scanHealthy,
            physicalHIDIdle: physicalIdle,
            config: config,
            telemetry: reading.telemetry,
            lastNearConfirmedAt: filter.lastNearConfirmedTimestamps()
        ))
    }

    func testIndependentSecondBucketsRejectBurstWeakPackets() {
        let filter = DeviceSignalFilter()
        let watch = device("Watch")
        let config = PresenceConfig()

        // 确认在场：两个独立秒桶 >= -65 dBm，跨度 >= 1.5s
        filter.ingest(deviceID: watch.id, rawRSSI: -54, timestamp: 1.0, config: config)
        filter.ingest(deviceID: watch.id, rawRSSI: -52, timestamp: 3.0, config: config)
        XCTAssertEqual(filter.evaluate(trustedDevices: [watch], now: 3.0, config: config).overall, .near)

        // 同一秒内连发 10 条极弱突发包不能伪造持续离开
        for i in 0..<10 {
            filter.ingest(deviceID: watch.id, rawRSSI: -92, timestamp: 4.0 + Double(i) * 0.05, config: config)
        }
        let reading = filter.evaluate(trustedDevices: [watch], now: 4.6, config: config)
        XCTAssertEqual(reading.overall, .near)
        XCTAssertEqual(reading.telemetry.first?.evidence, .near)
    }

    func testWideHysteresisBlocksEdgeJitterReplayFrom0937And0028Logs() {
        // 实机日志回放（12-29 09:37:17 & 12-30 00:28:33 / 00:33:14）：
        // D2 稳在 -49 dBm，D1 在 -76 dBm 擦边波动；旧阈值 -75 会 5s 误锁，新宽迟滞 -78 dBm 下全程不误锁。
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let d1 = device("Phone")
        let d2 = device("Watch")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        for t in stride(from: 1.0, through: 5.0, by: 2.0) {
            filter.ingest(deviceID: d1.id, rawRSSI: -56, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -49, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: 0, config: config)
        }
        XCTAssertEqual(machine.state, .armedPresent(armedDeviceIDs: [d1.id, d2.id], since: 3.0))

        for t in stride(from: 7.0, through: 35.0, by: 2.0) {
            filter.ingest(deviceID: d1.id, rawRSSI: -76, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -49, timestamp: t, config: config)
            let out = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: 300, config: config)
            XCTAssertTrue(out.effects.isEmpty, "擦边 -76 dBm 在宽迟滞 -78 下不应误锁")
            XCTAssertEqual(out.lockStatus, .armed)
        }
    }

    func testEliminatesFourHourOscillationStormReplayFrom1940Log() {
        // 实机日志回放（12-29 19:40~23:50）：
        // D1 持续在场 -51 dBm，D2 在远处以 -86~-93 dBm 间歇发包（间隔 3~14s）。
        // 旧版 8s weakFreshness 制造了 702 次 away <-> unknown 震荡；新滤波器必须 0 震荡。
        let filter = DeviceSignalFilter()
        let d1 = device("Phone")
        let d2 = device("Watch")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        // 建立初始在场
        for t in [1.0, 3.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -51, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -55, timestamp: t, config: config)
        }
        // D2 确认弱信号离开
        for t in [6.0, 10.0, 15.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -51, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -89, timestamp: t, config: config)
        }
        XCTAssertEqual(filter.evaluate(trustedDevices: [d1, d2], now: 15.0, config: config).overall, .away)

        // 随后 300 秒内 D2 每隔 12 秒才发 1 个弱包（超过旧版 8s weakFreshness）
        var transitions = 0
        var lastOverall: PresenceState = .away
        for sec in 16...315 {
            let now = Double(sec)
            if sec.isMultiple(of: 3) {
                filter.ingest(deviceID: d1.id, rawRSSI: -51, timestamp: now, config: config)
            }
            if sec.isMultiple(of: 12) {
                filter.ingest(deviceID: d2.id, rawRSSI: -88 - (sec % 5), timestamp: now, config: config)
            }
            let overall = filter.evaluate(trustedDevices: [d1, d2], now: now, config: config).overall
            if overall != lastOverall {
                transitions += 1
                lastOverall = overall
            }
        }
        XCTAssertEqual(transitions, 0, "远处设备间歇弱包不应在 away 与 unknown 之间震荡")
    }

    func testPhysicalIdleFloor15sAndActivityVetoReplayFrom1849Log() {
        // 实机日志回放（12-29 18:49:15）：
        // 即使用户选了 5s 保护时间，物理 HID 闲置未满 15s 底线时绝不锁屏；
        // 确认期出现真实物理输入立即一票否决。
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let d1 = device("Phone")
        let d2 = device("Watch")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        for t in [1.0, 3.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -50, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -52, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: 0, config: config)
        }

        // D2 持续弱信号确认离开（t = 6, 10, 15）
        for t in [6.0, 10.0, 15.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -55, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -86, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: t - 5.0, config: config)
        }

        // t = 20：已满足 5s 确认等待，但物理闲置仅 10s (< 15s 底线)，绝不能锁屏
        let at20 = tick(&machine, filter: filter, devices: [d1, d2], now: 20.0, physicalIdle: 10.0, config: config)
        XCTAssertTrue(at20.effects.isEmpty)
        XCTAssertEqual(at20.lockStatus, .confirming)
        XCTAssertEqual(at20.session.progress?.idleRemaining, 5)

        // t = 22：用户在桌前轻动鼠标（physicalIdle = 0.5s），立即一票否决取消本次离席
        let vetoed = tick(&machine, filter: filter, devices: [d1, d2], now: 22.0, physicalIdle: 0.5, config: config)
        XCTAssertTrue(vetoed.effects.isEmpty)
        XCTAssertEqual(vetoed.lockStatus, .waitingForDevice)
        XCTAssertTrue(vetoed.session.cancelledByActivity)
    }

    func testDualDevicePureLossLocksReliablyReplayFrom1211Log() {
        // 实机日志回放（12-30 12:11:13）：
        // 两台设备离开前分别发过 -86 / -78 随后双双静默失联，经自适应 lossTimeout (30s) + 纯失联确认窗 (15s) + 45s 物理闲置可靠锁屏。
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let d1 = device("Phone")
        let d2 = device("Watch")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        for t in [1.0, 3.0, 6.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -52, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -50, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: 0, config: config)
        }
        // 离开瞬间各发 1 条弱包后彻底消失
        filter.ingest(deviceID: d1.id, rawRSSI: -86, timestamp: 10.0, config: config)
        filter.ingest(deviceID: d2.id, rawRSSI: -78, timestamp: 10.0, config: config)

        // t = 39（静默 29s < 30s lossTimeout）：尚未判定失联
        let beforeLoss = tick(&machine, filter: filter, devices: [d1, d2], now: 39.0, physicalIdle: 33.0, config: config)
        XCTAssertTrue(beforeLoss.effects.isEmpty)

        // t = 40（静默 30s）：进入 confirmingDeparture (byLossOnly=true)
        let onLoss = tick(&machine, filter: filter, devices: [d1, d2], now: 40.0, physicalIdle: 34.0, config: config)
        XCTAssertEqual(onLoss.lockStatus, .confirming)
        XCTAssertTrue(onLoss.effects.isEmpty)

        // t = 55（确认满 15s 且物理闲置 49s >= 45s）：可靠授权锁屏
        let lockOut = tick(&machine, filter: filter, devices: [d1, d2], now: 55.0, physicalIdle: 49.0, config: config)
        XCTAssertEqual(lockOut.effects, [.lockScreen(pauseMedia: false, isSafetyRelock: false)])
    }

    func testAnyModeNearDeviceVetoesDepartureAndStrongPacketCancelsAway() {
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let phone = device("Phone")
        let watch = device("Watch")
        let config = PresenceConfig(matchMode: .anyTrustedNear, departureProtectionSeconds: 5)

        for t in [1.0, 3.0] {
            filter.ingest(deviceID: phone.id, rawRSSI: -52, timestamp: t, config: config)
            filter.ingest(deviceID: watch.id, rawRSSI: -54, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [phone, watch], now: t, physicalIdle: 0, config: config)
        }
        // Watch 离开，Phone 仍在场：任一设备模式下不得进入离席确认
        for t in [6.0, 10.0, 15.0, 25.0] {
            filter.ingest(deviceID: phone.id, rawRSSI: -53, timestamp: t, config: config)
            filter.ingest(deviceID: watch.id, rawRSSI: -90, timestamp: t, config: config)
            let out = tick(&machine, filter: filter, devices: [phone, watch], now: t, physicalIdle: 60, config: config)
            XCTAssertEqual(out.lockStatus, .armed)
            XCTAssertTrue(out.effects.isEmpty)
        }
        // Watch 收到 1 条回归中强包 (-68 > -78) 立即退出 away
        filter.ingest(deviceID: watch.id, rawRSSI: -68, timestamp: 26.0, config: config)
        let eval = filter.evaluate(trustedDevices: [phone, watch], now: 26.0, config: config)
        XCTAssertEqual(eval.telemetry[1].state, .unknown)
    }

    func testManualLockGuardAndApproachWakeCooldown() {
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let watch = device("Watch")
        let config = PresenceConfig(
            lockOnAwayEnabled: true,
            wakeOnApproachEnabled: true,
            manualLockGuardEnabled: true,
            wakeCooldownSeconds: 12
        )

        // 手动锁屏（非 FinderX 发起且 2s 前有物理输入）-> 开启防误唤醒保护
        let guarded = machine.handleScreenLocked(at: 10.0, wasTriggeredByFinderX: false, physicalIdle: 2.0, config: config)
        XCTAssertTrue(guarded)
        XCTAssertTrue(machine.isManualLockGuarded)

        // 锁屏息屏时仅靠近但未经历离开，不唤醒
        filter.ingest(deviceID: watch.id, rawRSSI: -52, timestamp: 12.0, config: config)
        filter.ingest(deviceID: watch.id, rawRSSI: -52, timestamp: 14.0, config: config)
        let blocked = tick(&machine, filter: filter, devices: [watch], now: 14.0, physicalIdle: 6, config: config, osLocked: true, displayAsleep: true)
        XCTAssertTrue(blocked.effects.isEmpty)

        // 经历一次确认弱信号离开 -> 解除手动锁屏保护
        for t in [20.0, 24.0, 29.0] {
            filter.ingest(deviceID: watch.id, rawRSSI: -88, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [watch], now: t, physicalIdle: 20, config: config, osLocked: true, displayAsleep: true)
        }
        XCTAssertFalse(machine.isManualLockGuarded)

        // 再次靠近 -> 触发唤醒屏幕
        filter.ingest(deviceID: watch.id, rawRSSI: -50, timestamp: 40.0, config: config)
        filter.ingest(deviceID: watch.id, rawRSSI: -50, timestamp: 42.0, config: config)
        let woken = tick(&machine, filter: filter, devices: [watch], now: 42.0, physicalIdle: 30, config: config, osLocked: true, displayAsleep: true)
        XCTAssertEqual(woken.effects, [.wakeDisplay])
    }

    func testProtectionNormalizationAndAdaptiveLossClamp() {
        XCTAssertEqual(PresenceDepartureProtection.normalized(3), 5)
        XCTAssertEqual(PresenceDepartureProtection.normalized(10), 10)
        XCTAssertEqual(PresenceDepartureProtection.normalized(90), 15)
        XCTAssertEqual(PresenceConfig(departureProtectionSeconds: 5).effectivePhysicalIdleSeconds, 15)

        let filter = DeviceSignalFilter()
        let watch = device("Watch")
        let config = PresenceConfig()
        // 模拟 25s 间隔慢广播穿戴设备：3 * 25 = 75s 被夹紧至上限 60s
        filter.ingest(deviceID: watch.id, rawRSSI: -54, timestamp: 10.0, config: config)
        filter.ingest(deviceID: watch.id, rawRSSI: -54, timestamp: 35.0, config: config)
        let tel = filter.evaluate(trustedDevices: [watch], now: 40.0, config: config).telemetry.first
        XCTAssertEqual(tel?.lossTimeoutSeconds, 60.0)
    }
}
