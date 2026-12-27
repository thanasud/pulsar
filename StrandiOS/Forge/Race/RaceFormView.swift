#if os(iOS)
import SwiftUI
import StrandDesign

// The race setup, the shoes and the sweat test share one drawn form: the rows come from the shared code
// (`RaceFormModel`), a tap sends the row's id with a value back.
//
// Analysis migration required: no.

struct RaceFormView: View {
    let page: RaceFormPage
    var apply: (String, String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(page.title).font(.system(.title, design: .rounded, weight: .bold)).foregroundStyle(ForgeColor.text)
                    .accessibilityAddTraits(.isHeader)
                if let lead = page.lead { Text(lead).font(ForgeFont.body).foregroundStyle(ForgeColor.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            if let error = page.error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(ForgeFont.body).foregroundStyle(ForgeColor.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(page.sections) { section($0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func section(_ s: RaceFormSection) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = s.title { Text(title).font(ForgeFont.cardTitle).foregroundStyle(ForgeColor.text).accessibilityAddTraits(.isHeader) }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(s.fields) { f in
                    RaceFormRow(field: f, apply: apply)
                    if f != s.fields.last { Divider().overlay(ForgeColor.separator) }
                }
            }
            .forgeCard(padding: 12)
            if let footer = s.footer {
                Text(footer).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct RaceFormRow: View {
    let field: RaceFormField
    let apply: (String, String) -> Void

    var body: some View {
        Group {
            switch field.kind {
            case .choice: choice
            case .tiles, .chips: options
            case .toggle:
                Toggle(isOn: Binding { field.on } set: { apply(field.id, $0 ? "true" : "false") }) { label }
                    .tint(ForgeColor.trainingAccent)
            case .stepper: stepper
            case .time: DatePicker(selection: time, displayedComponents: .hourAndMinute) { label }
            case .text: RaceTextRow(field: field, apply: apply)
            case .button, .danger: button
            }
        }
        .frame(minHeight: 44)
        .padding(.vertical, 4)
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(field.title).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
            if let d = field.detail, !d.isEmpty { Text(d).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var choice: some View {
        HStack {
            label.frame(minWidth: 88, alignment: .leading)
            Spacer(minLength: 8)
            // A menu of its own: a menu picker breaks a longer value over two lines although the row has the space.
            Menu {
                Picker(field.title, selection: Binding { chosen?.id ?? "" } set: { apply(field.id, $0) }) {
                    ForEach(field.options) { Text($0.title).tag($0.id) }
                }
                .pickerStyle(.inline).labelsHidden()
            } label: {
                HStack(spacing: 4) {
                    Text(chosen?.title ?? "").font(ForgeFont.body).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(ForgeFont.caption)
                }
                .foregroundStyle(ForgeColor.trainingAccent)
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .layoutPriority(1)
            .accessibilityLabel(Text(field.title))
            .accessibilityValue(Text(chosen?.title ?? ""))
        }
    }

    private var chosen: RaceFormField.Option? { field.options.first(where: \.on) }

    private var options: some View {
        VStack(alignment: .leading, spacing: 8) {
            if field.kind == .chips { label }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                ForEach(field.options) { o in
                    Button { apply(field.id, o.id) } label: {
                        Text(o.title).font(.system(.subheadline, weight: o.on ? .semibold : .regular)).foregroundStyle(ForgeColor.text)
                            .multilineTextAlignment(.center).padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(RoundedRectangle(cornerRadius: ForgeRadius.inner).fill(ForgeColor.fill))
                            .overlay(RoundedRectangle(cornerRadius: ForgeRadius.inner)
                                .strokeBorder(o.on ? ForgeColor.trainingAccent : .clear, lineWidth: 2))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(StudioPressStyle())
                    .accessibilityAddTraits(o.on ? .isSelected : [])
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(field.title))
    }

    private var stepper: some View {
        HStack(spacing: 4) {
            label
            Spacer(minLength: 8)
            Text(field.value).font(ForgeFont.rowLabel).monospacedDigit().foregroundStyle(ForgeColor.text)
            step("minus", field.down)
            step("plus", field.up)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(field.title))
        .accessibilityValue(Text(field.value))
        .accessibilityAdjustableAction { direction in
            if let next = direction == .increment ? field.up : field.down { apply(field.id, next) }
        }
    }

    private func step(_ symbol: String, _ next: String?) -> some View {
        Button { if let next { apply(field.id, next) } } label: {
            Image(systemName: symbol).font(.system(.footnote, weight: .bold))
                .foregroundStyle(next == nil ? ForgeColor.tertiary : ForgeColor.text)
                .frame(width: 34, height: 34).background(Circle().fill(ForgeColor.fill)).tapArea(5)
        }
        .buttonStyle(.borderless).disabled(next == nil)
        .buttonRepeatBehavior(.enabled)
    }

    private var time: Binding<Date> {
        Binding {
            let m = Int(field.value) ?? 540
            return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
        } set: { date in
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            apply(field.id, "\((c.hour ?? 9) * 60 + (c.minute ?? 0))")
        }
    }

    /// A row that only shows something has no symbol and does nothing.
    @ViewBuilder private var button: some View {
        if field.kind == .button, field.symbol == nil, field.detail == nil {
            HStack { label; Spacer(minLength: 8); value }.accessibilityElement(children: .combine)
        } else {
            Button { apply(field.id, "") } label: {
                HStack(spacing: 12) {
                    if let s = field.symbol, !s.hasPrefix("chevron") {
                        Image(systemName: s).font(.system(.body, weight: .semibold)).frame(width: 24)
                            .foregroundStyle(field.kind == .danger ? ForgeColor.destructive : ForgeColor.trainingAccent)
                    }
                    if field.kind == .danger {
                        Text(field.title).font(ForgeFont.body).foregroundStyle(ForgeColor.destructive)
                    } else { label }
                    Spacer(minLength: 8)
                    value
                    if let s = field.symbol, s.hasPrefix("chevron") {
                        Image(systemName: s).font(.system(.footnote, weight: .semibold)).foregroundStyle(ForgeColor.tertiary)
                    }
                }
                .multilineTextAlignment(.leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var value: some View {
        if !field.value.isEmpty { Text(field.value).font(ForgeFont.body).monospacedDigit().foregroundStyle(ForgeColor.secondary) }
    }
}

/// A name, sent when the wearer is done with it.
private struct RaceTextRow: View {
    let field: RaceFormField
    let apply: (String, String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(field.title).font(ForgeFont.body).foregroundStyle(ForgeColor.text)
            TextField(field.title, text: $text).multilineTextAlignment(.trailing).focused($focused).submitLabel(.done)
        }
        .onAppear { text = field.value }
        .onChange(of: focused) { _, on in if !on, text != field.value { apply(field.id, text) } }
        .onDisappear { if text != field.value { apply(field.id, text) } }
    }
}

/// The preview that stays in view while the wearer answers: what it is, the big value, one line.
struct RacePreviewStrip: View {
    let title: String
    let value: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary).lineLimit(2)
                if let detail { Text(detail).font(ForgeFont.caption).foregroundStyle(ForgeColor.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(value).font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
                .foregroundStyle(ForgeColor.text).multilineTextAlignment(.trailing)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(ForgeColor.card)
        .animation(.easeOut(duration: 0.2), value: value)
        .accessibilityElement(children: .combine)
    }
}

/// The step's bar at the foot: back as a quiet circle, the one filled button forward.
struct RaceStepBar: View {
    let title: String
    var onBack: (() -> Void)? = nil
    let onNext: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left").font(.system(.headline, weight: .bold)).foregroundStyle(ForgeColor.text)
                        .frame(width: 50, height: 50).background(Circle().fill(ForgeColor.fill)).contentShape(Circle())
                }
                .buttonStyle(StudioPressStyle())
                .accessibilityLabel(Text(String(localized: "Back")))
            }
            Button(action: onNext) {
                Text(title).font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(ForgeColor.onTrainingAccent)
                    .frame(maxWidth: .infinity, minHeight: 50).background(Capsule().fill(ForgeColor.trainingAccent))
                    .contentShape(Capsule())
            }
            .buttonStyle(StudioPressStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}
#endif
