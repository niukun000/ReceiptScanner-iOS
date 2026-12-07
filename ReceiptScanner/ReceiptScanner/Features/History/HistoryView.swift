import SwiftUI
import SwiftData

struct HistoryView: View {
    @Query(sort: \Receipt.scanDate, order: .reverse) private var receipts: [Receipt]
    @Environment(\.modelContext) private var modelContext
    @State private var searchText = ""

    private struct MonthGroup: Identifiable {
        let month: Date
        let receipts: [Receipt]
        var id: Date { month }
        var total: Double { receipts.reduce(0) { $0 + $1.amount } }
    }

    private var filteredReceipts: [Receipt] {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return receipts }
        return receipts.filter { receipt in
            (receipt.storeName ?? "").localizedStandardContains(query)
                || receipt.items.contains { $0.name.localizedStandardContains(query) }
        }
    }

    // `receipts` is already newest-first, so groups and rows keep that order.
    private var monthGroups: [MonthGroup] {
        let calendar = Calendar.current
        var groups: [MonthGroup] = []
        for receipt in filteredReceipts {
            let month = calendar.dateInterval(of: .month, for: receipt.scanDate)?.start ?? receipt.scanDate
            if let last = groups.last, last.month == month {
                groups[groups.count - 1] = MonthGroup(month: month, receipts: last.receipts + [receipt])
            } else {
                groups.append(MonthGroup(month: month, receipts: [receipt]))
            }
        }
        return groups
    }

    var body: some View {
        List {
            ForEach(monthGroups) { group in
                Section {
                    ForEach(group.receipts) { receipt in
                        NavigationLink(destination: ReceiptDetailView(receipt: receipt)) {
                            ReceiptRow(receipt: receipt)
                        }
                    }
                    .onDelete { offsets in
                        for index in offsets { modelContext.delete(group.receipts[index]) }
                    }
                } header: {
                    HStack {
                        Text(group.month.formatted(.dateTime.month(.wide).year()))
                        Spacer()
                        Text(group.total.currencyText).monospacedDigit()
                    }
                }
            }
        }
        .navigationTitle("History")
        .searchable(text: $searchText, prompt: "Store or item")
        .toolbar {
            NavigationLink(destination: SpendingSummaryView()) {
                Label("Spending", systemImage: "chart.bar.xaxis")
            }
            .accessibilityIdentifier("spendingButton")
        }
        .overlay {
            if receipts.isEmpty {
                ContentUnavailableView("No History", systemImage: "receipt", description: Text("Scanned receipts will appear here."))
            } else if filteredReceipts.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
    }
}

private struct ReceiptRow: View {
    let receipt: Receipt

    var body: some View {
        HStack(spacing: 12) {
            StoreBadge(storeName: receipt.storeName)
            VStack(alignment: .leading, spacing: 2) {
                Text(receipt.storeName ?? "Unknown Store").font(.headline)
                HStack(spacing: 4) {
                    Text(receipt.displayDate, format: .dateTime.month(.abbreviated).day())
                    Text("·")
                    Text("^[\(receipt.items.count) item](inflect: true)")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Text(receipt.amount.currencyText)
                .font(.headline)
                .monospacedDigit()
        }
        .padding(.vertical, 2)
    }
}

struct ReceiptDetailView: View {
    let receipt: Receipt

    private var sortedItems: [ScannedItem] {
        // Relationship arrays come back in arbitrary order — sort by the
        // recorded receipt line order.
        receipt.items.sorted { $0.sortOrder < $1.sortOrder }
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    StoreBadge(storeName: receipt.storeName, size: 56)
                    Text(receipt.amount.currencyText)
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(receipt.displayDate.formatted(date: .long, time: .omitted))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }

            Section("Items (\(sortedItems.count))") {
                ForEach(sortedItems) { item in
                    HStack(alignment: .firstTextBaseline) {
                        ItemLine(name: item.name, itemNumber: item.itemNumber, discount: item.discount)
                        Spacer()
                        Text(item.price.currencyText).monospacedDigit()
                    }
                }
            }

            Section("Totals") {
                if let subtotal = receipt.subtotal { AmountRow(title: "Subtotal", amount: subtotal) }
                if let tax = receipt.tax { AmountRow(title: "Tax", amount: tax) }
                AmountRow(title: "Total", amount: receipt.amount, emphasized: true)
            }

            Section {
                LabeledContent("Scanned", value: receipt.scanDate.formatted(date: .abbreviated, time: .shortened))
                if !receipt.rawText.isEmpty {
                    DisclosureGroup("Recognized Text") {
                        Text(receipt.rawText)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle(receipt.storeName ?? "Receipt")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ShareLink(item: receipt.plainTextSummary) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
    }
}
