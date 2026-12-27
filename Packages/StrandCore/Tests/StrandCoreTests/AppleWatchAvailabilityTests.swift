import XCTest
@testable import StrandCore

/// Pins the one resolver every Apple Watch screen reads. Profiles are written in the shape real
/// `embedded.mobileprovision` plists have (`Entitlements` dict, `true` HealthKit flag, group array).
final class AppleWatchAvailabilityTests: XCTestCase {
    private typealias A = AppleWatchAvailability

    private func profile(_ entitlementsXML: String) -> [String: Any] {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Name</key><string>fixture</string>
        <key>Entitlements</key><dict>\(entitlementsXML)</dict>
        </dict></plist>
        """
        return try! PropertyListSerialization.propertyList(from: Data(xml.utf8), format: nil) as! [String: Any]
    }

    /// Xcode / paid developer profile: explicit App ID with HealthKit and the group.
    private var xcodePhone: A.EntitlementSet {
        A.EntitlementSet(profilePlist: profile("""
        <key>application-identifier</key><string>TEAM.com.example.noop</string>
        <key>com.apple.developer.healthkit</key><true/>
        <key>com.apple.developer.healthkit.access</key><array/>
        <key>com.apple.security.application-groups</key><array><string>group.com.example.noop</string></array>
        """))!
    }
    private var xcodeWatch: A.EntitlementSet {
        A.EntitlementSet(profilePlist: profile("""
        <key>com.apple.developer.healthkit</key><true/>
        <key>com.apple.security.application-groups</key><array><string>group.com.example.noop</string></array>
        """))!
    }
    /// A wildcard App ID: no HealthKit, no App Groups.
    private var wildcard: A.EntitlementSet {
        A.EntitlementSet(profilePlist: profile("""
        <key>application-identifier</key><string>TEAM.*</string>
        <key>get-task-allow</key><false/>
        """))!
    }

    private func facts(phone: A.EntitlementSet? = nil, bundle: Bool = true, watch: A.EntitlementSet? = nil,
                       group: String? = "group.com.example.noop", paired: Bool? = true,
                       installed: Bool? = true, health: Bool = true) -> A.Facts {
        A.Facts(healthDataAvailable: health, phoneEntitlements: phone, watchBundlePresent: bundle,
                watchEntitlements: watch, phoneAppGroup: group, watchPaired: paired, watchAppInstalled: installed)
    }

    func testXcodeFullInstallIsUsableForBoth() {
        let f = facts(phone: xcodePhone, watch: xcodeWatch)
        XCTAssertEqual(A.dataSource(f), .usable)
        XCTAssertEqual(A.watchApp(f), .usable)
    }

    func testAppStoreBuildWithoutProfileIsUsable() {
        XCTAssertEqual(A.dataSource(facts(phone: nil, watch: nil)), .usable)
        XCTAssertEqual(A.watchApp(facts(phone: nil, watch: nil)), .usable)
    }

    func testWildcardPhoneCannotReadHealth() {
        let f = facts(phone: wildcard, watch: wildcard)
        XCTAssertEqual(A.dataSource(f), .unusable(.healthNotInSignature))
        XCTAssertEqual(A.watchApp(f), .unusable(.healthNotInSignature))
    }

    func testLiteIpaKeepsDataSourceButNotWatchApp() {
        let f = facts(phone: xcodePhone, bundle: false, watch: nil)
        XCTAssertEqual(A.dataSource(f), .usable)
        XCTAssertEqual(A.watchApp(f), .unusable(.watchAppNotInInstall))
    }

    func testWatchProfileWithoutHealth() {
        let f = facts(phone: xcodePhone, watch: wildcard)
        XCTAssertEqual(A.watchApp(f), .unusable(.watchAppSignatureMissingHealth))
    }

    func testWatchProfileWithOtherGroup() {
        let other = A.EntitlementSet(healthKit: true, appGroups: ["group.other"])
        XCTAssertEqual(A.watchApp(facts(phone: xcodePhone, watch: other)),
                       .unusable(.watchAppSignatureMissingAppGroup))
        // No group granted on the phone: nothing to compare, so no mismatch is claimed.
        XCTAssertEqual(A.watchApp(facts(phone: xcodePhone, watch: other, group: nil)), .usable)
    }

    func testPairingAndInstallOrder() {
        XCTAssertEqual(A.watchApp(facts(phone: xcodePhone, watch: xcodeWatch, paired: false, installed: false)),
                       .unusable(.noWatchPaired))
        XCTAssertEqual(A.watchApp(facts(phone: xcodePhone, watch: xcodeWatch, installed: false)),
                       .unusable(.watchAppNotInstalled))
        // Unknown session state never blocks.
        XCTAssertEqual(A.watchApp(facts(phone: xcodePhone, watch: xcodeWatch, paired: nil, installed: nil)), .usable)
    }

    func testNoHealthStoreWins() {
        XCTAssertEqual(A.dataSource(facts(phone: xcodePhone, health: false)), .unusable(.healthUnavailableOnDevice))
    }

    func testProfileWithoutEntitlementsIsNotADenial() {
        XCTAssertNil(A.EntitlementSet(profilePlist: ["Name": "x"]))
    }
}
