#if os(iOS)
import SwiftUI
import StrandCore
import StrandDesign
import StrandTraining

/// "Save as a file" on a planned endurance session: one row per kind of device or app, each with the share sheet. The
/// files are written on the phone when the sheet opens; nothing leaves it before the wearer shares one. Nobody has
/// opened one on a device yet, so the page says so.
///
/// Analysis migration required: no.
struct SessionFileSheet: View {
    let session: StudioSession
    let profile: AthleteProfile?
    let poolLengthM: Int
    @EnvironmentObject private var people: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State private var offers: [SessionFileOffer]?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Open the session on your bike computer, your watch or your trainer app.")
                        .font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    if let offers {
                        if offers.isEmpty {
                            Text("This session cannot be written as a file.")
                                .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(offers.enumerated()), id: \.element.id) { index, offer in
                                    if index > 0 { Divider().padding(.leading, 16) }
                                    row(offer)
                                }
                            }
                            .forgeCard(padding: 0)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                    }
                    Text("New, please test. No one has opened these files on a device yet.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }
            .background(ForgeColor.canvas.ignoresSafeArea())
            .navigationTitle(Text("Save as a file"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(ForgeColor.trainingAccent)
        .task { await write() }
    }

    @ViewBuilder private func row(_ offer: SessionFileOffer) -> some View {
        if let url = offer.url {
            ShareLink(item: url) { label(offer, ready: true) }
                .buttonStyle(.plain)
                .accessibilityHint(Text("Opens the share sheet"))
        } else {
            label(offer, ready: false)
                .accessibilityElement(children: .combine)
        }
    }

    private func label(_ offer: SessionFileOffer, ready: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: offer.title).font(ForgeFont.body)
                    .foregroundStyle(ready ? ForgeColor.text : ForgeColor.secondary)
                if let line = offer.line {
                    Text(verbatim: line).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .multilineTextAlignment(.leading)
            Spacer(minLength: 8)
            if ready {
                Image(systemName: "square.and.arrow.up").foregroundStyle(ForgeColor.trainingAccent)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func write() async {
        guard offers == nil else { return }
        let session = session, profile = profile, pool = poolLengthM
        let maxHeartRate = people.hrMax > 0 ? Double(people.hrMax) : nil
        let folder = NoopScratch.directory().appendingPathComponent("session-files", isDirectory: true)
        offers = await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: folder)
            return SessionFileOffer.write(session, profile: profile, poolLengthM: pool, maxHeartRate: maxHeartRate,
                                          into: folder, now: Date())
        }.value
    }
}
#endif
