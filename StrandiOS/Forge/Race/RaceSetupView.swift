#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import StrandCore
import StrandDesign
import StrandTraining

// The race's own questions in five steps (G35, G38): the course, the day, the wearer, the way and the food. The
// finishing time stands above them and changes with every answer. The builder and the race page open the same view.
//
// Analysis migration required: no.

struct RaceSetupView: View {
    @ObservedObject var studio: StudioController
    let goal: StudioGoal
    let setup: StudioSetup
    let followed: Bool
    var step = RaceSetupStep.course
    /// Keeps the answers; the view closes after it, and stays with them when it says false.
    var onSave: (StudioGoal, Int?) async -> Bool
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var draft: RaceSetupDraft?
    @State private var page: RaceFormPage?
    @State private var failed = false
    @State private var choosingFile = false
    @State private var saving = false
    @State private var notSaved = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let page { filled(page) }
                else if failed { Text(String(localized: "This race could not be read. Go back and open it again.")).font(ForgeFont.body).padding(24) }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .background(ForgeColor.canvas.ignoresSafeArea())
            // One short word: the goal's own title is cut off between Cancel and Save in most languages.
            .navigationTitle(String(localized: "Race")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(String(localized: "Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    // Every step can be left out, so the answers can be kept from anywhere.
                    Button(String(localized: "Save")) { save() }.disabled(draft == nil || saving)
                }
            }
        }
        .tint(ForgeColor.trainingAccent)
        .task {
            guard draft == nil else { return }
            draft = await studio.openRace(goal, setup: setup, followed: followed, step: step, repo: repo)
            failed = draft == nil
            page = draft?.page()
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
            if case .success(let url) = result { read(url) }
        }
    }

    @ViewBuilder private func filled(_ page: RaceFormPage) -> some View {
        ProgressView(value: Double(page.step + 1), total: Double(page.steps))
            .tint(ForgeColor.trainingAccent).padding(.horizontal, 16).padding(.top, 4)
            .accessibilityLabel(Text(String(localized: "Step \(page.step + 1) of \(page.steps)")))
        if let p = page.preview { RacePreviewStrip(title: p.title, value: p.value, detail: p.detail).padding(.top, 8) }
        ScrollView { RaceFormView(page: page, apply: apply).padding(16) }
            .id(page.step)
            .scrollDismissesKeyboard(.interactively)
        if notSaved {
            Text("That could not be saved. Nothing was changed.").font(ForgeFont.caption).foregroundStyle(ForgeColor.text)
                .padding(.horizontal, 16)
        }
        RaceStepBar(title: page.done ?? "", onBack: page.step > 0 ? { move(-1) } : nil) {
            if page.step + 1 == page.steps { save() } else { move(1) }
        }
        .allowsHitTesting(!saving)
        .sensoryFeedback(.impact(weight: .light), trigger: page.step)
    }

    private func move(_ by: Int) { draft?.go(by); page = draft?.page() }

    private func apply(_ id: String, _ value: String) {
        if id == "courseFile" { choosingFile = true; return }
        Task {
            guard var d = draft else { return }
            await studio.answer(&d, id, value, repo: repo)
            draft = d
            page = d.page()
        }
    }

    private func read(_ url: URL) {
        Task {
            guard var d = draft else { return }
            let access = url.startAccessingSecurityScopedResource()
            let data = await Task.detached { try? Data(contentsOf: url) }.value
            if access { url.stopAccessingSecurityScopedResource() }
            await studio.addCourse(data ?? Data(), name: url.lastPathComponent, to: &d, repo: repo)
            draft = d
            page = d.page()
        }
    }

    private func save() {
        guard let draft, !saving else { return }
        saving = true
        notSaved = false
        Task {
            if await onSave(draft.finished, draft.powerW) { dismiss() } else { notSaved = true; saving = false }
        }
    }
}

/// The shoe garage (G14): each pair with its distance, and which pair a run was done in.
struct RaceShoesView: View {
    @ObservedObject var studio: StudioController
    @EnvironmentObject private var repo: Repository
    @State private var page: RaceFormPage?
    @State private var open: String?
    @State private var deleting: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if let page { RaceFormView(page: page, apply: apply) } else { ForgeLinesLoading(lines: 4).forgeCard() }
            }
            .padding(16)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task { page = await studio.shoesPage(open: open, repo: repo) }
        .confirmationDialog(String(localized: "Delete these shoes?"), isPresented: Binding { deleting != nil } set: { if !$0 { deleting = nil } },
                            titleVisibility: .visible, presenting: deleting) { id in
            Button(String(localized: "Delete"), role: .destructive) { send(id, "") }
        } message: { _ in Text(String(localized: "Their distance goes with them. Your runs stay.")) }
    }

    private func apply(_ id: String, _ value: String) {
        if id.hasPrefix("delete.") { deleting = id } else { send(id, value) }
    }

    private func send(_ id: String, _ value: String) {
        Task {
            open = await studio.answerShoes(id, value, open: open, repo: repo)
            page = await studio.shoesPage(open: open, repo: repo)
        }
    }
}

/// The sweat test (G16): weight before and after, what was drunk, and what it says for the race.
struct RaceSweatView: View {
    @ObservedObject var studio: StudioController
    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var form: SweatForm?
    @State private var last: SavedSweatTest?
    @State private var error: String?

    private var page: RaceFormPage? {
        guard var p = form?.page(last: last) else { return nil }
        p.error = error
        return p
    }

    var body: some View {
        VStack(spacing: 0) {
            if let page {
                if let p = page.preview { RacePreviewStrip(title: p.title, value: p.value, detail: p.detail) }
                ScrollView { RaceFormView(page: page, apply: apply).padding(16) }
                RaceStepBar(title: page.done ?? "") { save() }
            } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard form == nil else { return }
            last = await studio.lastSweatTest(repo: repo)
            form = SweatForm(weightKg: await repo.studioLatestWeightKg())
        }
    }

    private func apply(_ id: String, _ value: String) {
        error = nil
        if id == "deleteLast", let gone = last {
            Task { await studio.deleteSweat(gone.id, repo: repo); last = await studio.lastSweatTest(repo: repo) }
        } else { form?.apply(id, value) }
    }

    private func save() {
        guard let form else { return }
        Task {
            if await studio.saveSweat(form, repo: repo) { dismiss() }
            else { error = String(localized: "These numbers do not fit together. Check the weights and the time.") }
        }
    }
}
#endif
