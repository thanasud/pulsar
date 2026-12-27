import Foundation
import StrandAnalytics
import WhoopProtocol

/// The connected training sensors, one `SensorDiagnosis` each, for the sensor page and the sensor test. Android sends
/// every packet once (`sensors.live.packet`), which feeds the recording and this. Nothing here is stored.
///
/// `sensors.link.guess {services, machine?}` names a found device, `.devices` lists all kinds with their test,
/// `.begin {sensor, device, at}` starts a record, `.event {sensor, at, type: connected|service|error, ...}` adds to it,
/// `.page {sensor, imperial}` is the `SensorCheck` to show, `.end {sensor}` forgets it.
///
/// Analysis migration required: no.
final class CoreSensorLinks: @unchecked Sendable {
    static let shared = CoreSensorLinks()
    private let lock = NSLock()
    private var links: [String: SensorDiagnosis] = [:]

    func packet(_ sensor: String, _ uuid: String, _ bytes: [UInt8], at: Double) {
        lock.withLock { links[sensor]?.packet(uuid, bytes, at: at) }
    }

    func run(_ op: String, _ args: [String: Any]) -> String {
        let sensor = args["sensor"] as? String ?? ""
        let at = (args["at"] as? NSNumber)?.doubleValue ?? Date().timeIntervalSince1970
        let units: UnitSystem = args["imperial"] as? Bool == true ? .imperial : .metric
        switch op {
        case "sensors.link.guess":
            let found = SensorDiagnosis.Device(advertised: args["services"] as? [String] ?? [],
                                               machine: (args["machine"] as? String).flatMap(CoreMeasures.bytes))
            guard let found else { return "null" }
            return CoreRead.json(SensorCheck.make(SensorDiagnosis(device: found, startedAt: at), units: units))
        case "sensors.link.devices":
            return CoreRead.json(SensorDiagnosis.Device.allCases.map {
                SensorCheck.make(SensorDiagnosis(device: $0, startedAt: at), units: units)
            })
        case "sensors.link.begin":
            guard let device = (args["device"] as? String).flatMap(SensorDiagnosis.Device.init(rawValue:)) else { return #"{"error":"device"}"# }
            lock.withLock { links[sensor] = SensorDiagnosis(device: device, startedAt: at) }
        case "sensors.link.event":
            lock.withLock {
                switch args["type"] as? String {
                case "connected": links[sensor]?.didConnect(at: at)
                case "service":
                    links[sensor]?.sawService(args["uuid"] as? String ?? "", characteristics: args["characteristics"] as? [String] ?? [], at: at)
                case "error":
                    guard let stage = (args["stage"] as? String).flatMap(SensorDiagnosis.Stage.init(rawValue:)),
                          let domain = (args["domain"] as? String).flatMap(SensorDiagnosis.CodeDomain.init(rawValue:)),
                          let code = (args["code"] as? NSNumber)?.intValue else { return }
                    links[sensor]?.error(stage, domain, code, characteristic: args["uuid"] as? String, at: at)
                default: break
                }
            }
        case "sensors.link.page": break
        case "sensors.link.end":
            lock.withLock { links[sensor] = nil }
            return "null"
        default: return #"{"error":"unknownOp"}"#
        }
        guard let d = lock.withLock({ links[sensor] }) else { return "null" }
        return CoreRead.json(SensorCheck.make(d, units: units))
    }
}
