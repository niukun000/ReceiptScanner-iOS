# Receipt Scanner

An iOS app that scans paper and PDF receipts with on-device OCR, parses them into structured line items, verifies the math, and tracks spending over time. Built with SwiftUI, SwiftData, Vision, and Swift Charts.

## Features

- **Scan or import**: capture a receipt with the document camera, or import a PDF (multi-page supported).
- **On-device parsing**: store, date, line items, discounts, tax, and totals are extracted without sending anything to a server.
- **Self-checking**: item prices are summed and compared with the printed subtotal. The review screen shows whether the totals match, and by how much they're off if not.
- **On-device AI repair**: when the numbers don't add up, an Apple Intelligence model suggests which existing values landed on the wrong OCR line. The model never writes a number. Deterministic code applies its suggestion and keeps the result only if the receipt then balances. Otherwise the user decides to fix it by hand, save as-is, or retake.
- **Manual correction**: tap a price to replace it with one from a nearby row. The two prices swap, so no value is ever invented or lost. Stray rows can be swiped away.
- **History and insights**: receipts are grouped by month and searchable by store or item. Spending is broken down by month and by store.
- **Cancellable**: scans, multi-page imports, and AI repair can all be cancelled, and cancellation propagates into the underlying Vision request.

## Architecture

- **SwiftUI** throughout, with **SwiftData** for persistence (`Receipt` / `ScannedItem`).
- **OCR** runs in an `actor` (`ReceiptScanner`) using Vision. Recognized fragments are grouped into rows by geometry rather than Vision's own line segmentation, which keeps skewed and rotated photos readable.
- **Parsing** lives in a standalone Swift package, `ReceiptParsing`: pure, UI-free logic that is unit-tested against canned OCR output.
- **AI repair** (`ReceiptRepairer` / `RowRepair`) sits behind a `ReceiptRepairing` protocol, so tests can substitute a fake model. Proposed moves are applied atomically and must pass structural checks (a contiguous one-row shift through the summary block) and arithmetic checks before a changed subtotal is accepted.
- **Concurrency**: async/await, actors, and detached tasks. `ScannerViewModel` tracks a scan generation so a late result can never overwrite a newer scan or resurrect state after a reset.

## Requirements

- iOS 17+ for scanning, parsing, and history.
- iOS 26+ on an Apple Intelligence–capable device for AI repair. Elsewhere the app falls back to manual review.
- Xcode 16+.

## Testing

- **Parsing**: tests run real-world receipt formats (photos and multi-page PDFs from several stores) through store detection, item/discount extraction, and totals math.
- **AI repair**: layered tests cover pure row-editing logic, the view-model flow against a fake model, and rejection of incomplete or noncontiguous proposals. An opt-in quality check runs against the real on-device model.
- **View model**: tests cover cancellation and stale-result handling with a gated fake scanner, blank-OCR and unreadable-PDF errors, and price swaps that never change the item sum.
- **UI**: XCUITests drive scan → review → save with a bundled PDF, plus History, receipt detail, and Spending, all against an in-memory store seeded with synthetic data. An accessibility audit checks contrast on the Scan screen.
- **Personal fixtures**: real receipt photos are kept local and gitignored. Tests that need them skip (`XCTSkip`) when the files are absent.

## Building and running

1. Open `ReceiptScanner/ReceiptScanner.xcodeproj` in Xcode.
2. Choose a simulator or a connected device. For a device, set your team under **Signing & Capabilities**.
3. Run with **⌘R**. Run the tests with **⌘U**.
