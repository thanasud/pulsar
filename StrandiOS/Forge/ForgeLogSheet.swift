#if os(iOS)
import SwiftUI
import PhotosUI
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

/// What the redesign's Log sheet can open. The shell maps each to a screen that already exists, so the
/// sheet only gathers the entry points that were spread over the quick-action menu, Today and More.
enum ForgeLogChoice: Hashable {
    case coachWrite, coachSpeak
    /// A photo for the coach to read (PNG, base64), when the provider can read one.
    case coachPhoto(String)
    case workout, weight, journal, drink, energy, sleep, labMarkers
    /// The fasting timer: the sheet starts or ends the fast itself, the shell then shows it on the Nutrition page.
    case fasting
    /// A live session now, or back to the one running; `workout` adds one that already happened.
    case startWorkout
}

/// The redesign's "Log" sheet (menus 13.8.0): everything that writes something down, and nothing else. Mood and medication
/// with one tap first (`ForgeQuickLogCard`), the forms by subject, then logging through the coach and the journal's sets.
struct ForgeLogSheet: View {
    let onPick: (ForgeLogChoice) -> Void
    /// Whether the coach's provider can read a photo; the Photo button only shows when it can.
    var acceptsPhotos = false
    @EnvironmentObject private var repo: Repository
    @State private var photoItem: PhotosPickerItem?
    @AppStorage(CoachFeaturePrefs.enabledKey) private var coachFeatureEnabled = false
    /// The id of the entry picked last, so the next open offers it again first.
    @AppStorage("forge.logSheet.lastItem") private var lastItemID = ""
    @AppStorage(HydrationStore.enabledKey) private var hydrationEnabled = false
    @State private var waterML: Double?
    /// The journal's one-tap sets ("Morning": creatine, magnesium): one tap enters all of them for today, now.
    @State private var stacks: [JournalStack] = []
    @State private var appliedStack: String?
    @State private var stackFailed = false
    @State private var endingFast: Item?
    /// The quick card already lists the wearer's medication, so Body does not offer it a second time.
    @State private var medicationShown = false
    /// What is happening to the picked photo, or why nothing came of it.
    @State private var photoNote: LocalizedStringKey?
    /// The one fast the core stores, so the entry reads "Start fast" or "End fast".
    @ObservedObject private var fasting = ForgeFastingModel.shared
    @AppStorage(AppleInspiredColorsPrefs.enabledKey) private var colouredIcons = AppleInspiredColorsPrefs.defaultEnabled

    private struct Item: Identifiable {
        /// Stable across languages: the title is translated, this is what the sheet remembers.
        let id: String
        let choice: ForgeLogChoice
        let title: String
        let systemImage: String
        /// The symbol's colour: its topic's hue, or a free one where the sheet already shows that colour.
        let hue: AppleInspiredColorRole
    }

    private struct Group: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let items: [Item]
    }

    /// By subject, each entry in its topic's hue. Blood pressure and blood tests open the health records (blood pressure is
    /// one of their paired markers); medication opens the journal, where it is kept. The ids are what older versions stored
    /// as the last entry, so they stay.
    private var groups: [Group] {
        [
            Group(id: "training", title: "Training", items: [
                Item(id: "startWorkout", choice: .startWorkout, title: String(localized: "Start workout"), systemImage: "figure.run", hue: MenuTopic.training.role),
                Item(id: "workout", choice: .workout, title: String(localized: "Past workout"), systemImage: "clock", hue: MenuTopic.training.role),
            ]),
            Group(id: "food", title: "Food and drink", items: [
                Item(id: "food", choice: .energy, title: String(localized: "Food"), systemImage: "fork.knife", hue: MenuTopic.food.role),
                Item(id: "fasting", choice: .fasting,
                     title: fasting.running == nil ? String(localized: "Start fast") : String(localized: "End fast"),
                     systemImage: "timer", hue: MenuTopic.food.role),
            ] + (hydrationEnabled ? [] : [Self.water])),
            Group(id: "body", title: "Body", items: [
                Item(id: "weight", choice: .weight, title: String(localized: "Weight"), systemImage: "scalemass", hue: MenuTopic.body.role),
                Item(id: "bloodPressure", choice: .labMarkers, title: String(localized: "Blood pressure"), systemImage: "heart", hue: MenuTopic.body.role),
            ] + (medicationShown ? [] : [Self.medication]) + [
                Item(id: "records", choice: .labMarkers, title: String(localized: "Blood test"), systemImage: "testtube.2", hue: MenuTopic.body.role),
            ]),
            Group(id: "sleep", title: "Sleep and journal", items: [
                Item(id: "sleep", choice: .sleep, title: AppPages.title(.addSleep), systemImage: "moon", hue: MenuTopic.sleep.role),
                Item(id: "journal", choice: .journal, title: String(localized: "Journal"), systemImage: "book.closed", hue: MenuTopic.journal.role),
            ]),
        ]
    }

    private static var water: Item {
        Item(id: "drink", choice: .drink, title: AppPages.title(.water), systemImage: "drop", hue: MenuTopic.water.role)
    }

    private static var medication: Item {
        Item(id: "medication", choice: .journal, title: String(localized: "Medication"), systemImage: "pills", hue: MenuTopic.body.role)
    }

    /// The entry logged last, offered again first: most days a wearer logs the same thing they did before.
    private var again: Item? {
        (groups.flatMap(\.items) + [Self.water, Self.medication]).first { $0.id == lastItemID }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 12) {
                    Text("Log something").font(.system(.title2, weight: .bold)).foregroundStyle(ForgeColor.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    if let again {
                        Button { pick(again) } label: {
                            Text("Again: \(again.title)")
                                .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
                                .lineLimit(1)
                                .padding(.horizontal, 14).frame(minHeight: 36)
                                .background(Capsule().fill(ForgeColor.fill))
                                .tapArea(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                ForgeQuickLogCard(showsMedication: $medicationShown)
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(group.title).font(ForgeFont.section).foregroundStyle(ForgeColor.text)
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4),
                                  spacing: 12) {
                            ForEach(group.items) { button($0) }
                        }
                        if group.id == "food", hydrationEnabled { waterCounter }
                    }
                }
                if coachFeatureEnabled {
                    Text("Log with the coach").font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
                    HStack(spacing: 0) {
                        coachButton(.coachWrite, "Write", "bubble.left.fill")
                        coachButton(.coachSpeak, "Speak", "mic.fill")
                        if acceptsPhotos {
                            PhotosPicker(selection: $photoItem, matching: .images) {
                                coachIcon("Photo", "camera.fill")
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity)
                        }
                    }
                    if let photoNote {
                        Text(photoNote).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !stacks.isEmpty {
                    Text("Journal sets").font(ForgeFont.section).foregroundStyle(ForgeColor.text).legibleOnPhoto()
                    FlowRows(spacing: 8) {
                        ForEach(stacks, id: \.id) { stack in
                            Button { Task { await apply(stack) } } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: appliedStack == stack.id ? "checkmark.circle.fill" : "square.stack.fill")
                                        .font(.system(.subheadline, weight: .semibold))
                                        .foregroundStyle(ForgeColor.accent)
                                    Text(verbatim: stack.name)
                                        .font(.system(.callout, weight: .medium))
                                        .foregroundStyle(ForgeColor.text)
                                }
                                .padding(.horizontal, 14)
                                .frame(minHeight: 40)
                                .background(Capsule().fill(ForgeColor.fill))
                            }
                            .buttonStyle(.plain)
                            .disabled(appliedStack == stack.id)
                        }
                    }
                    if stackFailed { SaveFailedNote() }
                }
            }
            .padding(20)
            .padding(.top, 8)
        }
        .background(ForgeColor.canvas.ignoresSafeArea())
        .confirmationDialog("End your fast?", isPresented: Binding(get: { endingFast != nil },
                                                                  set: { if !$0 { endingFast = nil } }),
                            titleVisibility: .visible, presenting: endingFast) { item in
            Button("End fast") { pick(item, confirmed: true) }
        }
        .onChange(of: photoItem) { _, item in
            Task { await handlePhoto(item) }
        }
        .task { stacks = (try? await repo.storeHandle()?.journalStacks()) ?? [] }
        .task { await fasting.load(repo: repo) }
        .task(id: hydrationEnabled) {
            guard hydrationEnabled else { return }
            waterML = await repo.hydrationTotal(day: Repository.logicalDayKey(Date()))
        }
    }

    private func button(_ item: Item) -> some View {
        Button { pick(item) } label: {
            VStack(spacing: 6) {
                Image(systemName: item.systemImage)
                    .font(.system(.title3, weight: .semibold))
                    .foregroundStyle(MenuHues.color(item.hue, enabled: colouredIcons))
                    .frame(width: 56, height: 56)
                    .background(Circle().fill(ForgeColor.fill))
                Text(verbatim: item.title)
                    .font(.system(.caption, weight: .medium))
                    .foregroundStyle(ForgeColor.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Enters the set's entries for today at the current time. Its check mark comes only once they are stored.
    private func apply(_ stack: JournalStack) async {
        stackFailed = false
        let day = JournalBookModel.today
        do {
            guard let store = await repo.storeHandle() else { stackFailed = true; return }
            try await JournalBook.apply(stack: stack, store: store, day: day, minuteOfDay: JournalBookModel.minuteNow())
        } catch {
            stackFailed = true
            return
        }
        repo.journalWritten(day: day)
        appliedStack = stack.id
    }

    private func pick(_ item: Item, confirmed: Bool = false) {
        // Ending a fast cannot be taken back, so it is asked once.
        if item.choice == .fasting, fasting.running != nil, !confirmed {
            endingFast = item
            return
        }
        if item.choice == .fasting {
            // Starting or ending a fast is no entry to log again; the sheet runs it and the shell shows the clock.
            Task { await fasting.toggle(repo: repo) }
        } else if Self.isALog(item.choice) {
            lastItemID = item.id
        }
        if item.id == "medication" { ForgeJournalView.opensAtMedication = true }
        if item.id == "bloodPressure" { MarkerEditorView.startsWithBloodPressure = true }
        onPick(item.choice)
    }

    /// Starting a workout or writing to the coach is no entry to offer again.
    private static func isALog(_ choice: ForgeLogChoice) -> Bool {
        switch choice {
        case .startWorkout, .coachWrite, .coachSpeak, .coachPhoto:
            return false
        default:
            return true
        }
    }

    /// Water counted in place: the day's total and two taps that add a cup or a bottle, the same amounts and
    /// the same store the water page logs through.
    private var waterCounter: some View {
        HStack(spacing: 12) {
            // The name opens the Water page, for another amount or drink.
            Button { pick(Self.water) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "drop")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(MenuHues.color(MenuTopic.water.role, enabled: colouredIcons))
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(verbatim: AppPages.title(.water)).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                            Image(systemName: "chevron.right").font(.system(.caption2, weight: .semibold))
                                .foregroundStyle(ForgeColor.tertiary).accessibilityHidden(true)
                        }
                        Text("\(waterText) today").font(ForgeFont.caption).monospacedDigit()
                            .foregroundStyle(ForgeColor.secondary)
                            .contentTransition(.numericText())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            addWater("+ Cup", ml: HydrationStore.localCupML)
            addWater("+ Bottle", ml: HydrationGoal.bottleML)
        }
        .frame(minHeight: 52)
        .forgeCard(radius: ForgeRadius.card, padding: 12)
    }

    private var waterText: String {
        Measurement(value: HydrationGoal.litres(fromML: waterML ?? 0), unit: UnitVolume.liters)
            .formatted(.measurement(width: .abbreviated, usage: .asProvided,
                                    numberFormatStyle: .number.precision(.fractionLength(1)))
                .locale(AppLanguage.activeLocale))
    }

    private func addWater(_ title: LocalizedStringKey, ml: Int) -> some View {
        Button {
            Task {
                // Read back the combined total, the figure shown before the tap (imported water included).
                await repo.logHydration(amountMl: ml)
                let total = await repo.hydrationTotal(day: Repository.logicalDayKey(Date()))
                withAnimation(.smooth) { waterML = total }
            }
        } label: {
            Text(title).font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(StrandPalette.metricCyan)
                .padding(.horizontal, 12).frame(minHeight: 36)
                .background(Capsule().fill(StrandPalette.metricCyan.opacity(0.14)))
                .tapArea(4)
        }
        .buttonStyle(.plain)
    }

    private func coachButton(_ choice: ForgeLogChoice, _ title: LocalizedStringKey, _ image: String) -> some View {
        Button { onPick(choice) } label: { coachIcon(title, image) }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
    }

    private func coachIcon(_ title: LocalizedStringKey, _ image: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: image)
                .font(.system(.title3, weight: .semibold))
                .foregroundStyle(ForgeColor.accent)
                .frame(width: 60, height: 60)
                .background(Circle().fill(ForgeColor.fill))
            Text(title).font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.text)
        }
    }

    /// Scales the picked photo down (long side 1024 pt) before it is encoded, so a full-resolution image
    /// is never sent.
    private func handlePhoto(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        photoNote = "Opening the photo…"
        let data = try? await item.loadTransferable(type: Data.self)
        // Decoding and re-encoding a large photo stalls the sheet, so it runs off the main actor.
        let png = await Task.detached(priority: .userInitiated) { () -> String? in
            guard let data, let image = UIImage(data: data) else { return nil }
            let longSide = max(image.size.width, image.size.height)
            let scale = min(1, 1024 / max(longSide, 1))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat.preferred()
            let scaled = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            return scaled.pngData()?.base64EncodedString()
        }.value
        // Cleared, so the same photo can be picked again.
        photoItem = nil
        guard let png else {
            photoNote = "This photo could not be opened. Try another one."
            return
        }
        photoNote = nil
        onPick(.coachPhoto(png))
    }
}

/// Lays chips out left to right and wraps them onto further rows.
struct FlowRows: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
#endif
