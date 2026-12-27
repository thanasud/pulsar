import Foundation

/// Device ids whose streams come from a health platform (Apple Health, Health Connect) rather than from a
/// strap or ring over Bluetooth. The one spelling every layer compares against.
public enum HealthPlatformDevice {
    /// An Apple Watch, read through Apple Health. Its heart rate, nights, respiratory rate and wrist
    /// temperature are stored as streams under this id (`HealthStreamMapping` in StrandCore).
    public static let appleWatch = "apple-watch"
    /// A watch on Android (Wear OS, Galaxy, Pixel, Fitbit), read through Health Connect, stored the same way.
    public static let healthConnectWatch = "health-connect-watch"

    public static func isHealthPlatform(_ deviceId: String) -> Bool {
        deviceId == appleWatch || deviceId == healthConnectWatch
    }
}
