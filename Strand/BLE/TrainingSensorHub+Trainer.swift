import CoreBluetooth
import Foundation
import WhoopProtocol
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The one place in NOOP that writes to a smart trainer. The rules (docs/fork/TRAINER_CONTROL.md):
///
/// - Only bytes `FTMSTrainerControl` returned are written, and only to the control point (0x2AD9) of the trainer whose
///   page is open.
/// - The control begins with the wearer's press on Start and never comes back by itself.
/// - It ends on Stop, when the page closes, when the app leaves the screen, when the connection breaks and when the
///   app quits. The control belongs to this hub and not to a view, so a closed page cannot leave a trainer braking.
extension TrainingSensorHub {

    /// The one rising clock of the control. It does not jump when the phone's time is set.
    private var clock: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: - The page

    /// The trainer page opened. Reads what the trainer can do and listens to its answers; nothing is commanded.
    func openTrainer(_ id: UUID) {
        // Another trainer is still being handed back: that comes first, then this one.
        if let old = trainerID, old != id {
            release()
            guard trainerID == nil else { nextTrainer = id; return }
        }
        nextTrainer = nil
        closingTrainer = false
        heldOff.remove(id)
        trainerID = id
        observeLeaving()
        need(.trainer)
        if let p = peripheral(id), p.state == .connected, trainer.phase == .disconnected { prepareTrainer(p) }
    }

    /// The page closed. A trainer under control is stopped first and let go once it confirmed or the wait is over.
    func closeTrainer(_ id: UUID) {
        if nextTrainer == id { nextTrainer = nil }
        if trainerID == id { release() }
    }

    private func release() {
        guard !trainer.isActive else { closingTrainer = true; stopTrainer(); return }
        closingTrainer = false
        trainerID = nil; controlPoint = nil; trainerReads = [:]
        trainer = FTMSTrainerControl()
        trainerObservers.forEach { $0.center.removeObserver($0.token) }
        trainerObservers = []
        done(.trainer)
    }

    // MARK: - The wearer's presses

    /// Straight from the Start button. Returns why nothing began.
    func startTrainer(watts: Int) -> FTMSTrainerControl.StartRefusal? {
        let at = clock
        switch trainer.start(.init(pressedAt: at), watts: watts, now: at) {
        case .success(let actions): carryOut(actions); runClock(); return nil
        case .failure(let why): return why
        }
    }

    func setTrainer(watts: Int) { carryOut(trainer.setTarget(watts: watts, now: clock)) }
    func pauseTrainer() { carryOut(trainer.pause(now: clock)) }
    func resumeTrainer() { carryOut(trainer.resume(now: clock)) }
    func stopTrainer() { carryOut(trainer.stop(now: clock)) }

    // MARK: - The machine

    private func carryOut(_ actions: [FTMSTrainerControl.Action]) {
        for action in actions {
            switch action {
            case .write(let bytes):
                guard let id = trainerID, let p = peripheral(id), p.state == .connected, let point = controlPoint else {
                    carryOut(trainer.writeFailed(code: nil, now: clock))
                    continue
                }
                p.writeValue(Data(bytes), for: point, type: .withResponse)
            case .disconnect:
                guard let id = trainerID else { continue }
                heldOff.insert(id)
                cut(id)
            }
        }
        settle()
    }

    /// Once a second while the control runs, and on until the trainer is handed back.
    private func runClock() {
        trainerTimer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.carryOut(self.trainer.tick(now: self.clock))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        trainerTimer = timer
        keepAwake(true)
    }

    private func settle() {
        guard !trainer.isActive, trainerTimer != nil else { return }
        trainerTimer?.invalidate(); trainerTimer = nil
        keepAwake(false)
        note("trainer control ended\n\(trainer.logText)")
        endBackgroundTime()
        if closingTrainer {
            release()
            if trainerID == nil, let next = nextTrainer { openTrainer(next) }
        }
    }

    // MARK: - From the connection

    /// Asks what the trainer can do, then listens to its answers. `connected` follows when all of that is in.
    func prepareTrainer(_ p: CBPeripheral) {
        let list = p.services?.first { $0.uuid == Self.machineService }?.characteristics ?? []
        guard !list.isEmpty else { return }
        trainerReads = [:]
        controlPoint = nil
        func characteristic(_ id: String) -> CBCharacteristic? { list.first { $0.uuid == CBUUID(string: id) } }
        for id in ["2ACC", "2AD8"] {
            if let c = characteristic(id) { p.readValue(for: c) } else { trainerReads[id] = .some(nil) }
        }
        if let status = characteristic("2ADA") { p.setNotifyValue(true, for: status) }
        if let point = characteristic("2AD9") { p.setNotifyValue(true, for: point) } else { trainerReads["2AD9"] = .some(nil) }
        announceTrainer()
    }

    /// Without its answers a trainer is not controlled, so the control point counts only once it is subscribed.
    func trainerSubscribed(_ c: CBCharacteristic, error: Error?) {
        guard c.uuid == CBUUID(string: "2AD9"), trainerReads["2AD9"] == nil else { return }
        controlPoint = error == nil && c.isNotifying ? c : nil
        trainerReads["2AD9"] = .some(nil)
        announceTrainer()
    }

    /// True for the characteristics only the control needs.
    func trainerValue(_ uuid: String, _ value: Data?) -> Bool {
        switch uuid {
        case "2ACC", "2AD8":
            guard trainer.phase == .disconnected else { return true }
            trainerReads[uuid] = .some(value)
            announceTrainer()
        case "2AD9": if let value { carryOut(trainer.received(controlPoint: [UInt8](value), now: clock)) }
        case "2ADA": if let value { carryOut(trainer.received(status: [UInt8](value), now: clock)) }
        default: return false
        }
        return true
    }

    func trainerWriteFailed(_ code: Int) { carryOut(trainer.writeFailed(code: code, now: clock)) }

    func trainerLost() {
        trainer.disconnected(now: clock)
        controlPoint = nil; trainerReads = [:]
        settle()
    }

    private func announceTrainer() {
        guard trainer.phase == .disconnected, let features = trainerReads["2ACC"], let range = trainerReads["2AD8"],
              trainerReads["2AD9"] != nil else { return }
        trainer.connected(features: controlPoint == nil ? nil : features.flatMap { FTMSFeatures([UInt8]($0)) },
                          powerRange: range.flatMap { FTMSPowerRange([UInt8]($0)) }, now: clock)
    }

    // MARK: - Every way out

    private func observeLeaving() {
        guard trainerObservers.isEmpty else { return }
        func on(_ name: Notification.Name, in center: NotificationCenter = .default,
                _ act: @escaping @MainActor (TrainingSensorHub) -> Void) {
            trainerObservers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self { act(self) } }
            }))
        }
        #if canImport(UIKit)
        on(UIApplication.didEnterBackgroundNotification) { $0.leaveScreen() }
        on(UIApplication.willTerminateNotification) { $0.quit() }
        #elseif canImport(AppKit)
        on(NSApplication.willTerminateNotification) { $0.quit() }
        // A closed window takes the page with Stop along, and SwiftUI does not always say so. Asked once it is gone.
        on(NSWindow.willCloseNotification) { hub in
            DispatchQueue.main.async {
                let open = NSApp.windows.contains { $0.canBecomeMain && ($0.isVisible || $0.isMiniaturized) }
                if !open { hub.stopTrainer() }
            }
        }
        on(NSWorkspace.willSleepNotification, in: NSWorkspace.shared.notificationCenter) { $0.stopTrainer() }
        #endif
    }

    /// The app is no longer on screen, so Stop is not in reach: the control ends, with a moment of extra time to do it.
    private func leaveScreen() {
        guard trainer.isActive else { return }
        #if canImport(UIKit)
        if trainerBackgroundTask == .invalid {
            trainerBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "trainer") { [weak self] in
                MainActor.assumeIsolated { self?.quit() }
            }
        }
        #endif
        stopTrainer()
    }

    /// No time left: the stop is sent and the connection ends, which is what frees a trainer without an app.
    private func quit() {
        guard trainer.isActive, let id = trainerID else { return }
        stopTrainer()
        cut(id)
        endBackgroundTime()
    }

    private func endBackgroundTime() {
        #if canImport(UIKit)
        guard trainerBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(trainerBackgroundTask)
        trainerBackgroundTask = .invalid
        #endif
    }

    /// The screen stays on while a trainer is held, so that Stop stays one tap away.
    private func keepAwake(_ on: Bool) {
        ScreenIdle.hold(.trainer, on)
    }
}
