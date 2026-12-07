import SwiftUI

extension Double {
    /// Formats in the user's currency, e.g. "$14.68".
    var currencyText: String {
        formatted(.currency(code: Locale.current.currency?.identifier ?? "USD"))
    }
}

extension Color {
    // Darker than systemBlue so white text clears 4.5:1 contrast outright,
    // rather than relying on bold/large-text's lower 3:1 threshold.
    static let scanPrimaryAction = Color(red: 0, green: 90.0 / 255, blue: 200.0 / 255)
}

enum StorePalette {
    static let colors: [Color] = [.blue, .green, .orange, .pink, .purple, .teal, .indigo, .red]

    /// Stable per store name across launches (`String.hashValue` is seeded
    /// per process, so it can't be used here).
    static func color(for store: String?) -> Color {
        let key = store ?? ""
        let sum = key.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return colors[sum % colors.count]
    }
}

/// A rounded monogram used wherever a store is listed.
struct StoreBadge: View {
    let storeName: String?
    var size: CGFloat = 40

    private var initial: String {
        storeName?.trimmingCharacters(in: .whitespaces).first.map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        let color = StorePalette.color(for: storeName)
        Text(initial)
            .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
            .foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// One label/value line in a totals block.
struct AmountRow: View {
    let title: String
    let amount: Double
    var emphasized = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(amount.currencyText).monospacedDigit()
        }
        .font(emphasized ? .headline : .body)
        .foregroundStyle(emphasized ? .primary : .secondary)
    }
}

/// Item line shared by the review and detail screens.
struct ItemLine: View {
    let name: String
    let itemNumber: String?
    let discount: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            if let itemNumber {
                Text(itemNumber).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if let discount {
                HStack(spacing: 4) {
                    Image(systemName: "tag.fill").imageScale(.small)
                    Text("Discount \((-abs(discount)).currencyText)")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }
}
