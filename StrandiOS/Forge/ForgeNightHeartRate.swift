#if os(iOS)
import SwiftUI
import StrandDesign
import StrandCore
import WhoopStore

/// The heart rate around the night on the Sleep page: the half hour before falling asleep against the wearer's usual,
/// asleep against the waking hours before, and when it settled near its low. The core reads and decides both (`NightHeartRate`, which Android asks
/// through `sleep.nightHeartRate`); a side whose data fall short is left out, and with neither the card is absent.
/// The wording describes the night only: no label, no cause, no advice.
struct ForgeNightHeartRateCard: View {
    @EnvironmentObject private var repo: Repository
    let onset: Int
    let wake: Int
    @State private var reading: NightHeartRate.Reading?

    var body: some View {
        Group {
            if let reading, !reading.isEmpty || reading.settled != nil {
                VStack(alignment: .leading, spacing: 8) {
                ForgeSectionTitle(title: "Heart rate around the night")
                VStack(alignment: .leading, spacing: 12) {
                    if let pre = reading.preSleep { row(symbol: "moon.zzz", label: String(localized: "Before sleep"),
                                                       bpm: pre.meanBpm, line: Self.preSleepLine(pre)) }
                    if let dip = reading.dip { row(symbol: "heart", label: String(localized: "Asleep"),
                                                   bpm: dip.asleepBpm, line: Self.dipLine(dip)) }
                    if let settled = reading.settled {
                        let time = AppClock.hourMinute(unix: settled.at)
                        row(symbol: "arrow.down.to.line", label: String(localized: "Settled"),
                            value: time, unit: nil, spoken: time, line: Self.settledLine(settled))
                    }
                    Text("This describes the night. One night does not show what caused it.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeCard(radius: ForgeRadius.card, padding: 16)
                }
            }
        }
        .taskEvenWhileEmpty(id: "\(onset)-\(wake)") {
            // The previous night's card stays until this night's reading lands, so stepping through nights does
            // not drop the card and pop it back in under the reader's eye.
            guard let store = await repo.storeHandle() else { reading = nil; return }
            let next = await NightHeartRate.read(reader: repo.storeReader(store), onset: onset, wake: wake,
                                                 includesSettled: true)
            guard !Task.isCancelled else { return }
            reading = next
        }
    }

    private func row(symbol: String, label: String, bpm: Int, line: String) -> some View {
        row(symbol: symbol, label: label, value: "\(bpm)", unit: "bpm",
            spoken: String(localized: "\(bpm) bpm"), line: line)
    }

    private func row(symbol: String, label: String, value: String, unit: String?, spoken: String,
                     line: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(label, systemImage: symbol)
                .font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(verbatim: value).font(ForgeFont.figure(24)).foregroundStyle(ForgeColor.text)
                if let unit {
                    Text(verbatim: unit).font(.system(.footnote, weight: .medium)).foregroundStyle(ForgeColor.secondary)
                }
            }
            Text(line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(verbatim: [spoken, line].joined(separator: ". ")))
    }

    /// "6 above your usual 64 in the half hour before sleep, from 12 nights."
    static func preSleepLine(_ p: NightHeartRate.PreSleep) -> String {
        let base: String
        if abs(p.deltaBpm) <= 1 {
            base = String(localized: "About your usual \(p.usualBpm) in the half hour before sleep, from \(p.nights) nights.")
        } else if p.deltaBpm > 0 {
            base = String(localized: "\(p.deltaBpm) above your usual \(p.usualBpm) in the half hour before sleep, from \(p.nights) nights.")
        } else {
            base = String(localized: "\(-p.deltaBpm) below your usual \(p.usualBpm) in the half hour before sleep, from \(p.nights) nights.")
        }
        return p.provisional ? base + " " + String(localized: "Your usual is still settling.") : base
    }

    /// "2 h 10 min after falling asleep. Your usual is 1 h 30 min, from 12 nights."
    static func settledLine(_ s: NightHeartRate.Settled) -> String {
        let after = ForgeNightNeed.durationWords(s.minutes)
        guard let usual = s.usualMinutes else { return String(localized: "\(after) after falling asleep.") }
        let words = ForgeNightNeed.durationWords(usual)
        return abs(s.minutes - usual) <= 15
            ? String(localized: "\(after) after falling asleep. About your usual \(words), from \(s.nights) nights.")
            : String(localized: "\(after) after falling asleep. Your usual is \(words), from \(s.nights) nights.")
    }

    /// "25% lower than in the 12 hours awake before, when it averaged 80."
    static func dipLine(_ d: NightHeartRate.Dip) -> String {
        let hours = max(1, Int(d.awakeHours.rounded()))
        if d.percentLower >= 0 {
            return String(localized: "\(d.percentLower)% lower than in the \(hours) waking hours before, when it averaged \(d.awakeBpm).")
        }
        return String(localized: "\(-d.percentLower)% higher than in the \(hours) waking hours before, when it averaged \(d.awakeBpm).")
    }
}
#endif
