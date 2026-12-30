#if os(iOS)
import SwiftUI
import StrandDesign

/// Heart rate, one page in three parts (menus 13.8.0): the day, live now, and beat to beat. They stood on Health as
/// three rows that nobody could tell apart. Only the open part is built, so the strap streams on "Live" alone.
enum ForgeHeartPart: String, Hashable, Codable, CaseIterable, Identifiable {
    case day, live, rhythm

    var id: String { rawValue }
    var title: LocalizedStringKey {
        switch self {
        case .day: return "Day"
        case .live: return "Live"
        case .rhythm: return "Rhythm"
        }
    }
}

struct ForgeHeartPage: View {
    @EnvironmentObject private var repo: Repository
    @State var part: ForgeHeartPart

    /// An Apple Watch sends no beat-to-beat data to screen.
    private var parts: [ForgeHeartPart] {
        repo.activeDeviceIsAppleWatch ? [.day, .live] : ForgeHeartPart.allCases
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $part) {
                ForEach(parts) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Group {
                switch part {
                case .day: FullDayChartView()
                case .live: LiveView()
                case .rhythm: RhythmHost()
                }
            }
            .environment(\.pageInsidePage, true)
        }
        .background(ForgeBackground(tab: .health))
        .navigationTitle(Text("Heart rate"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
