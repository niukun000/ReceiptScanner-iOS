import SwiftUI
import SwiftData
import Charts

struct SpendingSummaryView: View {
    @Query private var receipts: [Receipt]

    private struct MonthlySpend: Identifiable {
        var id: Date { month }
        let month: Date
        let total: Double
    }

    private struct StoreSpend: Identifiable {
        var id: String { store }
        let store: String
        let total: Double
        let count: Int
    }

    private var monthlySpend: [MonthlySpend] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: receipts) { receipt in
            calendar.dateInterval(of: .month, for: receipt.displayDate)?.start ?? receipt.displayDate
        }
        return grouped
            .map { MonthlySpend(month: $0.key, total: $0.value.reduce(0) { $0 + $1.amount }) }
            .sorted { $0.month < $1.month }
    }

    private var storeSpend: [StoreSpend] {
        Dictionary(grouping: receipts) { $0.storeName ?? "Unknown" }
            .map { StoreSpend(store: $0.key, total: $0.value.reduce(0) { $0 + $1.amount }, count: $0.value.count) }
            .sorted { $0.total > $1.total }
    }

    private var totalSpent: Double { receipts.reduce(0) { $0 + $1.amount } }

    private var thisMonthSpent: Double {
        let calendar = Calendar.current
        return receipts
            .filter { calendar.isDate($0.displayDate, equalTo: .now, toGranularity: .month) }
            .reduce(0) { $0 + $1.amount }
    }

    var body: some View {
        Group {
            if receipts.isEmpty {
                ContentUnavailableView("No Data", systemImage: "chart.bar", description: Text("Save some receipts to see spending insights."))
            } else {
                List {
                    Section {
                        HStack(spacing: 12) {
                            StatTile(title: "Total Spent", value: totalSpent.currencyText)
                            StatTile(title: "This Month", value: thisMonthSpent.currencyText)
                            StatTile(title: "Receipts", value: "\(receipts.count)")
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }

                    Section("By Month") {
                        monthlyChart
                    }

                    Section("By Store") {
                        storeChart
                        ForEach(storeSpend) { entry in
                            StoreSpendRow(store: entry.store, total: entry.total, count: entry.count, share: totalSpent > 0 ? entry.total / totalSpent : 0)
                        }
                    }
                }
            }
        }
        .navigationTitle("Spending")
    }

    private var monthlyChart: some View {
        Chart(monthlySpend) { entry in
            BarMark(
                x: .value("Month", entry.month, unit: .month),
                y: .value("Total", entry.total),
                width: .fixed(32)
            )
            .foregroundStyle(Color.scanPrimaryAction.gradient)
            .cornerRadius(6)
        }
        .chartXAxis {
            AxisMarks(values: .stride(by: .month)) { _ in
                AxisGridLine()
                AxisValueLabel(format: .dateTime.month(.abbreviated))
            }
        }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                if let amount = value.as(Double.self) {
                    AxisValueLabel(amount.formatted(.currency(code: Locale.current.currency?.identifier ?? "USD").precision(.fractionLength(0))))
                }
            }
        }
        .frame(height: 180)
        .padding(.vertical, 8)
        .accessibilityLabel("Monthly spending chart")
    }

    private var storeChart: some View {
        Chart(storeSpend) { entry in
            SectorMark(
                angle: .value("Total", entry.total),
                innerRadius: .ratio(0.62),
                angularInset: 1.5
            )
            .cornerRadius(4)
            .foregroundStyle(StorePalette.color(for: entry.store))
        }
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let frame = proxy.plotFrame {
                    let rect = geometry[frame]
                    VStack(spacing: 2) {
                        Text("\(storeSpend.count)").font(.title2.bold())
                        Text(storeSpend.count == 1 ? "store" : "stores").font(.caption).foregroundStyle(.secondary)
                    }
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
        .frame(height: 150)
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }
}

private struct StatTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.headline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct StoreSpendRow: View {
    let store: String
    let total: Double
    let count: Int
    let share: Double

    var body: some View {
        HStack(spacing: 12) {
            StoreBadge(storeName: store, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(store).font(.headline)
                Text("^[\(count) receipt](inflect: true) · \(share.formatted(.percent.precision(.fractionLength(0))))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Text(total.currencyText).font(.headline).monospacedDigit()
        }
    }
}
