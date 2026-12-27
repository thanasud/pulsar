// The About card of Settings and the iPhone diagnostics rows, split out of SettingsView.swift.
// Members are internal so the page in SettingsView.swift reaches them.

import SwiftUI
import StrandCore
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UIKit
#endif
import UniformTypeIdentifiers
import PhotosUI
import StrandDesign
import StrandAnalytics
import WhoopStore
import StrandTraining
import WhoopProtocol

extension SettingsPageContent {
    // MARK: - About

    /// The real marketing version straight from the bundle (CFBundleShortVersionString, set from
    /// project.yml MARKETING_VERSION), so the About pill can never go stale the way a hand-edited
    /// Swift constant can. Mirrors how Android's pill reads BuildConfig.VERSION_NAME. Falls back to
    /// the hand-maintained changelog version only if the Info.plist key is somehow missing.
    var bundleVersionString: String { UpdateWatch.installedVersion }

    var aboutCard: some View {
        // The page already says "About", so the card carries no head row of its own (unslop 2026-12-18): with the
        // blurb hidden the new design draws no "About ⓘ" row above the version.
        SettingsSection(
            icon: "info.circle.fill",
            title: "About",
            blurb: "NOOP: all your data, none of the cloud.",
            forgeBlurbHidden: true
        ) {
            // Every child is a row of its own, so the new design's list draws the hairlines between them and the
            // links, What's new and the update check read as one kind of row (unslop 2026-12-18).
            Group {
                // The app's own name, as the onboarding and the home screen give it (design review 2026-11-28).
                VStack(alignment: .leading, spacing: NoopMetrics.space1) {
                    HStack(spacing: 10) {
                    Text(verbatim: "Pulsar")
                            .font(StrandFont.title2)
                            .foregroundStyle(StrandPalette.textPrimary)
                            .lineLimit(1)
                            .fixedSize()
                        StatePill("v\(bundleVersionString)", tone: .neutral, showsDot: false)
                    }
                    // Which BUILD this is (#47). The pill above is the release train, which every testing
                    // build of a version shares; this is the commit and the date the testing build was made
                    // from, so a screenshot of this row and a strap log from the same install agree. Only
                    // shown when the build was stamped — see LiveState.buildStamp.
                    // The stamp alone, with no label: it is an identifier to read back to us, it sits
                    // directly under the version it belongs to, and a word in front of it would be one more
                    // string in every catalogue. Only stamped builds show the row at all, which every CI
                    // build is; one built from a working copy has nothing honest to put here.
                    // A testing build also says, in words, which day it is from: the stamp alone did not tell a
                    // tester that the build they kept was older than the release that fixed their bug (2026-12-19).
                    if let age = BuildAge.reading() {
                        BuildAgeLine(reading: age)
                    }
                    if let stamp = LiveState.buildStamp {
                        Text(verbatim: stamp)
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textTertiary)
                            .textSelection(.enabled)
                    }
                }

                Button {
                    presentedSheet = .whatsNew
                } label: {
                    AboutRowLabel(symbol: "sparkles", title: Text("What's new"))
                }
                .buttonStyle(LiquidPressStyle())

                // The credits and licences: NOOP and NOOP Forge first, then everything else inside the app.
                Button {
                    presentedSheet = .acknowledgements
                } label: {
                    AboutRowLabel(symbol: "doc.text.magnifyingglass", topic: .journal, title: Text("Acknowledgements"),
                                  subtitle: Text("Third-party content NOOP uses under its own licence."))
                }
                .buttonStyle(LiquidPressStyle())
                .accessibilityLabel("Acknowledgements")

                // What was checked against a sleep lab and what was not (wave 2, "How accurate is Forge?").
                Button {
                    presentedSheet = .accuracy
                } label: {
                    // What a sleep lab checked: the sleep topic.
                    AboutRowLabel(symbol: "checkmark.seal", topic: .sleep, title: Text("How accurate is Forge?"),
                                  subtitle: Text("What was checked in a sleep lab and what was not."))
                }
                .buttonStyle(LiquidPressStyle())

                // Check for updates — a single, user-initiated read of GitHub's public releases API.
                // No background polling, no auto-update; sends nothing about you, just reads the version.
                Button {
                    // Compare the ACTUAL installed bundle version against GitHub's latest, not the
                    // hand-maintained AppChangelog.currentVersion (which drifts stale and told v7
                    // users they were behind, #697-adjacent). Mirrors Android's BuildConfig check.
                    updateChecker.check(currentVersion: bundleVersionString)
                } label: {
                    AboutRowLabel(symbol: "arrow.triangle.2.circlepath", title: Text("Check for updates"),
                                  subtitle: updateCheckStatus,
                                  subtitleColor: updateChecker.state == .failed
                                      ? StrandPalette.statusWarningForeground : StrandPalette.textSecondary,
                                  trailing: updateChecker.state == .checking ? .progress : .empty)
                }
                .buttonStyle(LiquidPressStyle())
                .disabled(updateChecker.state == .checking)

                // #1659: the automatic half. iOS cannot auto-update a sideloaded build at all — no API
                // lets an app install or re-sign an .ipa — so noticing and saying so is the whole of
                // what is possible. ON by default, because a sideloaded app has no store to tell the
                // user anything and a setting nobody finds is the feature not existing; switching it
                // off here stops the request entirely. See UpdateAvailability.defaultEnabled.
                // Its line is the page's one word on what the check sends: the second paragraph that
                // repeated it for the manual check is gone (unslop 2026-12-18).
                Toggle(isOn: $autoCheckUpdates) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Check automatically")
                            .font(SettingsRowFont.value)
                            .foregroundStyle(StrandPalette.textPrimary)
                        Text("Once a day, NOOP asks GitHub for the latest version number and puts a note in your Inbox if there's a newer one. Nothing about you is sent, and it never installs anything.")
                            .font(StrandFont.footnote)
                            .foregroundStyle(StrandPalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(StrandPalette.accent)

                // Update available: show what's new, with a download straight to the release.
                if case .available(let v, let url, let notes) = updateChecker.state {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Version \(v) is available")
                                .font(SettingsRowFont.value)
                                .foregroundStyle(StrandPalette.textPrimary)
                            Spacer()
                            UpdateDownloadButton(url: url)
                        }
                        if !notes.isEmpty {
                            ScrollView {
                                Text(notes)
                                    .font(StrandFont.footnote)
                                    .foregroundStyle(StrandPalette.textSecondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            #if os(iOS)
                            // #697/#horizontal-swipe parity, see ScreenScaffold.
                            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                            #endif
                            .frame(maxHeight: 150)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StrandPalette.surfaceInset,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(StrandPalette.accent.opacity(0.3), lineWidth: 1)
                    )
                }
            }

            Group {
                // Project home — NOOP's code, releases, issues and wiki live on GitHub.
                Link(destination: ProjectLinks.repository) {
                    // Documentation too, but Acknowledgements holds brown on this page; blue is free.
                    AboutRowLabel(symbol: "chevron.left.forwardslash.chevron.right", hue: .blue, title: Text("Project home & source"),
                                  subtitle: Text("GitHub: code, releases, issues and the wiki."), trailing: .external)
                }
                .accessibilityLabel("Project home and source code on GitHub")

                // Optional donation link (Ko-fi). A plain browser link: no card, no prompt, no request.
                Link(destination: ProjectLinks.support) {
                    AboutRowLabel(symbol: "cup.and.saucer.fill", title: Text("Support the project"),
                                  subtitle: Text("Optional: buy a coffee on Ko-fi. NOOP stays free either way."),
                                  trailing: .external)
                }
                .accessibilityLabel("Support the project on Ko-fi")

                Text("A standalone companion for your WHOOP. Everything stays on this device: your history, your live stream, your numbers. Nothing is uploaded. NOOP is an independent, experimental project, not the WHOOP app.")
                    .font(StrandFont.subhead)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)

                // Medical disclaimer
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(StrandPalette.statusWarningForeground)
                        .font(.system(size: 13))
                        .accessibilityHidden(true)
                    Text("NOOP is not a medical device. It is for informational and personal-insight purposes only and is not intended to diagnose, treat, cure or prevent any condition. Talk to a clinician for medical advice.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StrandPalette.surfaceInset,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(StrandPalette.statusWarning.opacity(0.25), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text("Built on").strandOverline()
                    attribution(repo: "johnmiddleton12/my-whoop", note: String(localized: "WHOOP 4.0 protocol"))
                    attribution(repo: "b-nnett/goose", note: String(localized: "WHOOP 5.0 protocol"))
                    Text("Open-source BLE reverse-engineering work. Thank you.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .padding(.top, 2)
                }
            }
        }
    }

    /// The line under "Check for updates": what the last check found, or nothing before the first one.
    var updateCheckStatus: Text? {
        switch updateChecker.state {
        case .checking: return Text("Checking…")
        case .upToDate(let v): return Text("You're on the latest (\(v)).")
        case .failed: return Text("Couldn't check. Try again.")
        case .idle, .available: return nil
        }
    }
    func attribution(repo: String, note: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(StrandPalette.textTertiary)
                .accessibilityHidden(true)
            Text(repo)
                .font(StrandFont.mono(12))
                .foregroundStyle(StrandPalette.textPrimary)
            Text("· \(note)")
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - iOS reality & diagnostics (iOS-only)

    #if os(iOS)
    /// A tappable row (mirroring "How your scores work") that opens the environment-diagnostics sheet.
    var iosDiagnosticsRow: some View {
        Button {
            presentedSheet = .diagnostics
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "stethoscope")
                    .appleInspiredMenuIcon("testCentre")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Diagnostics")
                        .font(SettingsRowFont.title)
                        .foregroundStyle(StrandPalette.textPrimary)
                    Text("Device, iOS build, Data Protection and sideload status.")
                        .font(StrandFont.footnote)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("Diagnostics")
    }

    /// Calm, honest "what to expect running NOOP on iPhone" callout — sideloading reality, re-sign
    /// cadence, the unlock-after-reboot (#222) note, background-BLE limits, and beta-iOS caveat. Surfaces
    /// the live sideload-cert expiry when we can read it, with a gentle warning under ~3 days.
    var iphoneExpectations: some View {
        let diag = IOSDiagnostics.capture()
        let expiry = diag.expiryDaysRemaining()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "iphone.gen3")
                    .appleInspiredMenuIcon("deviceSetup")
                    .accessibilityHidden(true)
                Text("Using NOOP on iPhone")
                    .font(StrandFont.subhead.weight(.semibold))
                    .foregroundStyle(StrandPalette.textPrimary)
            }

            ForEach(iphoneExpectationTexts, id: \.self) { iphoneExpectationLine($0) }

            if let days = expiry {
                let warning = days <= 3
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: warning ? "exclamationmark.triangle.fill" : "clock.badge.checkmark")
                        .font(.system(size: 13))
                        .foregroundStyle(warning ? StrandPalette.statusWarningForeground : StrandPalette.textTertiary)
                        .accessibilityHidden(true)
                    Text(expiryMessage(days))
                        .font(StrandFont.footnote)
                        .foregroundStyle(warning ? StrandPalette.statusWarningForeground : StrandPalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StrandPalette.surfaceInset,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(StrandPalette.hairline, lineWidth: 1)
        )
    }

    var iphoneExpectationTexts: [String] {
        [
            String(localized: "This is a sideloaded build, installed outside the App Store. It needs re-signing periodically: roughly every 7 days on a free Apple ID, about a year on a paid developer account."),
            String(localized: "After your iPhone reboots, unlock it once. Until you do, iOS keeps NOOP's files locked (Data Protection), so new history can't be written or synced."),
            String(localized: "Background Bluetooth has OS limits: iOS may pause NOOP when it's not in the foreground, so keep it open while syncing a fresh strap."),
            String(localized: "On a beta version of iOS, things can break that work on the release build."),
        ]
    }

    var iphoneExpectationParagraphs: String { iphoneExpectationTexts.joined(separator: "\n\n") }

    /// The new design's rows: the report, the expectations behind their info symbol and, when it can be
    /// read, when the signature runs out. That date stays in sight.
    @ViewBuilder
    var iphoneForgeRows: some View {
        Button { presentedSheet = .diagnostics } label: {
            // A report of the device, not the heart: grey, as nothing else fits on the Help page.
            SettingsLinkLabel(icon: SettingsIcon("stethoscope", topic: .neutral), title: Text("Diagnostics"),
                              info: Text("Device, iOS build, Data Protection and sideload status, for bug reports."))
        }
        .buttonStyle(.plain)
        // A device row, but "About Apple Watch data" holds blue on the Help page; teal is free.
        SettingsRowLabel(icon: SettingsIcon("iphone", hue: .teal), title: Text("Using NOOP on iPhone"),
                         info: Text(verbatim: iphoneExpectationParagraphs))
        if let days = IOSDiagnostics.capture().expiryDaysRemaining() {
            Text(expiryMessage(days))
                .font(StrandFont.footnote)
                .foregroundStyle(days <= 3 ? StrandPalette.statusWarningForeground : StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func expiryMessage(_ days: Int) -> String {
        if days < 0 {
            let expired = -days
            return expired == 1
                ? String(localized: "This sideloaded build expired 1 day ago. Re-sign it to keep it running.")
                : String(localized: "This sideloaded build expired \(expired) days ago. Re-sign it to keep it running.")
        }
        return days == 1
            ? String(localized: "This sideloaded build expires in 1 day. Re-sign to keep it running.")
            : String(localized: "This sideloaded build expires in \(days) days. Re-sign to keep it running.")
    }

    func iphoneExpectationLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "circle.fill")
                .font(.system(size: 4))
                .foregroundStyle(StrandPalette.textTertiary)
                .padding(.top, 6)
                .accessibilityHidden(true)
            Text(text)
                .font(StrandFont.footnote)
                .foregroundStyle(StrandPalette.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
    #endif
}

/// One row of the About card: a plain symbol in its topic's colour (no coloured square, menu colours 2026-12-18), the
/// title over an optional line, and at the end a chevron, the arrow of a link that leaves the app, a spinner while
/// something runs, or nothing (`empty`). Every subtitle is left aligned, also inside a `Link`, which centres by default.
struct AboutRowLabel: View {
    enum TrailingMark { case chevron, external, progress, empty }

    let symbol: String
    /// The symbol's topic or explicit hue where the symbol alone does not say it (`SettingsIcon`).
    var topic: MenuTopic? = nil
    var hue: AppleInspiredColorRole? = nil
    let title: Text
    var subtitle: Text? = nil
    var subtitleColor: Color = StrandPalette.textSecondary
    var trailing: TrailingMark = .chevron

    var body: some View {
        HStack(spacing: SettingsListMetrics.gap) {
            SettingsTile(icon: SettingsIcon(symbol, topic: topic, hue: hue))
            VStack(alignment: .leading, spacing: 1) {
                title
                    .font(SettingsRowFont.title)
                    .foregroundStyle(StrandPalette.textPrimary)
                if let subtitle {
                    subtitle
                        .font(StrandFont.footnote)
                        .foregroundStyle(subtitleColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            switch trailing {
            case .chevron, .external:
                Image(systemName: trailing == .external ? "arrow.up.right" : "chevron.right")
                    .font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
                    .accessibilityHidden(true)
            case .progress:
                ProgressView().controlSize(.small)
            case .empty:
                EmptyView()
            }
        }
        .contentShape(Rectangle())
    }
}
