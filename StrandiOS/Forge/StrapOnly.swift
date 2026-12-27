import SwiftUI
import WhoopStore

/// Shows its content unless the Apple Watch is the active device, so a wearer without a strap is not shown
/// a strap's battery, buzz or actions (NOOP without a strap). Reads the registry's active device, the one
/// fact `SourceCoordinator` also switches on.
struct StrapOnly<Content: View>: View {
    @EnvironmentObject private var appModel: AppModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let registry = appModel.deviceRegistry {
            ActiveDeviceGate(registry: registry, content: content)
        } else {
            content()
        }
    }
}

private struct ActiveDeviceGate<Content: View>: View {
    @ObservedObject var registry: DeviceRegistry
    let content: () -> Content

    var body: some View {
        if registry.activeDeviceId != HealthPlatformDevice.appleWatch { content() }
    }
}
