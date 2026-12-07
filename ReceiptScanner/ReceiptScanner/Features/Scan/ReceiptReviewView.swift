import SwiftUI
import ReceiptParsing

/// Shown after a scan finishes: the parsed result, whether it balances, and
/// the tools to fix it before saving.
struct ReceiptReviewView: View {
    @Bindable var viewModel: ScannerViewModel
    let onSave: (ParsedReceipt) -> Void
    let onRetake: () -> Void

    @State private var isDiscardConfirmationPresented = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if let parsed = viewModel.parsedReceipt {
                content(for: parsed)
            }
        }
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Discard", role: .destructive) { isDiscardConfirmationPresented = true }
            }
        }
        .confirmationDialog("Discard this scan?", isPresented: $isDiscardConfirmationPresented, titleVisibility: .visible) {
            Button("Discard Scan", role: .destructive) { dismiss() }
        }
        .alert("Receipt Still Doesn't Match", isPresented: $viewModel.mismatchUnresolved) {
            Button("Review Manually", role: .cancel) {}
            Button("Save Anyway") {
                if let parsed = viewModel.parsedReceipt { onSave(parsed) }
            }
            Button("Retake Photo", action: onRetake)
        } message: {
            Text("The items couldn't be reconciled with the printed subtotal automatically. You can fix prices by hand, save it as-is, or retake the photo.")
        }
        .alert("Couldn't Save", isPresented: Binding(
            get: { viewModel.errorMessage != nil },
            set: { if !$0 { viewModel.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }

    private func content(for parsed: ParsedReceipt) -> some View {
        List {
            Section {
                SummaryHeader(parsed: parsed)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section {
                statusRow(for: parsed)
            }

            if parsed.items.isEmpty {
                Section("Items") {
                    Text("No line items were recognized.").foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(Array(parsed.items.enumerated()), id: \.element.id) { index, item in
                        itemRow(item, at: index)
                    }
                } header: {
                    Text("Items (\(parsed.items.count))")
                } footer: {
                    Text("If a price is on the wrong item, tap it and choose the right one from the nearby rows. Swipe left to remove a row.")
                }
            }

            Section("Totals") {
                if let subtotal = parsed.subtotal { AmountRow(title: "Subtotal", amount: subtotal) }
                if let tax = parsed.tax { AmountRow(title: "Tax", amount: tax) }
                if let total = parsed.total { AmountRow(title: "Total", amount: total, emphasized: true) }
            }

            Section {
                DisclosureGroup("Recognized Text") {
                    if let image = viewModel.selectedImage {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxHeight: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .accessibilityLabel("Scanned receipt image")
                    }
                    Text(viewModel.recognizedText)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { onSave(parsed) } label: {
                Label("Save to History", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .disabled(viewModel.isRepairing)
            .padding(.horizontal)
            .padding(.vertical, 10)
            .background(.bar)
        }
    }

    // MARK: - Rows

    @ViewBuilder
    private func statusRow(for parsed: ParsedReceipt) -> some View {
        if viewModel.isRepairing {
            HStack(spacing: 12) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checking for misplaced prices…").font(.subheadline.weight(.semibold))
                    Text("Using the on-device model.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(role: .cancel) {
                    viewModel.cancelScan()
                } label: {
                    Text("Cancel").font(.caption).foregroundStyle(.primary)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityIdentifier("cancelRepairButton")
            }
        } else if let difference = parsed.difference, abs(difference) > 0.01 {
            StatusLabel(
                title: "Off by \(abs(difference).currencyText)",
                detail: "The items don't add up to the printed subtotal.",
                systemImage: "exclamationmark.triangle.fill",
                tint: .red
            )
        } else if parsed.wasAIRepaired {
            StatusLabel(
                title: "Auto-corrected",
                detail: "Some prices were moved onto the right items. Please double-check them.",
                systemImage: "wand.and.stars",
                tint: .orange
            )
        } else if parsed.subtotalIsSynthesized {
            StatusLabel(
                title: "No printed subtotal",
                detail: "Totals were calculated from the items.",
                systemImage: "info.circle.fill",
                tint: .secondary
            )
        } else {
            StatusLabel(
                title: "Totals match",
                detail: "The items add up to the printed subtotal.",
                systemImage: "checkmark.seal.fill",
                tint: .green
            )
        }
    }

    private func itemRow(_ item: ReceiptItemData, at index: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            ItemLine(name: item.name, itemNumber: item.itemNumber, discount: item.discount)
            Spacer()
            priceMenu(for: item, at: index)
        }
        .swipeActions {
            Button(role: .destructive) {
                viewModel.removeItem(id: item.id)
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    // Tapping a price offers the prices currently on nearby rows; picking
    // one swaps the two, so only values already read off the receipt are
    // ever used.
    private func priceMenu(for item: ReceiptItemData, at index: Int) -> some View {
        let items = viewModel.parsedReceipt?.items ?? []
        let nearby = viewModel.nearbyPriceIndices(for: index)
        return Menu {
            Section("Use a nearby price for \(item.name)") {
                ForEach(nearby, id: \.self) { other in
                    Button {
                        withAnimation { viewModel.swapPrice(at: index, with: other) }
                    } label: {
                        Text(items[other].price.currencyText)
                        Text("Now on \(items[other].name)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(item.price.currencyText).monospacedDigit()
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
            .foregroundStyle(item.confidence < 0.8 ? Color.orange : Color.primary)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(Capsule().fill(Color(.tertiarySystemFill)))
        }
        .disabled(nearby.isEmpty)
        .accessibilityLabel("Price \(item.price.currencyText)")
        .accessibilityHint(item.confidence < 0.8 ? "Low confidence. Choose a nearby price if this one is wrong." : "Choose a nearby price if this one is wrong.")
    }
}

private struct SummaryHeader: View {
    let parsed: ParsedReceipt

    var body: some View {
        VStack(spacing: 10) {
            StoreBadge(storeName: parsed.storeName, size: 56)
            Text(parsed.storeName ?? "Unknown Store")
                .font(.title3.weight(.semibold))
            if let total = parsed.total {
                Text(total.currencyText)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            if let date = parsed.date {
                Text(date.formatted(date: .long, time: .omitted))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
    }
}

private struct StatusLabel: View {
    let title: String
    let detail: String
    let systemImage: String
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
