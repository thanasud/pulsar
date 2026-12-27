#if os(iOS)
import Foundation
import HealthKit
import StrandCore
import StrandDesign

/// Gathers what this installation may do with an Apple Watch (its signature, its bundle, the pairing) and
/// hands it to the core's `AppleWatchAvailability`, the one decider every screen reads. Nothing here
/// decides; it only reads facts.
enum AppleWatchAvailabilityReader {
    /// The watch app's place inside the phone app's bundle.
    static let watchBundlePath = "Watch/NOOPWatch.app"

    @MainActor
    static func facts(watch: WatchSessionBridge) -> AppleWatchAvailability.Facts {
        let phoneProfile = ProvisioningProfile.plist(inBundleAt: Bundle.main.bundleURL)
        let watchURL = Bundle.main.bundleURL.appendingPathComponent(watchBundlePath)
        let watchPresent = FileManager.default.fileExists(atPath: watchURL.path)
        let watchProfile = watchPresent ? ProvisioningProfile.plist(inBundleAt: watchURL) : nil
        return AppleWatchAvailability.Facts(
            healthDataAvailable: HKHealthStore.isHealthDataAvailable(),
            phoneEntitlements: phoneProfile.flatMap(AppleWatchAvailability.EntitlementSet.init(profilePlist:)),
            watchBundlePresent: watchPresent,
            watchEntitlements: watchProfile.flatMap(AppleWatchAvailability.EntitlementSet.init(profilePlist:)),
            phoneAppGroup: phoneProfile.map { _ in AppGroupResolver.current },
            watchPaired: watch.watchStateKnown ? watch.hasPairedWatch : nil,
            watchAppInstalled: watch.watchStateKnown ? watch.isWatchAppInstalled : nil)
    }

    /// Whether this installation may read the watch's data out of Apple Health. Needs no pairing facts: the
    /// watch's data reaches Health on its own, only the phone app's signature decides.
    static func dataSourceStatus() -> AppleWatchAvailability.Status {
        let phoneProfile = ProvisioningProfile.plist(inBundleAt: Bundle.main.bundleURL)
        return AppleWatchAvailability.dataSource(AppleWatchAvailability.Facts(
            healthDataAvailable: HKHealthStore.isHealthDataAvailable(),
            phoneEntitlements: phoneProfile.flatMap(AppleWatchAvailability.EntitlementSet.init(profilePlist:)),
            watchBundlePresent: false, watchEntitlements: nil, phoneAppGroup: nil,
            watchPaired: nil, watchAppInstalled: nil))
    }

    /// One plain sentence for why the watch cannot be used here, and what fixes it.
    static func text(_ reason: AppleWatchAvailability.Reason) -> String {
        switch reason {
        case .healthUnavailableOnDevice:
            return String(localized: "Not usable: this device has no Apple Health.")
        case .healthNotInSignature:
            return String(localized: "Not usable: this installation may not read Apple Health. Install it with Xcode or with a certificate that includes Health.")
        case .watchAppNotInInstall:
            return String(localized: "Not usable: this installation has no watch app. Install the full version.")
        case .watchAppSignatureMissingHealth:
            return String(localized: "Not usable: the watch app is signed without Apple Health. Sign it with a certificate that includes Health.")
        case .watchAppSignatureMissingAppGroup:
            return String(localized: "Not usable: the watch app is signed without the shared app group. Sign both apps with the same certificate.")
        case .noWatchPaired:
            return String(localized: "No Apple Watch is paired with this iPhone.")
        case .watchAppNotInstalled:
            return String(localized: "NOOP is not on your watch yet. Install it in the Watch app on your iPhone.")
        }
    }
}
#endif
