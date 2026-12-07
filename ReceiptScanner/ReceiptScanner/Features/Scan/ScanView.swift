import SwiftUI
import UniformTypeIdentifiers
import SwiftData
import ReceiptParsing

struct ScanView: View {
    @State private var viewModel = ScannerViewModel()
    @State private var isFileImporterPresented = false
    @State private var isCameraPresented = false
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                hero
                actions
                howItWorks
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Scan")
        .overlay {
            if viewModel.isScanning { scanningCard }
        }
        .animation(.easeInOut(duration: 0.2), value: viewModel.isScanning)
        .navigationDestination(isPresented: isReviewPresented) {
            ReceiptReviewView(
                viewModel: viewModel,
                onSave: saveReceipt,
                onRetake: retake
            )
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.pdf],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { viewModel.importPDF(from: url) }
            case .failure(let error):
                viewModel.errorMessage = error.localizedDescription
            }
        }
        .alert("Scan Failed", isPresented: Binding(
            get: { viewModel.errorMessage != nil && viewModel.parsedReceipt == nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .sheet(isPresented: $isCameraPresented) {
            CameraScannerView(isPresented: $isCameraPresented) { capturedImage in
                viewModel.processImage(capturedImage)
            } didFinishWithError: { error in
                viewModel.errorMessage = error.localizedDescription
            }
            .ignoresSafeArea()
        }
    }

    // Leaving the review screen (Discard, or Save completing) clears the scan.
    private var isReviewPresented: Binding<Bool> {
        Binding(
            get: { viewModel.parsedReceipt != nil && !viewModel.isScanning },
            set: { if !$0 { viewModel.reset() } }
        )
    }

    // MARK: - Sections

    private var hero: some View {
        HStack(spacing: 16) {
            Image(systemName: "doc.text.viewfinder")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(Color.scanPrimaryAction)
                .padding(14)
                .background(Color.scanPrimaryAction.opacity(0.1), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Scan a Receipt")
                    .font(.title3.bold())
                // Not .secondary: gray subheadline on the card fails the
                // contrast audit.
                Text("Read and checked entirely on your device.")
                    .font(.subheadline)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var actions: some View {
        VStack(spacing: 12) {
            // Plain tappable views, not Button: on this OS, Button (any
            // style) renders its fill through an automatic translucent
            // material that washes out in Dark Mode, which fails contrast
            // regardless of the color passed in. A plain view + tap
            // gesture keeps the fill exactly the color we specify.
            ActionTile(title: "Scan Document", systemImage: "camera.viewfinder", isPrimary: true) {
                isCameraPresented = true
            }
            ActionTile(title: "Select PDF from Files", systemImage: "doc.badge.plus", isPrimary: false) {
                isFileImporterPresented = true
            }

            #if DEBUG
            // Test-only seam: lets a UI test drive the scan review/save flow
            // through real OCR and parsing, without a real camera or the
            // system file picker — both of which XCUITest can't reliably
            // drive. #if DEBUG keeps this out of release builds entirely;
            // the launch-argument check is a second, independent gate.
            if ProcessInfo.processInfo.arguments.contains("-ui-testing") {
                Button("Feed Test PDF") {
                    if let data = UITestFixtures.sampleReceiptPDFData() {
                        viewModel.processPDF(data: data)
                    } else {
                        viewModel.errorMessage = "The UI test PDF fixture is missing."
                    }
                }
                .accessibilityIdentifier("feedTestPDFButton")
            }
            #endif
        }
        // Plain views + onTapGesture don't respond to .disabled(), unlike
        // Button, so scanning state is applied explicitly.
        .allowsHitTesting(!viewModel.isScanning)
        .opacity(viewModel.isScanning ? 0.4 : 1.0)
    }

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("How it works").font(.headline)
            StepRow(systemImage: "text.viewfinder", title: "Recognize", detail: "Text is grouped into rows, even on skewed photos.")
            StepRow(systemImage: "checkmark.seal", title: "Verify", detail: "Item prices are checked against the subtotal.")
            StepRow(systemImage: "hand.tap", title: "Fix", detail: "Tap a wrong price to pick one from nearby rows.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var scanningCard: some View {
        ZStack {
            Color.black.opacity(0.2).ignoresSafeArea()
            VStack(spacing: 16) {
                ProgressView().controlSize(.large)
                Text("Reading receipt…").font(.headline)
                Button(role: .cancel) {
                    viewModel.cancelScan()
                } label: {
                    Text("Cancel").foregroundStyle(.primary)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("cancelScanButton")
            }
            .padding(28)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .transition(.opacity)
    }

    // MARK: - Actions

    private func retake() {
        viewModel.reset()
        // Let the review screen finish popping before presenting the
        // camera, or the sheet presentation is dropped mid-transition.
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            isCameraPresented = true
        }
    }

    private func saveReceipt(_ parsed: ParsedReceipt) {
        let newReceipt = Receipt(storeName: parsed.storeName, receiptDate: parsed.date, subtotal: parsed.subtotal, total: parsed.total, tax: parsed.tax, rawText: viewModel.recognizedText)
        // Insert before wiring the relationship so items are registered with
        // the same context, and record line order — SwiftData does not
        // preserve relationship array order.
        modelContext.insert(newReceipt)
        for (index, item) in parsed.items.enumerated() {
            newReceipt.items.append(ScannedItem(name: item.name, itemNumber: item.itemNumber, price: item.price, discount: item.discount, sortOrder: index))
        }
        do {
            try modelContext.save()
            viewModel.reset()
        } catch {
            modelContext.rollback()
            viewModel.errorMessage = "Could not save receipt: \(error.localizedDescription)"
        }
    }
}

private struct ActionTile: View {
    let title: String
    let systemImage: String
    let isPrimary: Bool
    let action: () -> Void

    var body: some View {
        Label(title, systemImage: systemImage)
            .font(isPrimary ? .headline : .body.weight(.medium))
            .foregroundStyle(isPrimary ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: isPrimary ? 54 : 48)
            .background(
                isPrimary ? Color.scanPrimaryAction : Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .onTapGesture(perform: action)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

private struct StepRow: View {
    let systemImage: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Color.scanPrimaryAction)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                // Primary rather than .secondary: gray subheadline text on the
                // grouped card background fails the contrast audit.
                Text(detail).font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
