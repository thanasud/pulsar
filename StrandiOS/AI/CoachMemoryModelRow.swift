import SwiftUI
import StrandDesign

/// The download of the coach memory's model (2026-12-12): its size, a button, the progress while it runs and why it
/// stopped, then a way to delete it. Used by the setup and by the coach's memory settings. Android twin:
/// `CoachMemoryModelRow` in `CoachMemoryPage.kt`.
struct CoachMemoryModelRow: View {
    @ObservedObject private var download = CoachMemoryModelDownload.shared
    /// The setup shows only the download, never the delete.
    var allowsDelete = true

    private var sizeText: String {
        ByteCountFormatter.string(fromByteCount: CoachMemoryModelDownload.sizeBytes, countStyle: .file)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if download.isDownloaded {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(StrandPalette.accent)
                        .accessibilityHidden(true)
                    Text("Memory model is on this phone")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                    Spacer(minLength: 8)
                    if allowsDelete {
                        Button("Delete", role: .destructive) { Task { await download.delete() } }
                            .font(StrandFont.subhead)
                    }
                }
            } else if let progress = download.progress {
                ProgressView(value: progress) {
                    Text("Downloading the memory model")
                        .font(StrandFont.subhead).foregroundStyle(StrandPalette.textPrimary)
                }
                .tint(StrandPalette.accent)
                Button("Cancel") { download.cancel() }
                    .font(StrandFont.subhead)
            } else {
                Button { download.start() } label: {
                    Label("Download the memory model (\(sizeText))", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                Text("Downloaded once, best over Wi-Fi. It stays on this phone through app updates and nothing about you is sent.")
                    .font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let failure = download.failure {
                    Text(failure == .checksum
                         ? "The download did not match the expected file and was thrown away. Try again."
                         : "The download did not finish. Try again later.")
                        .font(StrandFont.footnote).foregroundStyle(StrandPalette.statusWarningForeground)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
