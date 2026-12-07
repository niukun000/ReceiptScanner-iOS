import SwiftUI
import PhotosUI
import PDFKit
import ReceiptParsing
@MainActor
@Observable
class ScannerViewModel {
    var selectedImage: UIImage?
    var recognizedText: String = ""
    var parsedReceipt: ParsedReceipt?
    var isScanning = false
    var isRepairing = false
    var errorMessage: String?
    // Set when the receipt still doesn't add up after the one AI repair
    // attempt (or the model is unavailable); the user decides whether to save
    // it anyway or retake the photo.
    var mismatchUnresolved = false

    // Bumped whenever a new scan starts or state is reset; in-flight detached
    // tasks compare their captured generation before publishing, so a stale
    // scan can never overwrite a newer result (or resurrect state after reset).
    private var scanGeneration = 0

    private let scanner: ReceiptScanning
    private let repairer: ReceiptRepairing
    private var scannedRows: [TextRow] = []
    private var hasAttemptedRepair = false

    // Handles to the most recently started scan and repair. Tests await these
    // instead of sleeping to know when work has finished publishing.
    private(set) var currentTask: Task<Void, Never>?
    private(set) var repairTask: Task<Void, Never>?

    init(scanner: ReceiptScanning = ReceiptScanner(), repairer: ReceiptRepairing = AppleIntelligenceRepairer()) {
        self.scanner = scanner
        self.repairer = repairer
    }

    func reset() {
        scanGeneration += 1
        currentTask?.cancel()
        repairTask?.cancel()
        selectedImage = nil
        recognizedText = ""
        parsedReceipt = nil
        isScanning = false
        // The cancelled repair's own cleanup is skipped once the generation
        // changes, so clear it here or every later repair would be blocked.
        isRepairing = false
        errorMessage = nil
        mismatchUnresolved = false
        scannedRows = []
        hasAttemptedRepair = false
    }

    // Stops a scan or an in-progress AI repair when the user taps Cancel.
    // Repair is the slower of the two (an on-device model call), so this
    // covers it too, not just the OCR phase. Cancelling the task propagates
    // into the scanner, which cancels its Vision request, and bumping the
    // generation drops any result that still arrives afterwards.
    func cancelScan() {
        guard isScanning || isRepairing else { return }
        scanGeneration += 1
        currentTask?.cancel()
        repairTask?.cancel()
        isScanning = false
        isRepairing = false
    }

    /// Rows whose prices are offered as replacements for the item at `index`.
    static let nearbyPriceRadius = 2

    func nearbyPriceIndices(for index: Int) -> [Int] {
        guard let items = parsedReceipt?.items, items.indices.contains(index) else { return [] }
        let lower = max(items.startIndex, index - Self.nearbyPriceRadius)
        let upper = min(items.endIndex - 1, index + Self.nearbyPriceRadius)
        return (lower...upper).filter { $0 != index }
    }

    // Corrects OCR row misalignment by swapping the price (with its discount
    // and confidence) between two items. Names stay in place and no value is
    // ever created or lost, so the item sum is unchanged by a swap — only
    // which item each price is attached to.
    func swapPrice(at index: Int, with target: Int) {
        guard var parsed = parsedReceipt,
              index != target,
              parsed.items.indices.contains(index),
              parsed.items.indices.contains(target) else { return }
        let moving = parsed.items[index]
        parsed.items[index].price = parsed.items[target].price
        parsed.items[index].discount = parsed.items[target].discount
        parsed.items[index].confidence = parsed.items[target].confidence
        parsed.items[target].price = moving.price
        parsed.items[target].discount = moving.discount
        parsed.items[target].confidence = moving.confidence
        recomputeValidation(&parsed)
        parsedReceipt = parsed
    }

    // Drops a row entirely — for leftover placeholder rows (e.g. "Unmatched Price")
    // once its value has been dragged onto the item it actually belongs to.
    func removeItem(id: UUID) {
        guard var parsed = parsedReceipt else { return }
        parsed.items.removeAll { $0.id == id }
        recomputeValidation(&parsed)
        parsedReceipt = parsed
    }

    private func recomputeValidation(_ parsed: inout ParsedReceipt) {
        let sum = parsed.items.reduce(0) { $0 + $1.price + ($1.discount ?? 0) }
        let roundedSum = round(sum * 100) / 100

        // Values the parser synthesized from the item sum (no printed
        // SUBTOTAL/TOTAL was found) must track item edits — validating against
        // the stale synthesized snapshot would warn about a number that was
        // never on the receipt.
        if parsed.subtotalIsSynthesized {
            parsed.subtotal = roundedSum
        }
        if parsed.totalIsSynthesized {
            parsed.total = round((roundedSum + (parsed.tax ?? 0)) * 100) / 100
        }

        guard let sub = parsed.subtotal, !parsed.subtotalIsSynthesized else {
            parsed.difference = nil
            parsed.validationWarning = nil
            return
        }
        if abs(roundedSum - sub) > 0.01 {
            parsed.difference = sub - roundedSum
            parsed.validationWarning = "Warning: Calculated subtotal ($\(String(format: "%.2f", roundedSum))) does not match receipt subtotal ($\(String(format: "%.2f", sub)))."
        } else {
            parsed.difference = nil
            parsed.validationWarning = nil
        }
    }

    // Runs at most once per scan, and only when the parser's own subtotal
    // check failed. The model proposes moving prices between OCR lines; the
    // moves are applied to the original fragments and the normal parser runs
    // again, so the result is kept only if it actually balances. Anything
    // else — no model, a bad plan, or a plan that doesn't balance — goes to
    // the user as save-or-retake.
    func attemptAIRepair() async {
        guard !hasAttemptedRepair, !isRepairing,
              let parsed = parsedReceipt, parsed.validationWarning != nil,
              !parsed.subtotalIsSynthesized, let subtotal = parsed.subtotal else { return }
        hasAttemptedRepair = true
        let generation = scanGeneration
        let rows = scannedRows
        isRepairing = true
        // Only clear isRepairing for this same attempt — if cancelScan()/reset()
        // already bumped the generation (and so already cleared it), a newer
        // scan's repair may be the one now in flight and must not be touched.
        defer { if generation == scanGeneration { isRepairing = false } }

        var repaired: (parsed: ParsedReceipt, rows: [TextRow])?
        if !rows.isEmpty, let moves = try? await repairer.proposeMoves(lines: rows.map(\.text), subtotal: subtotal) {
            repaired = RowRepair.reparse(rows: rows, applying: moves, expectedSubtotal: subtotal)
        }
        guard generation == scanGeneration else { return }

        if let repaired {
            parsedReceipt = repaired.parsed
            scannedRows = repaired.rows
        } else {
            mismatchUnresolved = true
        }
    }

    nonisolated static let noTextInImageMessage = "No text was found on this receipt. Try again in better light with the whole receipt in frame."
    nonisolated static let noTextInPDFMessage = "No readable text was found in this PDF."

    private nonisolated static func containsText(_ text: String) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Reads a user-picked file, which lives outside the sandbox and needs
    /// security-scoped access for the duration of the read.
    func importPDF(from url: URL) {
        guard !isScanning else { return }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        do {
            processPDF(data: try Data(contentsOf: url))
        } catch {
            errorMessage = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func processPDF(data: Data) {
        guard !isScanning else { return }
        scanGeneration += 1
        let generation = scanGeneration
        self.isScanning = true
        self.errorMessage = nil
        self.mismatchUnresolved = false
        self.hasAttemptedRepair = false
        self.selectedImage = nil // Reset preview for PDF
        let scanner = self.scanner

        currentTask = Task.detached(priority: .userInitiated) {
            guard let pdfDocument = PDFDocument(data: data), pdfDocument.pageCount > 0 else {
                await MainActor.run {
                    guard generation == self.scanGeneration else { return }
                    self.errorMessage = "Could not read PDF file."
                    self.isScanning = false
                }
                return
            }

            var combinedText = ""
            var combinedRows: [TextRow] = []
            var tableItemsPerPage: [[ReceiptItemData]] = []
            var firstPageImage: UIImage?

            for i in 0..<pdfDocument.pageCount {
                // Checked before each page: rendering and OCR are the slow
                // part, so a cancelled multi-page import stops right away.
                // cancelScan()/reset() have already updated the UI.
                if Task.isCancelled { return }
                guard let page = pdfDocument.page(at: i) else { continue }
                // pageRef is Optional: pages without a backing CGPDFPage exist
                // (corrupt or non-CGPDF-backed pages) and must not crash the import.
                guard let pageRef = page.pageRef else { continue }

                // Render straight to the OCR pixel budget ImageUtils.resizeImage
                // enforces on the photo path (short side ≤1200px, long side
                // ≤4800px). The renderer's default format multiplies by the
                // device screen scale (2-3x), which tripled memory per page and
                // fed Vision 4-9x more pixels than needed.
                let pageRect = page.bounds(for: .mediaBox)
                let shortSide = min(pageRect.width, pageRect.height)
                let longSide = max(pageRect.width, pageRect.height)
                let renderScale = min(1200 / shortSide, 4800 / longSide, 2.0)
                let renderSize = CGSize(
                    width: (pageRect.width * renderScale).rounded(),
                    height: (pageRect.height * renderScale).rounded()
                )
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)
                let image = renderer.image { ctx in
                    UIColor.white.set()
                    ctx.fill(CGRect(origin: .zero, size: renderSize))
                    ctx.cgContext.translateBy(x: 0.0, y: renderSize.height)
                    ctx.cgContext.scaleBy(x: renderScale, y: -renderScale)
                    ctx.cgContext.drawPDFPage(pageRef)
                }

                if i == 0 { firstPageImage = image }

                do {
                    let pageResult = try await scanner.scan(image: image)
                    combinedText += pageResult.rawText + "\n"
                    // Append only — never re-sort across pages, since each
                    // page's rotation-corrected row Y is only comparable
                    // within that page.
                    combinedRows.append(contentsOf: pageResult.rows)
                    if let tableItems = pageResult.tableItems {
                        tableItemsPerPage.append(tableItems)
                    }
                } catch {
                    // Best-effort: skip pages Vision couldn't OCR rather than
                    // failing the whole multi-page import.
                }
            }

            // Only trust the table-sourced items if every page produced them;
            // otherwise fall back to the accumulated rows for the whole document.
            let combinedTableItems: [ReceiptItemData]? = tableItemsPerPage.count == pdfDocument.pageCount
                ? tableItemsPerPage.flatMap { $0 }
                : nil

            if Task.isCancelled { return }
            guard Self.containsText(combinedText) else {
                await MainActor.run {
                    guard generation == self.scanGeneration else { return }
                    self.errorMessage = Self.noTextInPDFMessage
                    self.isScanning = false
                }
                return
            }
            let parsed = ReceiptParser.parse(rawText: combinedText, rows: combinedRows, tableItems: combinedTableItems)
            let rows = combinedRows
            let text = combinedText
            let image = firstPageImage
            await MainActor.run {
                guard generation == self.scanGeneration else { return }
                self.selectedImage = image // Use first page as preview
                self.recognizedText = text
                self.scannedRows = rows
                self.parsedReceipt = parsed
                self.isScanning = false
                if parsed.validationWarning != nil { self.repairTask = Task { await self.attemptAIRepair() } }
            }
        }
    }

    func processImage(_ image: UIImage) {
        guard !isScanning else { return }
        scanGeneration += 1
        let generation = scanGeneration
        self.isScanning = true
        self.errorMessage = nil
        self.mismatchUnresolved = false
        self.hasAttemptedRepair = false
        let scanner = self.scanner

        currentTask = Task.detached(priority: .userInitiated) {
            let resized = ImageUtils.resizeImage(image)
            // Cancelled while resizing: skip OCR entirely.
            if Task.isCancelled { return }
            do {
                let result = try await scanner.scan(image: resized)
                try Task.checkCancellation()
                guard Self.containsText(result.rawText) else {
                    await MainActor.run {
                        guard generation == self.scanGeneration else { return }
                        self.errorMessage = Self.noTextInImageMessage
                        self.isScanning = false
                    }
                    return
                }
                let parsed = ReceiptParser.parse(rawText: result.rawText, rows: result.rows, tableItems: result.tableItems)
                await MainActor.run {
                    guard generation == self.scanGeneration else { return }
                    self.selectedImage = resized
                    self.recognizedText = result.rawText
                    self.scannedRows = result.rows
                    self.parsedReceipt = parsed
                    self.isScanning = false
                    if parsed.validationWarning != nil { self.repairTask = Task { await self.attemptAIRepair() } }
                }
            } catch {
                // A cancelled scan isn't a failure: cancelScan()/reset() have
                // already updated the UI, so don't show a "Scan Failed" alert.
                // Vision reports its own cancellation error, so check the task
                // too, not just CancellationError.
                if Task.isCancelled || error is CancellationError { return }
                await MainActor.run {
                    guard generation == self.scanGeneration else { return }
                    self.errorMessage = error.localizedDescription
                    self.isScanning = false
                }
            }
        }
    }
}
