import Foundation

/// Destinations below a Settings page. All rows use value-driven navigation so deep links and the
/// navigation path have one stable representation.
enum SettingsSubpage: Hashable {
    case bodyMeasurements
    case exerciseMedia
    case equipment
<<<<<<< HEAD
=======
    case warmupSteps
    case restRules
    case ownedWeights
    case testCentre
>>>>>>> v13.2.0-dx
    case dashboard(String)
    case backupSync
    case appleWatchData
    case storage
    /// Heart rate sharing owns the phone-side broadcaster, so it is a screen of its own: the phone
    /// shares only while that screen is open.
    case heartRateSharing
    case appleHealth
    case dataSources
    /// iOS only (the Shortcuts drop file is an iPhone sideload path).
    case shortcutsExport
<<<<<<< HEAD
=======
    /// iOS only: the self-hosted push and agent inbox (`docs/AGENT_BRIDGE.md`); macOS has no push.
    case selfHostedPush
    case noopLimitations
>>>>>>> v13.2.0-dx
}
