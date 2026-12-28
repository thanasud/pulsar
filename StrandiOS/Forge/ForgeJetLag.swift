#if os(iOS)
import SwiftUI
@preconcurrency import UserNotifications
import StrandDesign
import StrandAnalytics
import StrandCore
import WhoopStore

// The jet-lag plan (Forge wave 2): Today's card when the phone's zone moved, the plan page with its days, and the
// form for a trip entered ahead. The rules, the plan and the ledger's questions are the core's (`JetLag`,
// `JetLagBook`); Android draws the same from the same answers (`ForgeJetLag.kt`). Only the phone's own time zone is
// read: no location, no network. Analysis migration required: no.

/// The look at the phone's zone and the one notification. Called by Today's card (in front, no notification: the card
/// says it) and by the background refresh (behind, where a notification is the only way to say it).
@MainActor
enum JetLagWatch {
    /// The caffeine log's lead before bedtime (`CaffeineDecay`), so the plan's last coffee matches the caffeine hint.
    static var caffeineLeadMinutes: Int { Int((CaffeineDecay.cutoffLeadHours() * 60).rounded()) }

    static var deviceOffsetMinutes: Int { TimeZone.current.secondsFromGMT() / 60 }

    /// Looks at the zone; with `background`, posts the one notification for a trip detected now, when the ledger lets it.
    static func check(background: Bool, now: Date = Date()) async {
        guard let store = await AppModel.shared?.repo.storeHandle() else { return }
        let book = JetLagBook(store: store)
        let today = Repository.localDayKey(now)
        let nowTs = Int(now.timeIntervalSince1970)
        guard let trip = await book.observe(deviceOffsetMinutes: deviceOffsetMinutes, today: today, now: nowTs),
              background, await book.mayNotify(trip, today: today, now: nowTs) else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "New time zone")
        content.body = String(localized: "Your phone is now \(JetLagText.shift(trip.shiftMinutes)). Forge has a plan for light and sleep to help your body clock follow.")
        VoiceGate.dress(content, .sleepNotices, id: JetLag.pushID(trip), priority: .progress)
        try? await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: JetLag.pushID(trip), content: content, trigger: nil))
    }
}

/// The words both the card and the page use.
enum JetLagText {
    /// "3 hours ahead", "5 h 30 min behind": the shift from home, east ahead.
    static func shift(_ minutes: Int) -> String {
        let hours = abs(minutes) / 60, rest = abs(minutes) % 60
        if minutes >= 0 {
            return rest == 0 ? String(localized: "\(hours) hours ahead") : String(localized: "\(hours) h \(rest) min ahead")
        }
        return rest == 0 ? String(localized: "\(hours) hours behind") : String(localized: "\(hours) h \(rest) min behind")
    }

    /// A clock time from minutes after midnight, in the app's clock format.
    static func clock(_ minute: Int) -> String {
        let m = ((minute % 1_440) + 1_440) % 1_440
        let date = Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        return AppClock.hourMinute(date)
    }

    private static let dayParser: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func date(_ day: String) -> Date? { dayParser.date(from: day) }

    /// "Fri, 18 Dec" in the app's language.
    static func dayLabel(_ day: String) -> String {
        guard let d = date(day) else { return day }
        return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(AppLanguage.activeLocale))
    }

    /// Today's step on one line.
    static func todayLine(_ d: JetLag.Day) -> String {
        String(localized: "Today: daylight \(clock(d.lightStartMinute)) to \(clock(d.lightEndMinute)), keep the light low \(clock(d.dimStartMinute)) to \(clock(d.dimEndMinute)), bed around \(clock(d.bedMinute)).")
    }

    /// What the plan rests on.
    static func basis(_ usual: JetLag.UsualWindow) -> String {
        if usual.nights == 0 {
            return String(localized: "It starts from a standard night, \(clock(usual.bedMinute)) to \(clock(usual.wakeMinute)), because the strap has not seen enough of your nights yet.")
        }
        return String(localized: "It starts from your usual sleep before the trip, \(clock(usual.bedMinute)) to \(clock(usual.wakeMinute)), read from your last \(usual.nights) nights.")
    }

    static var guidance: String {
        String(localized: "General guidance from body clock research on light and sleep timing, not a measurement of your body clock. Times are local time where you are going.")
    }

    static func pace(days: Int) -> String {
        String(localized: "Your body clock moves about an hour a day. This plan moves your sleep from your old time to local time over \(days) days.")
    }
}

// MARK: - Today's card

/// Today's card while a plan day falls on today and the conversation ledger lets it speak: the shift, today's step,
/// the way to the plan and "Not for this trip".
struct ForgeJetLagCard: View {
    @EnvironmentObject private var repo: Repository
    @State private var card: JetLag.Card?
    @State private var declined = false

    var body: some View {
        Group {
            if let card, !declined {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "airplane").font(.system(.footnote, weight: .semibold))
                            .foregroundStyle(ForgeColor.restInk)
                            .accessibilityHidden(true)
                        Text("Time zone change").font(.system(.headline, design: .rounded, weight: .medium))
                            .foregroundStyle(ForgeColor.text)
                    }
                    Text("Day \(card.day.index) of \(card.totalDays): \(JetLagText.shift(card.plan.shiftMinutes)) compared with before.")
                        .font(.system(.subheadline)).foregroundStyle(ForgeColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(JetLagText.todayLine(card.day)).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        NavigationLink(value: ForgeRoute.jetLag) {
                            Text("See the plan").font(.system(.subheadline, weight: .semibold))
                                .frame(minHeight: NoopButtonMetrics.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(ForgeColor.accent)
                        .simultaneousGesture(TapGesture().onEnded { opened(card.plan.trip) })
                        Spacer(minLength: 8)
                        Button { decline() } label: {
                            Text("Not for this trip").font(.system(.subheadline))
                                .frame(minHeight: NoopButtonMetrics.minHitTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(ForgeColor.secondary)
                        .accessibilityHint(Text("Forge stops offering the plan for this trip"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeCard(radius: ForgeRadius.card, padding: 16)
                .transition(.opacity)
            }
        }
        .taskEvenWhileEmpty(id: repo.refreshSeq) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            Task { await load() }
        }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let now = Date()
        let book = JetLagBook(store: store)
        let today = Repository.localDayKey(now)
        let nowTs = Int(now.timeIntervalSince1970)
        await book.observe(deviceOffsetMinutes: JetLagWatch.deviceOffsetMinutes, today: today, now: nowTs)
        let read = await book.card(reader: repo.storeReader(store), today: today, now: nowTs,
                                   caffeineLeadMinutes: JetLagWatch.caffeineLeadMinutes)
        withAnimation(.snappy) { card = read; declined = false }
    }

    private func opened(_ trip: JetLag.Trip) {
        Task {
            guard let store = await repo.storeHandle() else { return }
            await ConversationLedger.Book(store: store).acted(JetLag.cardID(trip))
        }
    }

    private func decline() {
        withAnimation(.snappy) { declined = true }
        Task {
            guard let store = await repo.storeHandle() else { return }
            await JetLagBook(store: store).decline(now: Int(Date().timeIntervalSince1970))
        }
    }
}

// MARK: - The page

/// The plan page: the shift, what it rests on, each day's light, dim hours, bed and wake and last coffee, and the trip's
/// actions. Without a trip, the way to enter one ahead.
struct ForgeJetLagView: View {
    @EnvironmentObject private var repo: Repository
    @State private var loaded = false
    @State private var trip: JetLag.Trip?
    @State private var plan: JetLag.Plan?
    @State private var entering = false
    @State private var confirmRemove = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !loaded {
                    ForgePageLoading(cards: 2)
                } else if let plan, !plan.days.isEmpty {
                    GoalHeroImage(name: "jetLagPlanPhoto")
                        .frame(height: NoopMetrics.tileHeight)
                        .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card))
                    headline(plan)
                    basisCard(plan)
                    ForEach(plan.days, id: \.index) { dayCard($0, today: Repository.localDayKey(Date())) }
                    actions(plan.trip)
                } else if let trip {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(JetLagText.shift(trip.shiftMinutes).capitalizedFirst)
                            .font(ForgeFont.rounded(30, .semibold)).foregroundStyle(ForgeColor.text)
                        Text("Your body clock is off by less than an hour and follows within a day, no plan needed.")
                            .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 4)
                    actions(trip)
                } else {
                    empty
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 32)
        }
        .background(ForgeBackground(tab: .sleep))
        .forgeDetailBar(title: String(localized: "Time zone change"), showsTitle: true)
        .task(id: repo.refreshSeq) { await load() }
        .sheet(isPresented: $entering) {
            ForgeJetLagEntrySheet { destination, start in
                Task { await save(destination: destination, start: start) }
            }
        }
        .confirmationDialog("Remove this trip?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove trip", role: .destructive) { Task { await remove() } }
        }
    }

    private func load() async {
        guard let store = await repo.storeHandle() else { return }
        let book = JetLagBook(store: store)
        let now = Int(Date().timeIntervalSince1970)
        trip = await book.state().trip
        plan = await book.plan(reader: repo.storeReader(store), now: now, caffeineLeadMinutes: JetLagWatch.caffeineLeadMinutes)
        loaded = true
    }

    private func save(destination: Int, start: Date) async {
        guard let store = await repo.storeHandle() else { return }
        await JetLagBook(store: store).planTrip(homeOffsetMinutes: JetLagWatch.deviceOffsetMinutes,
                                                destinationOffsetMinutes: destination,
                                                startDay: Repository.localDayKey(start),
                                                now: Int(Date().timeIntervalSince1970))
        await load()
    }

    private func remove() async {
        guard let store = await repo.storeHandle() else { return }
        await JetLagBook(store: store).removeTrip()
        await load()
    }

    private func decline() async {
        guard let store = await repo.storeHandle() else { return }
        await JetLagBook(store: store).decline(now: Int(Date().timeIntervalSince1970))
        await load()
    }

    // MARK: Parts

    @ViewBuilder private func headline(_ plan: JetLag.Plan) -> some View {
        let today = Repository.localDayKey(Date())
        VStack(alignment: .leading, spacing: 4) {
            Text(JetLagText.shift(plan.shiftMinutes).capitalizedFirst)
                .font(ForgeFont.rounded(30, .semibold)).foregroundStyle(ForgeColor.text)
            Group {
                if let current = plan.days.first(where: { $0.day == today }) {
                    Text("Day \(current.index) of \(plan.days.count) of your plan")
                } else if let first = plan.days.first, first.day > today {
                    Text("Starts \(JetLagText.dayLabel(first.day)), \(plan.days.count) days")
                } else {
                    Text("This plan has ended. Your body clock should be on local time by now.")
                }
            }
            .font(.system(.subheadline, weight: .semibold)).foregroundStyle(ForgeColor.restInk)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func basisCard(_ plan: JetLag.Plan) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(JetLagText.pace(days: plan.days.count)).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
            Text(JetLagText.basis(plan.usual)).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
            Text(JetLagText.guidance).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
    }

    @ViewBuilder private func dayCard(_ d: JetLag.Day, today: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Day \(d.index)").font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text)
                Text(JetLagText.dayLabel(d.day)).font(.system(.subheadline)).foregroundStyle(ForgeColor.secondary)
                Spacer(minLength: 8)
                if d.day == today {
                    ForgeBadge(text: String(localized: "Today"), tone: .neutral)
                }
            }
            step("sun.max", String(localized: "Seek daylight \(JetLagText.clock(d.lightStartMinute)) to \(JetLagText.clock(d.lightEndMinute))"))
            step("moon", String(localized: "Keep the light low \(JetLagText.clock(d.dimStartMinute)) to \(JetLagText.clock(d.dimEndMinute))"))
            step("bed.double", String(localized: "Bed around \(JetLagText.clock(d.bedMinute)), up around \(JetLagText.clock(d.wakeMinute))"))
            if let coffee = d.caffeineCutoffMinute {
                step("cup.and.saucer", String(localized: "If you drink coffee, the last one by \(JetLagText.clock(coffee))"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeCard(radius: ForgeRadius.card, padding: 16)
        .accessibilityElement(children: .combine)
    }

    private func step(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol).font(.system(.subheadline, weight: .semibold))
                .foregroundStyle(ForgeColor.restInk).frame(width: 22)
                .accessibilityHidden(true)
            Text(text).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func actions(_ trip: JetLag.Trip) -> some View {
        ForgeGroup {
            Button { entering = true } label: {
                ForgeRow(systemImage: "airplane", tint: ForgeColor.tabTint(.sleep), title: String(localized: "Plan a different trip"),
                         compact: true, plainMark: true)
            }
            .buttonStyle(.plain)
            if !trip.declined {
                ForgeRowDivider(inset: 56)
                Button { Task { await decline() } } label: {
                    ForgeRow(systemImage: "bell.slash", tint: ForgeColor.tabTint(.sleep),
                             title: String(localized: "Don't offer it for this trip"),
                             subtitle: String(localized: "No card on Today and no notification"),
                             showsChevron: false, compact: true, plainMark: true)
                }
                .buttonStyle(.plain)
            }
            ForgeRowDivider(inset: 56)
            Button { confirmRemove = true } label: {
                ForgeRow(systemImage: "trash", tint: ForgeColor.destructive, title: String(localized: "Remove trip"),
                         showsChevron: false, compact: true, plainMark: true)
            }
            .buttonStyle(.plain)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            // The page's picture, as Forge pages head themselves with a photograph: an airplane window at sunrise,
            // the first morning in a new time zone. Decorative only.
            GoalHeroImage(name: "jetLagHero")
                .frame(height: 200)
                .clipShape(RoundedRectangle(cornerRadius: ForgeRadius.card, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                Text("No trip planned").font(ForgeFont.rounded(30, .semibold)).foregroundStyle(ForgeColor.text)
                Text("Crossing time zones? Enter the time difference and your travel day, and Rhova plans light and sleep day by day from your usual nights. When your phone changes time zone by two hours or more, Rhova offers this by itself.")
                    .font(ForgeFont.body).foregroundStyle(ForgeColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            ForgeChip(title: String(localized: "Plan a trip"), systemImage: "airplane", prominent: true) { entering = true }
            Text(JetLagText.guidance).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
        }
    }
}

// MARK: - Entering a trip

/// The form for a trip ahead: how far ahead or behind the destination is, in half hours, and the travel day.
struct ForgeJetLagEntrySheet: View {
    let onSave: (_ destinationOffsetMinutes: Int, _ start: Date) -> Void
    @Environment(\.dismiss) private var dismiss
    /// The difference to the phone's zone now, in minutes, half-hour steps.
    @State private var difference = 180
    @State private var start = Date()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForgeGroup {
                        Stepper(value: $difference, in: -720...840, step: 30) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Time difference").font(.system(.callout)).foregroundStyle(ForgeColor.text)
                                Text(difference == 0 ? String(localized: "Same time as here")
                                     : String(localized: "\(JetLagText.shift(difference)) of here"))
                                    .font(.system(.footnote)).foregroundStyle(ForgeColor.secondary)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        ForgeRowDivider(inset: 16)
                        DatePicker(selection: $start, in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date) {
                            Text("Travel day").font(.system(.callout)).foregroundStyle(ForgeColor.text)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                    Text("Only the time difference is kept, never where you are going.")
                        .font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary)
                        .padding(.horizontal, 4)
                }
                .padding(16)
            }
            .background(ForgeBackground(tab: .sleep))
            .navigationTitle(Text("Travel"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Make the plan") {
                        onSave(JetLagWatch.deviceOffsetMinutes + difference, start)
                        dismiss()
                    }
                    .disabled(difference == 0)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private extension String {
    /// The first letter upper case, for a phrase used as a headline ("3 hours ahead").
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
#endif
