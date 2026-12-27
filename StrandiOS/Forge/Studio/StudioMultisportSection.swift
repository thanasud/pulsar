#if os(iOS)
import SwiftUI
import StrandDesign
import StrandTraining

// The triathlon and duathlon part of a race goal's sheet (`StudioGoalDetailSheet`): which race, the weak side, and
// what both mean for the week. The rules are `StudioGoalDetailLogic`'s, which Android's sheet runs too.
//
// Analysis migration required: no.

struct StudioMultisportSection: View {
    @Binding var goal: StudioGoal

    var body: some View {
        if let race = goal.multisport {
            Section {
                Picker(String(localized: "Race format"), selection: format) {
                    ForEach(StudioMultisport.Format.allCases, id: \.self) { Text(StudioMultisportText.name($0)).tag($0) }
                }
                Text(StudioMultisportText.legs(race.format))
                    .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker(String(localized: "Your weak side"), selection: weakSide) {
                    Text(String(localized: "None")).tag(PlannedDay.Family?.none)
                    ForEach(race.format.families, id: \.self) { Text(StudioKind.name($0)).tag(Optional($0)) }
                }
            } header: {
                Text(StudioMultisportText.tile)
            } footer: {
                Text(String(localized: "Your training time by sport: \(StudioMultisportText.shares(race))"))
            }
        }
    }

    private var format: Binding<StudioMultisport.Format> {
        Binding { goal.multisport?.format ?? .triSprint } set: { StudioGoalDetailLogic.setFormat(&goal, $0) }
    }

    private var weakSide: Binding<PlannedDay.Family?> {
        Binding { goal.multisport?.weakLeg } set: { StudioGoalDetailLogic.setWeakSide(&goal, $0) }
    }
}

/// Long swims outside the pool, offered by every goal that swims.
struct StudioOpenWaterSection: View {
    @Binding var goal: StudioGoal

    var body: some View {
        if StudioGoalDetailLogic.offersOpenWater(goal) {
            Section {
                Toggle(String(localized: "Swim in open water"), isOn: Binding {
                    goal.openWater == true
                } set: { goal.openWater = $0 ? true : nil })
            } footer: {
                Text(StudioMultisportText.openWaterNote)
            }
        }
    }
}

#endif
