import AppKit
import Foundation
import XCTest
@testable import FinderX

/// 会话级布防、假解锁安全补锁与设置页状态展示回归测试（含 12-30 12:11 / 18:37 实机日志回放）。
final class PresenceSessionLockTests: XCTestCase {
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
        scanHealthy: Bool = true
    ) -> AwayLockTickOutput {
        let reading = filter.evaluate(trustedDevices: devices, now: now, config: config)
        return machine.tick(AwayLockTickInput(
            now: now,
            enabled: true,
            systemAsleep: false,
            displayAsleep: false,
            osScreenLocked: osLocked,
            scanHealthy: scanHealthy,
            physicalHIDIdle: physicalIdle,
            config: config,
            telemetry: reading.telemetry,
            lastNearConfirmedAt: filter.lastNearConfirmedTimestamps()
        ))
    }

    func testSuspiciousQuickUnlockTriggersSingleSafetyRelockReplayFrom1211Log() {
        // 实机日志回放（2026-12-30 12:11:13 -> 12:11:16 -> 14:13）：
        // 自动锁屏 2.18s 后收到 screenIsUnlocked，但物理 .hidSystemState 闲置为 121.9s（未归零）。
        // 新状态机必须记录告警，并在持续 60s 无物理输入且设备仍离席时安全补锁 1 次（且最多补锁 1 次防死循环）。
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let d1 = device("Phone")
        let d2 = device("Watch")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        // 1. 建立本会话在场布防
        for t in [1.0, 3.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -52, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -50, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: 0, config: config)
        }
        // 2. 双设备弱信号离开并触发首次自动锁屏
        for t in [10.0, 14.0, 19.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -86, timestamp: t, config: config)
            filter.ingest(deviceID: d2.id, rawRSSI: -84, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1, d2], now: t, physicalIdle: 100, config: config)
        }
        let firstLock = tick(&machine, filter: filter, devices: [d1, d2], now: 25.0, physicalIdle: 114.0, config: config)
        XCTAssertEqual(firstLock.effects, [.lockScreen(pauseMedia: false, isSafetyRelock: false)])

        // 3. OS 确认锁屏，仅 2.18 秒后被合成事件/密码宽限弹回解锁（物理 idle=121.9s）
        machine.handleScreenLocked(at: 25.1, wasTriggeredByFinderX: true, physicalIdle: 114.1, config: config)
        let unlockEffects = machine.handleScreenUnlocked(at: 27.28, physicalIdle: 121.9)
        XCTAssertEqual(unlockEffects.count, 1)
        if case .logSuspiciousQuickUnlock = unlockEffects.first {
            // 命中预期假解锁告警
        } else {
            XCTFail("应触发 logSuspiciousQuickUnlock 告警")
        }

        // 4. 50 秒时仍处于冷却期，不立刻重锁，但 UI 标记 suspiciousQuickUnlock
        let at50 = tick(&machine, filter: filter, devices: [d1, d2], now: 77.0, physicalIdle: 171.6, config: config)
        XCTAssertTrue(at50.effects.isEmpty)
        XCTAssertTrue(at50.session.suspiciousQuickUnlock)

        // 5. 满 60 秒持续无物理输入且设备仍离席 -> 触发唯一一次安全补锁
        let relock = tick(&machine, filter: filter, devices: [d1, d2], now: 88.0, physicalIdle: 182.6, config: config)
        XCTAssertEqual(relock.effects, [.lockScreen(pauseMedia: false, isSafetyRelock: true)])

        // 6. 若系统设置仍未改导致补锁后再次 2 秒弹回，严禁死循环二次补锁
        machine.handleScreenLocked(at: 88.1, wasTriggeredByFinderX: true, physicalIdle: 182.7, config: config)
        _ = machine.handleScreenUnlocked(at: 90.2, physicalIdle: 184.8)
        let neverLoop = tick(&machine, filter: filter, devices: [d1, d2], now: 200.0, physicalIdle: 294.6, config: config)
        XCTAssertTrue(neverLoop.effects.isEmpty, "安全补锁最多触发 1 次，绝不进入锁屏死循环")
    }

    func testPhysicalInputCancelsSuspiciousQuickUnlockRelockReplayFrom1837Log() {
        // 实机日志回放变体（18:37）：假解锁后若 60s 内真人回到桌前操作键盘鼠标，立即解除补锁计划。
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let d1 = device("Phone")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        for t in [1.0, 3.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -52, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1], now: t, physicalIdle: 0, config: config)
        }
        for t in [10.0, 14.0, 19.0] {
            filter.ingest(deviceID: d1.id, rawRSSI: -85, timestamp: t, config: config)
            _ = tick(&machine, filter: filter, devices: [d1], now: t, physicalIdle: 60, config: config)
        }
        _ = tick(&machine, filter: filter, devices: [d1], now: 25.0, physicalIdle: 70, config: config)
        machine.handleScreenLocked(at: 25.1, wasTriggeredByFinderX: true, physicalIdle: 70.1, config: config)
        _ = machine.handleScreenUnlocked(at: 28.0, physicalIdle: 73.0)

        // 10 秒后出现真实物理输入（physicalIdle = 0.5s）
        let returned = tick(&machine, filter: filter, devices: [d1], now: 38.0, physicalIdle: 0.5, config: config)
        XCTAssertFalse(returned.session.suspiciousQuickUnlock)

        // 即使再过 100 秒也不再对旧假解锁事件补锁
        let later = tick(&machine, filter: filter, devices: [d1], now: 140.0, physicalIdle: 102.5, config: config)
        XCTAssertTrue(later.effects.isEmpty)
    }

    func testNormalHumanUnlockDisarmsAndPartialDevicePresenceStillArmsSession() {
        // 忘记携带一台设备时，已在场的另一台设备仍可独立为本次会话布防，解锁后绝不复用解锁前的陈旧在场记录。
        let filter = DeviceSignalFilter()
        var machine = AwayLockStateMachine()
        let phone = device("Phone")
        let watch = device("Watch")
        let config = PresenceConfig(matchMode: .allTrustedNear, departureProtectionSeconds: 5)

        // 解锁前 phone 在场
        filter.ingest(deviceID: phone.id, rawRSSI: -52, timestamp: 1.0, config: config)
        filter.ingest(deviceID: phone.id, rawRSSI: -52, timestamp: 3.0, config: config)
        _ = machine.handleScreenUnlocked(at: 10.0, physicalIdle: 0.5)

        // t = 11：未收到解锁后的新靠近包，保持 waitingForDevice
        let stale = tick(&machine, filter: filter, devices: [phone, watch], now: 11.0, physicalIdle: 1.5, config: config)
        XCTAssertEqual(stale.lockStatus, .waitingForDevice)
        XCTAssertTrue(stale.session.monitoredDeviceIDs.isEmpty)

        // t = 12：仅 phone 收到解锁后的新鲜在场包（watch 未带在身边）-> phone 独立布防
        filter.ingest(deviceID: phone.id, rawRSSI: -50, timestamp: 12.0, config: config)
        let armed = tick(&machine, filter: filter, devices: [phone, watch], now: 12.0, physicalIdle: 2.5, config: config)
        XCTAssertEqual(armed.lockStatus, .armed)
        XCTAssertEqual(armed.session.monitoredDeviceIDs, [phone.id])
    }

    @MainActor
    func testNativePresenceSettingsDisplaysSimplifiedStatusAndQuickUnlockHint() throws {
        _ = NSApplication.shared
        let view = PresenceSettingsView.layoutFixture()
        view.frame = NSRect(x: 0, y: 0, width: 680, height: 700)
        let phone = device("Phone")
        let watch = device("Watch")
        let tel = [
            PresenceTrustedDeviceTelemetry(device: phone, rawRSSI: -54, smoothedRSSI: -54, state: .near, lastSeen: Date(), isTimedOut: false, evidence: .near, ageSeconds: 1),
            PresenceTrustedDeviceTelemetry(device: watch, rawRSSI: -88, smoothedRSSI: -88, state: .away, lastSeen: Date(), isTimedOut: false, evidence: .weakConfirmed, ageSeconds: 2)
        ]

        // 1. 假解锁警示文案
        let quickUnlockSnap = PresenceRuntimeSnapshot(
            isEnabled: true, isScanning: true, isBluetoothAuthorized: true, isBluetoothPoweredOn: true,
            bluetoothStateDescription: L("蓝牙已开启", "Bluetooth On"),
            overallState: .away, isScreenLocked: false, isManualLockGuarded: false,
            trustedTelemetry: tel, discoveredDevices: [], lastEventSummary: nil,
            lockStatus: .waitingForDevice,
            lockSession: PresenceLockSession(monitoredDeviceIDs: [], state: .away, progress: nil, suspiciousQuickUnlock: true)
        )
        view.renderLayoutFixture(quickUnlockSnap, trusted: [phone, watch])
        XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains(L("要求输入密码", "Require password")))
        XCTAssertEqual(view.layoutFixtureStatus.textColor, .systemOrange)

        // 2. 确认离开倒计时（含物理闲置剩余秒数）
        let confirmingSnap = PresenceRuntimeSnapshot(
            isEnabled: true, isScanning: true, isBluetoothAuthorized: true, isBluetoothPoweredOn: true,
            bluetoothStateDescription: L("蓝牙已开启", "Bluetooth On"),
            overallState: .away, isScreenLocked: false, isManualLockGuarded: false,
            trustedTelemetry: tel, discoveredDevices: [], lastEventSummary: nil,
            lockStatus: .confirming,
            lockSession: PresenceLockSession(monitoredDeviceIDs: [phone.id, watch.id], state: .away, progress: .init(confirmationRemaining: 3, idleRemaining: 9))
        )
        view.renderLayoutFixture(confirmingSnap, trusted: [phone, watch])
        XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains("3s"))
        XCTAssertTrue(view.layoutFixtureStatus.stringValue.contains("9s"))
    }
}
