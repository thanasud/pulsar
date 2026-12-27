import Foundation
import Combine

/// The smoothed live heart rate, apart from `AppModel`.
///
/// It moves every few seconds while a strap streams. As a `@Published` value of `AppModel` each move invalidated
/// every view that observes the model (the tab shell and most pages), whether or not it showed a pulse. Only the
/// readouts that draw it observe this object, through the environment the app roots inject beside the model.
@MainActor
final class LiveHeartRate: ObservableObject {
    /// Smoothed, display-ready live heart rate: median over a short window, spike-filtered (`AppModel.bpm`).
    @Published var bpm: Int?
    /// The reading measured this moment by whatever the wearer has on (`LiveHeartRateHub.live`), strap or watch.
    @Published var liveBPM: Int?
}
