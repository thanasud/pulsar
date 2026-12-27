import Combine
import CoreBluetooth
import Foundation
import StrandCore
import WhoopProtocol
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// The sensors around a workout beside the strap: power meter, foot pod, cadence sensor, treadmill, rower and smart
/// trainer. It has a Bluetooth central of its own, so nothing here touches the strap's connection. The sensors are
/// connected only while someone needs them (a running workout, the sensor page, the sensor test, the trainer page) and
/// let go after.
///
/// Reading only, with one exception: `TrainingSensorHub+Trainer` writes what `FTMSTrainerControl` returns to a trainer's
/// control point, after a press on Start. Everything else is notifications.
///
/// Nobody has tried this with a real sensor yet.
@MainActor
final class TrainingSensorHub: NSObject, ObservableObject {
    static let shared = TrainingSensorHub()

    typealias Device = SensorDiagnosis.Device

    /// A sensor the wearer added. Kept on this device only.
    struct Saved: Codable, Identifiable, Equatable {
        var id: UUID
        var name: String
        var device: Device
    }

    struct Found: Identifiable, Equatable {
        var id: UUID
        var name: String
        var device: Device
        var rssi: Int
    }

    enum Need: Hashable { case workout, guided, page, test, trainer }

    /// What a page needs to know about one sensor: whether it is connected and what it said so far.
    struct Link: Equatable {
        var connected = false
        var diagnosis: SensorDiagnosis
    }

    @Published private(set) var saved: [Saved] = []
    @Published private(set) var found: [Found] = []
    @Published private(set) var links: [UUID: Link] = [:]
    @Published private(set) var searching = false
    /// Bluetooth is off or not allowed; nil until it was asked for.
    @Published private(set) var radio: CBManagerState?

    // The trainer, see `TrainingSensorHub+Trainer`.
    @Published var trainer = FTMSTrainerControl()
    var trainerID: UUID?
    var controlPoint: CBCharacteristic?
    var trainerReads: [String: Data?] = [:]
    var trainerTimer: Timer?
    /// The page is gone while the trainer is still being handed back.
    var closingTrainer = false
    /// The page opened while another trainer is still being handed back.
    var nextTrainer: UUID?
    var trainerObservers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    /// A trainer NOOP let go of because it did not answer: not connected again before the page is opened anew.
    var heldOff: Set<UUID> = []
    #if canImport(UIKit)
    var trainerBackgroundTask = UIBackgroundTaskIdentifier.invalid
    #endif

    /// Where the workout screens read their live values, and the log testers send.
    weak var live: LiveState?

    private var needs: Set<Need> = []
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    /// A sensor that is only tried out: connected for the test and not saved.
    private var trying: Saved?
    private var lastShown = 0.0
    /// A saved sensor this device does not know (its Bluetooth was reset) is looked for beside the page's own search.
    private var seeking = false
    private var searchEnd: Task<Void, Never>?
    private var seekEnd: Task<Void, Never>?
    /// Another part of NOOP that holds a connection to a machine: how it lets go.
    var alsoHolding: [UUID: () -> Void] = [:]

    private static let savedKey = "training.sensors.v1"
    nonisolated static let measurements = ["2A37", "2A53", "2A5B", "2A63", "2ACD", "2ACE", "2AD1", "2AD2"]
    static let machineService = CBUUID(string: "1826")

    private override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: Self.savedKey),
           let list = try? JSONDecoder().decode([Saved].self, from: data) { saved = list }
    }

    // MARK: - Needs

    /// Bluetooth is switched on here for the first time, so nobody without a sensor is asked for anything.
    func need(_ need: Need) {
        guard needs.insert(need).inserted || central == nil else { return }
        // A workout without added sensors needs nothing.
        if saved.isEmpty && needs.isSubset(of: [.workout, .guided]) { return }
        if central == nil { central = CBCentralManager(delegate: self, queue: nil) } else { connectWanted() }
    }

    func done(_ need: Need) {
        guard needs.remove(need) != nil else { return }
        if needs.isEmpty { stopSearch(); endSeek(); dropAll() }
    }

    // MARK: - The list

    func search() {
        found = []
        searching = true
        scan()
        // A search nobody ends would run as long as the page is open.
        searchEnd?.cancel()
        searchEnd = after(120) { $0.stopSearch() }
    }

    func stopSearch() {
        searchEnd?.cancel()
        guard searching else { return }
        searching = false
        restScan()
    }

    private func scan() {
        guard let central, central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: Device.services.map { CBUUID(string: $0) }, options: nil)
    }

    private func restScan() {
        if !searching, !seeking, central?.state == .poweredOn { central?.stopScan() }
    }

    private func after(_ seconds: Double, _ act: @escaping @MainActor (TrainingSensorHub) -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled, let self { act(self) }
        }
    }

    /// Half a minute at most: a sensor left at home must not keep the radio searching through a whole workout.
    private func seek() {
        guard !seeking else { return }
        seeking = true
        scan()
        seekEnd?.cancel()
        seekEnd = after(30) { $0.endSeek() }
    }

    private func endSeek() {
        seekEnd?.cancel()
        guard seeking else { return }
        seeking = false
        restScan()
    }

    func add(_ f: Found) {
        guard !saved.contains(where: { $0.id == f.id }) else { return }
        // After a reset of the Bluetooth the same sensor has a new number; the old entry would never connect again.
        for old in saved where old.name == f.name && old.device == f.device && peripherals[old.id] == nil
            && central?.retrievePeripherals(withIdentifiers: [old.id]).isEmpty == true {
            saved.removeAll { $0.id == old.id }
            links[old.id] = nil
        }
        saved.append(Saved(id: f.id, name: f.name, device: f.device))
        store()
        found.removeAll { $0.id == f.id }
        connect(f.id, as: f.device)
    }

    func remove(_ id: UUID) {
        saved.removeAll { $0.id == id }
        store()
        drop(id)
    }

    private func store() { UserDefaults.standard.set(try? JSONEncoder().encode(saved), forKey: Self.savedKey) }

    // MARK: - The test

    /// Connects one device for the sensor test and starts a fresh record of it.
    func test(_ f: Found, as device: Device) {
        endTest()
        if !saved.contains(where: { $0.id == f.id }) { trying = Saved(id: f.id, name: f.name, device: device) }
        links[f.id] = nil
        connect(f.id, as: device)
    }

    func endTest() {
        guard let t = trying else { return }
        trying = nil
        drop(t.id)
    }

    // MARK: - Connecting

    private var wanted: [Saved] { saved + (trying.map { [$0] } ?? []) }

    private func connectWanted() {
        guard central?.state == .poweredOn, !needs.isEmpty else { return }
        for s in wanted { connect(s.id, as: s.device) }
        if searching { scan() }
    }

    private func connect(_ id: UUID, as device: Device) {
        guard let central, central.state == .poweredOn, !heldOff.contains(id) else { return }
        if links[id] == nil { links[id] = Link(diagnosis: SensorDiagnosis(device: device, startedAt: now)) }
        guard let p = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            // Never seen by this phone since its Bluetooth was reset: a search finds it again.
            seek()
            return
        }
        peripherals[id] = p
        p.delegate = self
        if p.state == .connected {
            // Already open (a fresh record was started for the test): what is known of it is noted again.
            if links[id]?.connected != true {
                links[id]?.connected = true
                links[id]?.diagnosis.didConnect(at: now)
                for s in p.services ?? [] {
                    links[id]?.diagnosis.sawService(s.uuid.uuidString, characteristics: (s.characteristics ?? []).map(\.uuid.uuidString), at: now)
                }
            }
            return
        }
        // Waits until the sensor wakes up; the system keeps this open without scanning.
        central.connect(p, options: nil)
    }

    private func drop(_ id: UUID) {
        guard id != trainerID || !trainer.isActive else { return }
        if let p = peripherals[id] { central?.cancelPeripheralConnection(p) }
        SensorRecording.shared.disconnected(sensor: id.uuidString, at: now)
        links[id] = nil
    }

    private func dropAll() {
        for id in Array(links.keys) { drop(id) }
        live?.clearSensorMetrics()
    }

    /// Ends one connection on purpose, for a trainer that does not answer any more.
    func cut(_ id: UUID) {
        if let p = peripherals[id] { central?.cancelPeripheralConnection(p) }
        // Nothing else in NOOP may keep it either, or the trainer would not be free.
        alsoHolding.removeValue(forKey: id)?()
    }

    func peripheral(_ id: UUID) -> CBPeripheral? { peripherals[id] }
    func note(_ line: String) { live?.append(log: "Sensors: \(line)") }
    var now: Double { Date().timeIntervalSince1970 }

    // MARK: - Packets

    /// Every source sends its packets through here: the recording keeps them for the workout, the screens show them.
    func received(_ uuid16: String, _ bytes: [UInt8], from id: UUID, by source: LiveState?) {
        let at = now
        SensorRecording.shared.packet(sensor: id.uuidString, uuid16: uuid16, bytes, at: at)
        guard let live = source, at - lastShown >= 0.4 else { return }
        lastShown = at
        let values = SensorRecording.shared.live(at: at)
        let kmh = values.speed.map { $0 * 3.6 }
        if live.sensorSpeedKmh != kmh { live.sensorSpeedKmh = kmh }
        if live.sensorCadence != values.cadence { live.sensorCadence = values.cadence }
        if values.cadence != nil {
            let onFoot = uuid16 == "2A53"
            if onFoot || uuid16 == "2A5B" || uuid16 == "2A63" || uuid16 == "2AD2" {
                live.sensorCadenceKind = onFoot ? "running" : "cycling"
                live.sensorCadenceReceivedAt = .now
            }
        }
        let watts = values.watts.map { Int($0.rounded()) }
        if live.sensorPowerWatts != watts { live.sensorPowerWatts = watts }
    }

    /// A device the strap's own source already listens to is not counted twice.
    func listens(to id: UUID) -> Bool { links[id]?.connected == true }
}

// MARK: - Bluetooth

extension TrainingSensorHub: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        radio = central.state
        if central.state == .poweredOn { connectWanted() } else {
            // The system ends every connection with the radio and does not report each one.
            for id in links.keys { gone(id, code: nil) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        let uuids = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString)
        let data = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[Self.machineService]
        guard let device = Device(advertised: uuids, machine: data.map { [UInt8]($0) }) else { return }
        peripherals[p.identifier] = peripherals[p.identifier] ?? p
        if let mine = wanted.first(where: { $0.id == p.identifier }) {
            connect(mine.id, as: mine.device)
            if wanted.allSatisfy({ peripherals[$0.id] != nil }) { endSeek() }
            return
        }
        guard searching, !found.contains(where: { $0.id == p.identifier }) else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? p.name ?? SensorWords.name(device)
        found.append(Found(id: p.identifier, name: name, device: device, rssi: rssi.intValue))
        found.sort { $0.rssi > $1.rssi }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard links[p.identifier] != nil else { central.cancelPeripheralConnection(p); return }
        links[p.identifier]?.connected = true
        links[p.identifier]?.diagnosis.didConnect(at: now)
        note("\(links[p.identifier]?.diagnosis.device.rawValue ?? "sensor") connected")
        p.discoverServices(Device.services.map { CBUUID(string: $0) })
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        fail(p, .connect, error)
        retry(p)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        fail(p, .disconnect, error)
        gone(p.identifier, code: (error as NSError?)?.code)
        retry(p)
    }

    private func gone(_ id: UUID, code: Int?) {
        guard links[id]?.connected == true || id == trainerID else { return }
        links[id]?.connected = false
        SensorRecording.shared.disconnected(sensor: id.uuidString, at: now)
        note("sensor disconnected" + (code.map { " (code \($0))" } ?? ""))
        // The last value must not stand on the screen as if it were measured now.
        if !links.values.contains(where: \.connected) { live?.clearSensorMetrics() }
        if id == trainerID { trainerLost() }
    }

    /// A sensor that fell asleep is waited for as long as someone needs it.
    private func retry(_ p: CBPeripheral) {
        guard !needs.isEmpty, let mine = wanted.first(where: { $0.id == p.identifier }) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.needs.isEmpty, self.wanted.contains(mine) else { return }
            self.connect(mine.id, as: mine.device)
        }
    }

    func fail(_ p: CBPeripheral, _ stage: SensorDiagnosis.Stage, _ error: Error?, at characteristic: CBUUID? = nil) {
        guard let error = error as NSError? else { return }
        links[p.identifier]?.diagnosis.error(stage, error.domain == CBATTErrorDomain ? .coreBluetoothATT : .coreBluetooth,
                                             error.code, characteristic: characteristic?.uuidString, at: now)
    }
}

extension TrainingSensorHub: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        fail(p, .discover, error)
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        fail(p, .discover, error, at: s.uuid)
        let list = s.characteristics ?? []
        links[p.identifier]?.diagnosis.sawService(s.uuid.uuidString, characteristics: list.map(\.uuid.uuidString), at: now)
        for c in list where Self.measurements.contains(c.uuid.uuidString.uppercased()) { p.setNotifyValue(true, for: c) }
        if s.uuid == Self.machineService, p.identifier == trainerID { prepareTrainer(p) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        fail(p, .subscribe, error, at: c.uuid)
        if p.identifier == trainerID { trainerSubscribed(c, error: error) }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        fail(p, .read, error, at: c.uuid)
        let uuid = c.uuid.uuidString.uppercased()
        if p.identifier == trainerID, trainerValue(uuid, error == nil ? c.value : nil) { return }
        guard error == nil, let value = c.value else { return }
        let bytes = [UInt8](value)
        links[p.identifier]?.diagnosis.packet(uuid, bytes, at: now)
        if Self.measurements.contains(uuid), uuid != "2A37" { received(uuid, bytes, from: p.identifier, by: live) }
    }

    func peripheral(_ p: CBPeripheral, didWriteValueFor c: CBCharacteristic, error: Error?) {
        fail(p, .write, error, at: c.uuid)
        if let error, p.identifier == trainerID { trainerWriteFailed((error as NSError).code) }
    }
}
