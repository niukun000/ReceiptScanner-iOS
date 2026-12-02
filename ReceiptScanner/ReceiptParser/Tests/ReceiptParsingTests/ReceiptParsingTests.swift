//import Testing
//@testable import ReceiptParsing
//
//@Test func example() async throws {
//    // Write your test here and use APIs like `#expect(...)` to check expected conditions.
//}
import Testing
import Foundation
import CoreGraphics
@testable import ReceiptParsing

private func row(_ parts: String...) -> TextRow {
    TextRow(fragments: parts.map {
        TextFragment(text: $0, topLeft: .zero, topRight: .zero, bottomLeft: .zero, bottomRight: .zero)
    })
}

@Test func parsesItemWithSKUAndPrice() {
    let parsed = ReceiptParser.parse(
        rawText: "1234567 KS ALMONDS 12.99",
        rows: [row("1234567", "KS ALMONDS", "12.99")]
    )
    #expect(parsed.items.count == 1)
    #expect(parsed.items.first?.itemNumber == "1234567")
    #expect(parsed.items.first?.name == "KS ALMONDS")
    #expect(parsed.items.first?.price == 12.99)
}

@Test func mergesNegativePriceIntoPreviousItemAsDiscount() {
    let parsed = ReceiptParser.parse(
        rawText: "111 MILK 5.99\n2.00-",
        rows: [row("111", "MILK", "5.99"), row("2.00-")]
    )
    #expect(parsed.items.count == 1)
    #expect(parsed.items.first?.discount == -2.0)
}

@Test func extractsTotalsWhenItemsAddUp() {
    let rawText = "A 3.00\nB 2.00\nSUBTOTAL 5.00\nTAX 0.40\nTOTAL 5.40"
    let parsed = ReceiptParser.parse(
        rawText: rawText,
        rows: [row("A", "3.00"), row("B", "2.00"), row("SUBTOTAL", "5.00")]
    )
    #expect(parsed.subtotal == 5.00)
    #expect(parsed.tax == 0.40)
    #expect(parsed.total == 5.40)
    #expect(parsed.validationWarning == nil)
}

@Test func warnsWhenItemsDontMatchSubtotal() {
    let parsed = ReceiptParser.parse(
        rawText: "A 3.00\nB 2.00\nSUBTOTAL 6.00",
        rows: [row("A", "3.00"), row("B", "2.00"), row("SUBTOTAL", "6.00")]
    )
    #expect(parsed.validationWarning != nil)
    #expect(parsed.difference == 1.0)
}

@Test func parsesPriceTokens() {
    #expect(TextGeometry.parsePriceToken("2.00-") == -2.0)
    #expect(TextGeometry.parsePriceToken("3,49") == 3.49)
}
