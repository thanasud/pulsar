import SwiftUI
import StrandDesign
import StrandCore

/// What Pulsar is built on, then the third-party content it uses under its own licence, in one place instead
/// of scattered across the screens that happen to use it. Content mirrors `docs/fork/THIRD_PARTY_NOTICES.md` — keep both in
/// sync by hand when a source is added, removed or its rights status changes.
struct AcknowledgementsView: View {
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Pulsar is built on NOOP and NOOP Forge, under the PolyForm Noncommercial License 1.0.0.")
                        .font(StrandFont.subhead)
                        .foregroundStyle(StrandPalette.textSecondary)
                    ForEach(Self.requiredNotices, id: \.self) { notice in
                        Text(verbatim: notice).font(StrandFont.caption)
                    }
                    Link(Self.licenseURL.absoluteString, destination: Self.licenseURL).font(StrandFont.caption)
                }
                ForEach(Acknowledgements.contentEntries, id: \.title) { item in
                    entry(title: item.title, detail: item.detail, link: item.link)
                }
                entry(title: ExerciseDBProviderClient.defaultAttribution,
                      detail: String(localized: "Optional exercise metadata. Provider terms apply; media downloads are separate."),
                      link: ExerciseDBProviderClient.defaultDocumentation)
                ForEach(Self.bundledLicenses) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        entry(title: item.title, detail: item.detail, link: item.link)
                        NavigationLink {
                            LicenseTextView(title: item.title, resource: item.resource)
                        } label: {
                            Text(verbatim: item.fileLabel).font(StrandFont.caption)
                        }
                    }
                }
                entry(title: Acknowledgements.mediaEntry.title, detail: Acknowledgements.mediaEntry.detail)
            }
            .forgeListBackground()
            .navigationTitle(Text("Acknowledgements"))
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: onClose) } }
        }
    }

    /// The two lines the licence asks every copy to pass on, word for word (`LICENSE`). The people whose work went
    /// into NOOP Forge are listed in ATTRIBUTION.md.
    static let requiredNotices = [
        "Required Notice: Copyright 2026 NoopApp",
        "Required Notice: Copyright 2026 DX23876 (NOOP Forge) – https://github.com/DX23876/noop_forge",
    ]
    private static let licenseURL = URL(string: "https://github.com/thanasud/pulsar/blob/main/LICENSE")!

    /// Libraries, models and ported code inside the app whose licence asks for its text to travel with every
    /// copy (`Acknowledgements.bundledLicenses` in StrandCore). Each text ships verbatim in
    /// `Strand/Resources/ThirdParty/` and opens from its row.
    static let bundledLicenses: [BundledLicense] = Acknowledgements.bundledLicenses.map {
        BundledLicense(title: $0.title, detail: $0.detail, link: $0.link, licenseName: $0.licenseName, resource: $0.resource)
    }

    struct BundledLicense: Identifiable {
        let title: String
        let detail: String
        let link: String
        let licenseName: String
        let resource: String
        var id: String { resource }
        /// "MIT · GRDB-LICENSE.txt": the licence and the bundled file, never translated.
        var fileLabel: String { licenseName + " · " + resource + ".txt" }
    }

    private func entry(title: String, detail: String, link: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(StrandFont.subhead.weight(.semibold))
            Text(detail).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            if let link, let url = URL(string: link) {
                Link(link, destination: url).font(StrandFont.caption)
            }
        }
        .padding(.vertical, 2)
    }
}

/// One bundled licence text, shown verbatim.
private struct LicenseTextView: View {
    let title: String
    let resource: String

    private var text: String {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "txt"),
              let body = try? String(contentsOf: url, encoding: .utf8) else { return resource + ".txt" }
        return body
    }

    var body: some View {
        ScrollView {
            Text(verbatim: text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle(Text(verbatim: title))
    }
}
