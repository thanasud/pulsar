import SwiftUI

/// The switch for what a watch or a sensor app left in Apple Health about a workout. Apple Health asks only when it is
/// turned on.
///
/// Analysis migration required: no.
struct HealthMeasuresSetting: View {
    @EnvironmentObject private var repo: Repository
    @AppStorage(TrainingHealthReader.enabledKey) private var on = false
    @State private var asking = false
    @State private var failed = false

    var body: some View {
        SettingsSubGroup(note: note) {
            SettingsSubToggle(title: "Power and form from Apple Health",
                              hint: Text("NOOP asks for running power, running form, cycling power and swim strokes, because the workout page shows them and thresholds are learned from them. The strokes are counted per pool length. NOOP only reads them."),
                              isOn: Binding(get: { on || asking }, set: change))
                .disabled(asking)
        }
    }

    private var note: Text? {
        if failed { return Text("Apple Health did not answer. Try again.") }
        if asking { return Text("Reading your workouts…") }
        return on ? Text("If nothing appears after a workout, check in the Health app what NOOP may read.") : nil
    }

    private func change(_ wanted: Bool) {
        failed = false
        guard wanted else { TrainingHealthReader.turnOff(); return }
        asking = true
        Task {
            failed = await !TrainingHealthReader.turnOn(repo: repo)
            asking = false
        }
    }
}
