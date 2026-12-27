import Foundation
import StrandCore
import StrandTraining

// A planned session as files for other devices and apps (`SessionFile`), in words: which file is for whom, what the
// file says differently from the plan and why one cannot be written. The iPhone shows these rows and Android shows the
// same ones through the core (`sessionFile.offers`). Nobody has opened one of these files on a device yet.
//
// Analysis migration required: no.

struct SessionFileOffer: Codable, Equatable, Identifiable {
    var id: String
    /// Who opens it.
    var title: String
    /// What the file says differently from the plan, or why there is none.
    var line: String?
    var mimeType: String
    var filename: String?
    /// Where it was written; nil when there is no file.
    var path: String?

    var url: URL? { path.map { URL(fileURLWithPath: $0) } }

    /// Every file this session can be, written into `directory`. Call off the main thread. The files hold nothing but
    /// the session: no name, no health data, no key.
    static func write(_ session: StudioSession, profile: AthleteProfile?, poolLengthM: Int, maxHeartRate: Double?,
                      into directory: URL, now: Date) -> [SessionFileOffer] {
        var texts: [String: String] = [:]
        if case .endurance(let endurance) = session.content { name(endurance.steps, into: &texts) }
        return SessionFile.formats(for: session).flatMap { format in
            format.values.compactMap { values -> SessionFileOffer? in
                // A pace has no share in a FIT file, so only a ride has the second one.
                if format == .fit, values == .percent, session.family != .cycling { return nil }
                let options = SessionFile.Options(values: values, name: StudioSessionText.title(session), stepText: texts,
                                                  poolLengthM: poolLengthM, createdAt: Int(now.timeIntervalSince1970),
                                                  populationMaxHeartRate: maxHeartRate)
                var offer = SessionFileOffer(id: "\(format.rawValue)-\(values.rawValue)", title: title(format, values),
                                             mimeType: format.mimeType)
                switch SessionFile.write(session, as: format, profile: profile, options: options) {
                case .failure(let refusal): offer.line = words(refusal, family: session.family)
                case .success(let file):
                    // One folder per file: the two FIT files carry the same name.
                    let folder = directory.appendingPathComponent(offer.id, isDirectory: true)
                    let url = folder.appendingPathComponent(file.filename)
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        try Data(file.bytes).write(to: url, options: .atomic)
                        offer.path = url.path
                        offer.filename = file.filename
                        let notes = SessionFile.Note.allCases.filter(file.notes.contains).map(words)
                        offer.line = notes.isEmpty ? nil : notes.joined(separator: " ")
                    } catch {
                        offer.line = String(localized: "The file could not be written. Try again.")
                    }
                }
                return offer
            }
        }
    }

    private static func name(_ steps: [StudioStep], into texts: inout [String: String]) {
        for step in steps {
            texts[step.id] = StudioStepText.swimDrill(step.cue) ?? StudioStepText.role(step.role, cue: step.cue)
            name(step.children, into: &texts)
        }
    }

    static func title(_ format: SessionFile.Format, _ values: SessionFile.Values) -> String {
        switch (format, values) {
        case (.fit, .absolute): return String(localized: "For Garmin or Wahoo")
        case (.fit, .percent): return String(localized: "For Garmin or Wahoo, as a share of your threshold")
        case (.zwo, _): return String(localized: "For Zwift")
        case (.erg, _): return String(localized: "For trainer software, in watts")
        case (.mrc, _): return String(localized: "For trainer software, as a share of your threshold")
        }
    }

    static func words(_ note: SessionFile.Note) -> String {
        switch note {
        case .valueFromEffort: return String(localized: "Steps without a target got the usual value for their effort.")
        case .targetAsEffort: return String(localized: "Pulse and pace targets became the matching share of your threshold.")
        case .targetLeftOut: return String(localized: "Steps without a readable target have none in the file.")
        case .openStepTimed: return String(localized: "Open steps last \(SessionFile.openStepSeconds / 60) min in the file.")
        case .recoveryAtItsLongest: return String(localized: "Breaks until your pulse is down take their longest time.")
        case .recoveryWithoutLimit: return String(localized: "Breaks end when your pulse is down, without a time limit.")
        case .distanceAsTime: return String(localized: "Distances became the time they take at your planned pace.")
        case .staysAbsolute: return String(localized: "Pace and pulse targets keep their own values.")
        }
    }

    static func words(_ refusal: SessionFile.Refusal, family: PlannedDay.Family) -> String {
        switch refusal {
        case .thresholdMissing:
            switch family {
            case .cycling: return String(localized: "This file needs your threshold power. Add it to your training profile.")
            case .swimming: return String(localized: "This file needs your threshold swim pace. Add it to your training profile.")
            default: return String(localized: "This file needs your threshold pace. Add it to your training profile.")
            }
        case .targetUnreadable: return String(localized: "This file cannot hold one of the pulse or pace targets.")
        case .distanceWithoutPace: return String(localized: "This file counts time, and one distance has no pace to turn into time.")
        case .tooLong: return String(localized: "This session has too many steps for this file.")
        case .notEndurance, .empty, .sportNotInFormat, .valuesNotInFormat:
            return String(localized: "This session cannot be written as this file.")
        }
    }
}
