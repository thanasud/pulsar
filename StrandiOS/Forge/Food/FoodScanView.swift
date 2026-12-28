#if os(iOS)
import SwiftUI
import VisionKit
import StrandCore
import StrandImport

/// Scanning a product: the barcode on the phone (VisionKit), then the wearer's own foods, the downloaded packs,
/// Open Food Facts online when allowed, and otherwise the nutrition label in a form the wearer checks.
struct FoodScanView: View {
    let found: (FoodItem) -> Void

    /// Why a scanned product ends in the label form.
    enum Missing { case unknown, offline, onlineOff }
    enum Stage: Equatable { case scanning, looking(String), label(String?, Missing?) }

    @EnvironmentObject private var repo: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var stage: Stage = .scanning
    @State private var manualCode = ""
    @State private var lookup: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .scanning:
                    VStack(spacing: 0) {
                        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                            FoodBarcodeScanner(onCode: lookUp).frame(maxHeight: .infinity)
                        } else {
                            ContentUnavailableView("Scanner not available", systemImage: "barcode.viewfinder",
                                                   description: Text("Type the number under the barcode instead."))
                        }
                        HStack {
                            TextField("Barcode number", text: $manualCode).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                            Button("Look up", action: lookUpManual).disabled(manualCode.count < 6)
                        }
                        .padding(16)
                        Button("Enter a label without barcode", action: labelWithoutBarcode).padding(.bottom, 16)
                    }
                case .looking(let code):
                    ProgressView("Looking up \(code)").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .label(let code, let missing):
                    FoodLabelForm(barcode: code, note: missing.map(note),
                                  lookAgain: missing == .offline ? { if let code { look(code) } } : nil, saved: found)
                }
            }
            .navigationTitle(isNewFood ? "New food" : "Scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) }
                if stage != .scanning, !isNewFood {
                    ToolbarItem(placement: .primaryAction) { Button("Scan again", action: scanAgain) }
                }
            }
        }
    }

    /// A label typed with no barcode is a new food, not a scan.
    private var isNewFood: Bool {
        if case .label(nil, nil) = stage { return true }
        return false
    }

    private func close() {
        lookup?.cancel()
        dismiss()
    }

    private func scanAgain() {
        lookup?.cancel()
        stage = .scanning
    }

    private func note(_ missing: Missing) -> LocalizedStringKey {
        switch missing {
        case .unknown: return "This product is not known yet. Fill in its label once and it is kept."
        case .offline: return "Open Food Facts could not be reached. Look it up again, or fill in the label."
        case .onlineOff: return "Not among your foods, and online lookup is off. Fill in the label."
        }
    }

    private func lookUpManual() { lookUp(manualCode) }
    private func labelWithoutBarcode() { stage = .label(nil, nil) }

    private func lookUp(_ code: String) {
        let digits = code.filter(\.isNumber)
        guard digits.count >= 6, stage == .scanning else { return }
        look(digits)
    }

    /// Ends in the found product or in the label form with the reason, never in a spinner that stays. A lookup
    /// left behind by "Scan again" or Close changes nothing any more.
    private func look(_ digits: String) {
        stage = .looking(digits)
        lookup?.cancel()
        lookup = Task {
            var missing: Missing? = .unknown
            if let store = await repo.storeHandle() {
                var item = await FoodLibrary.item(store: store, barcode: digits)
                if item == nil, !FoodProductDataPrefs.looksUpOnline {
                    missing = .onlineOff
                } else if item == nil {
                    do {
                        if let online = try await FoodOnline.product(barcode: digits, language: FoodProductDataPrefs.language) {
                            item = await FoodLibrary.preferKept(store: store, [online]).first ?? online
                        }
                    } catch { missing = .offline }
                }
                guard !Task.isCancelled else { return }
                if let item { found(item); return }
            } else {
                missing = nil
            }
            guard !Task.isCancelled else { return }
            stage = .label(digits, missing)
        }
    }
}
#endif
