import Foundation

/// The ONE place that decides whether this installation may use an Apple Watch, and if not, why.
///
/// Two capabilities hang on different signatures, so they are answered separately:
///
/// 1. **The watch as a data source.** The watch writes into Apple Health on the phone by itself; NOOP
///    only has to READ Health. That needs the phone app's own HealthKit entitlement and nothing from
///    the watch app.
/// 2. **NOOP's own watch app** (workouts, complications, the wrist alarm). That needs the watch bundle
///    to be in this installation at all (the Lite IPA for AltStore and SideStore strips
///    `Watch/NOOPWatch.app`), a watch profile that grants HealthKit and the phone's App Group, a paired
///    watch, and the watch app installed on it.
///
/// Every screen that offers the watch (onboarding, the device page, watch settings, the info page)
/// reads this resolver and nothing else, so two screens can never disagree about whether it works.
/// Pure: the app gathers the facts (`AppleWatchAvailabilityProbe` on iOS) and passes them in.
public enum AppleWatchAvailability {

    /// Why a capability is not usable. Exactly one reason is reported: the first gate that fails, in
    /// the order a user would have to fix them.
    public enum Reason: String, Equatable, Sendable, CaseIterable {
        /// This device has no Health store at all (an iPad, a Mac).
        case healthUnavailableOnDevice
        /// The phone app's signature carries no HealthKit entitlement (a free or wildcard re-sign).
        case healthNotInSignature
        /// The installation carries no watch app (the Lite IPA).
        case watchAppNotInInstall
        /// The watch app is in the bundle but its profile grants no HealthKit.
        case watchAppSignatureMissingHealth
        /// The watch app is in the bundle but its profile does not share the phone's App Group.
        case watchAppSignatureMissingAppGroup
        /// No Apple Watch is paired with this phone.
        case noWatchPaired
        /// A watch is paired, but NOOP's watch app is not installed on it.
        case watchAppNotInstalled
    }

    public enum Status: Equatable, Sendable {
        case usable
        case unusable(Reason)

        public var isUsable: Bool { self == .usable }
        public var reason: Reason? {
            if case .unusable(let r) = self { return r }
            return nil
        }
    }

    /// What the app observed. Optional facts are "not known yet" (the watch session has not activated);
    /// an unknown fact never blocks, it only stops the resolver from claiming more than it saw.
    public struct Facts: Equatable, Sendable {
        public var healthDataAvailable: Bool
        /// Entitlements of the phone app's embedded profile; nil when there is no profile (an App Store
        /// or TestFlight build, which is properly signed by definition) or it could not be parsed.
        public var phoneEntitlements: EntitlementSet?
        /// Whether `Watch/NOOPWatch.app` exists inside the installed bundle.
        public var watchBundlePresent: Bool
        /// Entitlements of the watch app's embedded profile, read from inside the phone bundle.
        public var watchEntitlements: EntitlementSet?
        /// The App Group the phone app actually resolved and was granted (`AppGroupResolver.current`
        /// with a non-nil container), or nil when none was granted.
        public var phoneAppGroup: String?
        public var watchPaired: Bool?
        public var watchAppInstalled: Bool?

        public init(healthDataAvailable: Bool, phoneEntitlements: EntitlementSet?, watchBundlePresent: Bool,
                    watchEntitlements: EntitlementSet?, phoneAppGroup: String?, watchPaired: Bool?,
                    watchAppInstalled: Bool?) {
            self.healthDataAvailable = healthDataAvailable
            self.phoneEntitlements = phoneEntitlements
            self.watchBundlePresent = watchBundlePresent
            self.watchEntitlements = watchEntitlements
            self.phoneAppGroup = phoneAppGroup
            self.watchPaired = watchPaired
            self.watchAppInstalled = watchAppInstalled
        }
    }

    /// The two entitlements this resolver cares about, read out of a profile's `Entitlements` dict.
    public struct EntitlementSet: Equatable, Sendable {
        public var healthKit: Bool
        public var appGroups: [String]

        public init(healthKit: Bool, appGroups: [String]) {
            self.healthKit = healthKit
            self.appGroups = appGroups
        }

        /// From a profile plist's top-level dict (`ProvisioningProfile.plist`). Nil when the plist has
        /// no `Entitlements` dict, which the resolver treats like "no profile": never deny on a parse
        /// failure, the same rule `HealthKitBridge.hasHealthKitEntitlement` has always followed.
        public init?(profilePlist: [String: Any]) {
            guard let ent = profilePlist["Entitlements"] as? [String: Any] else { return nil }
            // A re-sign that drops HealthKit omits the key; an entitled build carries `true`.
            let hk = ent["com.apple.developer.healthkit"]
            self.healthKit = (hk as? Bool) ?? (hk != nil)
            self.appGroups = (ent["com.apple.security.application-groups"] as? [String] ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { $0.hasPrefix("group.") && $0.count > "group.".count }
        }
    }

    /// Capability 1: reading the watch's data out of Apple Health.
    public static func dataSource(_ f: Facts) -> Status {
        guard f.healthDataAvailable else { return .unusable(.healthUnavailableOnDevice) }
        if let ent = f.phoneEntitlements, !ent.healthKit { return .unusable(.healthNotInSignature) }
        return .usable
    }

    /// Capability 2: NOOP's own app on the watch. Requires capability 1 as well, since the watch app's
    /// scores come from the phone.
    public static func watchApp(_ f: Facts) -> Status {
        if case .unusable(let r) = dataSource(f) { return .unusable(r) }
        guard f.watchBundlePresent else { return .unusable(.watchAppNotInInstall) }
        if let ent = f.watchEntitlements {
            guard ent.healthKit else { return .unusable(.watchAppSignatureMissingHealth) }
            // Only claim a mismatch when the phone really holds a group to compare against.
            if let group = f.phoneAppGroup, !ent.appGroups.contains(group) {
                return .unusable(.watchAppSignatureMissingAppGroup)
            }
        }
        if f.watchPaired == false { return .unusable(.noWatchPaired) }
        if f.watchAppInstalled == false { return .unusable(.watchAppNotInstalled) }
        return .usable
    }
}
