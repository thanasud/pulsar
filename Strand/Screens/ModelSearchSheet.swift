import SwiftUI
import StrandDesign

/// Search the provider's catalogue or type an ID it hasn't listed yet.
struct ModelSearchSheet: View {
    let acceptsModel: (String) -> Bool
    let models: [String]
    let selected: String
    @Binding var selection: String
    var canReset = false
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [String] {
        guard !query.isEmpty else { return models }
        let q = query.lowercased()
        return models.filter { $0.lowercased().contains(q) }
    }

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var offersTypedEntry: Bool {
        acceptsModel(trimmedQuery) && !models.contains(trimmedQuery)
    }

    var body: some View {
        NavigationStack {
            List {
                if canReset && !selection.isEmpty && query.isEmpty {
                    Button("Reset") {
                        selection = ""
                        dismiss()
                    }
                }
                if offersTypedEntry {
                    Section {
                        Button {
                            selection = trimmedQuery
                            dismiss()
                        } label: {
                            Label("Use \"\(query)\"", systemImage: "square.and.pencil")
                        }
                    }
                }
                Section {
                    ForEach(filtered, id: \.self) { candidate in
                        Button {
                            selection = candidate
                            dismiss()
                        } label: {
                            HStack {
                                Text(candidate)
                                    .foregroundStyle(StrandPalette.textPrimary)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                if candidate == selected {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(StrandPalette.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        // `candidate` is a technical model id (not translated); mixing it with a plain
                        // `candidate` branch typed the whole ternary as `String`, which never localizes
                        // even the "selected" suffix — String(localized:) fixes that while leaving the
                        // id itself exactly as typed.
                        .accessibilityLabel(candidate == selected
                                            ? String(localized: "\(candidate), selected") : candidate)
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: Text("Search models"))
            .forgeListBackground()
            .navigationTitle("Choose a model")
            #if !os(macOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}
