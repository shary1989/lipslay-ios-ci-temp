import SwiftUI
import UIKit
import PDFKit

/// Source for the native In-App UAE Tax Invoice & PDF receipt sheet.
enum CustomerTaxInvoiceSource: Identifiable, Equatable {
    case serviceBooking(orderId: String)
    case shopOrder(orderId: String)

    var id: String {
        switch self {
        case .serviceBooking(let orderId): return "service_\(orderId)"
        case .shopOrder(let orderId): return "shop_\(orderId)"
        }
    }

    var orderId: String {
        switch self {
        case .serviceBooking(let orderId), .shopOrder(let orderId):
            return orderId
        }
    }

    var isShopOrder: Bool {
        if case .shopOrder = self { return true }
        return false
    }
}

private struct CustomerTaxInvoiceLineItem: Identifiable {
    let id = UUID()
    let title: String
    let meta: String
    let qty: Int
    let unitPrice: Double
    let lineTotal: Double
}

private struct CustomerTaxInvoiceDocument {
    let invoiceNumber: String
    let orderReference: String
    let dateText: String
    let statusText: String
    let customerName: String
    let customerEmail: String
    let trnNumber: String
    let vatLabel: String
    let paymentMethodLabel: String
    let currency: String
    let lineItems: [CustomerTaxInvoiceLineItem]
    let subtotal: Double
    let discount: Double
    let feeLabel: String
    let feeAmount: Double
    let vatAmount: Double
    let grandTotal: Double
}

/// Native In-App UAE Tax Invoice & A4 PDF Sheet (parity with Android `InAppTaxInvoiceSheet.kt`).
struct InAppTaxInvoiceSheet: View {
    let source: CustomerTaxInvoiceSource

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var document: CustomerTaxInvoiceDocument?
    @State private var pdfURL: URL?
    @State private var printErrorMessage: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && document == nil {
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(LipslayPalette.luxeGold)
                        Text("Preparing official tax invoice…")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let doc = document {
                    ScrollView {
                        VStack(spacing: 16) {
                            invoiceReceiptCard(doc)
                            actionButtons(doc)
                            if let printErr = printErrorMessage {
                                Text(printErr)
                                    .font(.caption)
                                    .foregroundColor(LipslayPalette.danger)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .padding(16)
                    }
                } else {
                    LipslayEmptyState(
                        icon: "doc.text.magnifyingglass",
                        title: "Invoice Unavailable",
                        subtitle: errorMessage ?? "Unable to load tax invoice details right now."
                    )
                    .overlay(alignment: .bottom) {
                        Button("Retry") {
                            Task { await loadInvoice() }
                        }
                        .font(.labelLarge)
                        .foregroundColor(.white)
                        .padding(.horizontal, 24)
                        .padding(.vertical, 10)
                        .background(LipslayPalette.coral)
                        .clipShape(Capsule())
                        .padding(.bottom, 24)
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Official Tax Invoice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task(id: source.id) {
                await loadInvoice()
            }
        }
    }

    // MARK: - Receipt Card

    @ViewBuilder
    private func invoiceReceiptCard(_ doc: CustomerTaxInvoiceDocument) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("LIPSLAY")
                        .font(.system(size: 11, weight: .heavy))
                        .kerning(1.2)
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(LipslayPalette.coral)
                        .clipShape(Capsule())

                    Text("TAX INVOICE")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)
                        .padding(.top, 4)

                    Text("Lipslay Marketplace • United Arab Emirates")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 4) {
                    Text("Invoice #")
                        .font(.caption2)
                        .foregroundColor(LipslayPalette.mute)
                    Text(doc.invoiceNumber)
                        .font(.titleSmall.weight(.bold))
                        .foregroundColor(LipslayPalette.ink)
                    if !doc.orderReference.isEmpty && doc.orderReference.caseInsensitiveCompare(doc.invoiceNumber) != .orderedSame {
                        Text("Ref: \(doc.orderReference)")
                            .font(.caption2)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    if !doc.dateText.isEmpty {
                        Text(doc.dateText)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    StatusPill(status: doc.statusText)
                }
            }

            Divider()

            // Customer & Payment Metadata
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("BILLED TO")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(LipslayPalette.mute)
                    Text(doc.customerName.isEmpty ? "Verified Lipslay Customer" : doc.customerName)
                        .font(.bodyMedium.weight(.semibold))
                        .foregroundColor(LipslayPalette.ink)
                    if !doc.customerEmail.isEmpty {
                        Text(doc.customerEmail)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                    }
                    if !doc.trnNumber.isEmpty {
                        Text("TRN: \(doc.trnNumber)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.luxeGold)
                            .padding(.top, 2)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("PAYMENT")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(LipslayPalette.mute)
                    Text(doc.paymentMethodLabel)
                        .font(.bodyMedium.weight(.semibold))
                        .foregroundColor(LipslayPalette.ink)
                    Text("Currency: \(doc.currency)")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                }
            }

            Divider()

            // Itemized Line Items
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("ITEM")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("QTY")
                        .frame(width: 34, alignment: .center)
                    Text("UNIT")
                        .frame(width: 68, alignment: .trailing)
                    Text("TOTAL")
                        .frame(width: 74, alignment: .trailing)
                }
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(LipslayPalette.mute)

                ForEach(doc.lineItems) { row in
                    HStack(alignment: .top, spacing: 6) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.title)
                                .font(.bodySmall.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)
                            if !row.meta.isEmpty {
                                Text(row.meta)
                                    .font(.caption2)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text("\(row.qty)")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.body)
                            .frame(width: 34, alignment: .center)

                        Text(Money.format(row.unitPrice))
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.body)
                            .frame(width: 68, alignment: .trailing)

                        Text("\(doc.currency) \(Money.format(row.lineTotal))")
                            .font(.bodySmall.weight(.semibold))
                            .foregroundColor(LipslayPalette.ink)
                            .frame(width: 74, alignment: .trailing)
                    }
                    .padding(.vertical, 3)
                }
            }

            Divider()

            // Summary Breakdown
            VStack(spacing: 6) {
                summaryRow(label: "Subtotal", value: "\(doc.currency) \(Money.format(doc.subtotal))")
                if doc.discount > 0.004 {
                    summaryRow(
                        label: "Discount / Credit",
                        value: "-\(doc.currency) \(Money.format(doc.discount))",
                        valueColor: LipslayPalette.emerald
                    )
                }
                if doc.feeAmount > 0.004 {
                    summaryRow(label: doc.feeLabel, value: "\(doc.currency) \(Money.format(doc.feeAmount))")
                }
                if doc.vatAmount > 0.004 || !doc.trnNumber.isEmpty {
                    summaryRow(label: doc.vatLabel, value: "\(doc.currency) \(Money.format(doc.vatAmount))")
                }
                Divider()
                    .padding(.vertical, 4)
                HStack {
                    Text("Grand Total")
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Spacer()
                    Text("\(doc.currency) \(Money.format(doc.grandTotal))")
                        .font(.titleLarge)
                        .foregroundColor(LipslayPalette.coral)
                }
            }

            Text("Official Computer-Generated Tax Invoice • Lipslay Marketplace")
                .font(.caption2)
                .foregroundColor(LipslayPalette.subtle)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 4)
        }
        .padding(16)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func summaryRow(label: String, value: String, valueColor: Color = LipslayPalette.ink) -> some View {
        HStack {
            Text(label)
                .font(.bodySmall)
                .foregroundColor(LipslayPalette.mute)
            Spacer()
            Text(value)
                .font(.bodySmall.weight(.semibold))
                .foregroundColor(valueColor)
        }
    }

    // MARK: - Share & Print PDF Actions

    @ViewBuilder
    private func actionButtons(_ doc: CustomerTaxInvoiceDocument) -> some View {
        VStack(spacing: 10) {
            if let fileURL = pdfURL {
                ShareLink(item: fileURL) {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 15, weight: .semibold))
                        Text("Share / Save PDF Invoice")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .foregroundColor(.white)
                    .background(LipslayGradients.coralCta)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
            }

            LipslayOutlineButton(title: "Print Invoice") {
                printInvoice(doc)
            }
        }
    }

    // MARK: - API Hydration

    @MainActor
    private func loadInvoice() async {
        isLoading = true
        errorMessage = nil
        printErrorMessage = nil
        defer { isLoading = false }

        let cleanId = source.orderId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanId.isEmpty else {
            errorMessage = "Missing order identifier."
            return
        }

        let numericId = Int(cleanId) ?? 0
        let primaryPath: String
        let fallbackPath: String?
        switch source {
        case .serviceBooking(let orderId):
            primaryPath = "/v1/universal/invoices/service/\(orderId)"
            fallbackPath = numericId > 0 ? "/customer-orders/\(numericId)" : nil
        case .shopOrder(let orderId):
            primaryPath = "/v1/universal/invoices/shop/\(orderId)"
            fallbackPath = "/v1/mobile/shop/orders/\(orderId)"
        }

        do {
            let res: LipslayJSON
            if let r1 = try? await api.get(primaryPath) {
                res = r1
            } else if let fallbackPath {
                res = try await api.get(fallbackPath)
            } else {
                res = try await api.get(primaryPath)
            }
            let root = unwrapInvoiceRoot(res)
            let parsed = parseDocument(from: root, rootResponse: res)
            document = parsed
            pdfURL = generateA4PDF(for: parsed)
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    private func unwrapInvoiceRoot(_ res: LipslayJSON) -> LipslayJSON {
        if res.json("invoice").object != nil {
            return res.json("invoice")
        }
        if res.json("order").object != nil {
            return res.json("order")
        }
        let data = res.json("data")
        if data.json("order").object != nil {
            return data.json("order")
        }
        if data.object != nil {
            return data
        }
        return res
    }

    private func parseDocument(from inv: LipslayJSON, rootResponse: LipslayJSON) -> CustomerTaxInvoiceDocument {
        let invoiceNumber = firstNonEmpty(
            in: [inv, rootResponse],
            keys: ["invoice_number", "invoice_no", "reference", "order_number", "public_code", "order_code"]
        ) ?? (source.isShopOrder ? "SHP-\(source.orderId)" : "ORD-\(source.orderId)")

        let orderReference = firstNonEmpty(
            in: [inv, rootResponse],
            keys: ["order_number", "public_code", "order_code", "uuid", "id"]
        ) ?? source.orderId

        let rawDate = firstNonEmpty(
            in: [inv, rootResponse],
            keys: ["issued_at", "date", "booking_date", "created_at_human", "created_at"]
        ) ?? ""
        let dateText = formatDate(rawDate)

        let statusText = firstNonEmpty(
            in: [inv, rootResponse],
            keys: ["payment_status", "status", "order_status"]
        ) ?? "Paid"

        let customerObj = [
            inv.json("customer"),
            inv.json("billed_to"),
            inv.json("user"),
            rootResponse.json("customer")
        ].first(where: { $0.object != nil }) ?? LipslayJSON(nil)

        let customerName = firstNonEmpty(
            in: [customerObj, inv, rootResponse],
            keys: ["name", "customer_name", "billed_to_name"]
        ) ?? SessionStore.shared.name

        let customerEmail = firstNonEmpty(
            in: [customerObj, inv, rootResponse],
            keys: ["email", "customer_email", "billed_to_email"]
        ) ?? SessionStore.shared.email

        let trnNumber = firstNonEmpty(
            in: [inv, rootResponse, inv.json("tax"), inv.json("company")],
            keys: ["trn", "vat_number", "tax_registration_number", "company_trn"]
        ) ?? ""

        let currency = (firstNonEmpty(
            in: [inv, rootResponse],
            keys: ["currency"]
        ) ?? "AED").uppercased()

        let paymentRaw = firstNonEmpty(
            in: [inv, rootResponse],
            keys: ["payment_method_label", "payment_method", "pay_method"]
        ) ?? ""
        let paymentMethodLabel = formatPaymentMethod(paymentRaw)

        let totalsObj = [inv.json("totals"), inv.json("order_total"), rootResponse.json("totals")]
            .first(where: { $0.object != nil }) ?? LipslayJSON(nil)

        let grandTotal = firstNonNegativeDouble(
            in: [inv, totalsObj, rootResponse],
            keys: ["total_aed", "grand_total", "total_amount", "amount_aed", "total", "amount", "price"]
        ) ?? 0.0

        let lineItems = parseLineItems(inv: inv, rootResponse: rootResponse, fallbackTotal: grandTotal)
        let itemsSum = lineItems.reduce(0.0) { $0 + $1.lineTotal }

        let discount = firstPositiveDouble(
            in: [inv, totalsObj, rootResponse],
            keys: ["discount_aed", "discount_amount", "discount", "promo_discount"]
        ) ?? 0.0

        let feeAmount = firstPositiveDouble(
            in: [inv, totalsObj, rootResponse],
            keys: ["service_fee_aed", "delivery_fee_aed", "delivery_fee", "transport_charges", "service_fee", "fee_aed", "fee"]
        ) ?? 0.0

        let feeLabel = source.isShopOrder ? "Delivery Fee" : "Visit / Transport Fee"

        let vatAmount = firstNonNegativeDouble(
            in: [inv, totalsObj, rootResponse],
            keys: ["vat_amount", "vat_aed", "vat", "tax_amount", "tax_aed", "tax"]
        ) ?? 0.0

        let vatRate = firstPositiveDouble(
            in: [inv, totalsObj, rootResponse],
            keys: ["vat_rate", "tax_rate"]
        )
        let vatLabel = vatRate.map { String(format: "UAE VAT (%.0f%%)", $0) } ?? "UAE VAT (5%)"

        let explicitSubtotal = firstPositiveDouble(
            in: [inv, totalsObj, rootResponse],
            keys: ["subtotal_aed", "subtotal"]
        )
        let subtotal = explicitSubtotal ?? (itemsSum > 0 ? itemsSum : max(0, grandTotal + discount - feeAmount - vatAmount))

        return CustomerTaxInvoiceDocument(
            invoiceNumber: invoiceNumber,
            orderReference: orderReference,
            dateText: dateText,
            statusText: statusText,
            customerName: customerName,
            customerEmail: customerEmail,
            trnNumber: trnNumber,
            vatLabel: vatLabel,
            paymentMethodLabel: paymentMethodLabel,
            currency: currency,
            lineItems: lineItems,
            subtotal: subtotal,
            discount: discount,
            feeLabel: feeLabel,
            feeAmount: feeAmount,
            vatAmount: vatAmount,
            grandTotal: grandTotal
        )
    }

    private func parseLineItems(
        inv: LipslayJSON,
        rootResponse: LipslayJSON,
        fallbackTotal: Double
    ) -> [CustomerTaxInvoiceLineItem] {
        let keys = ["line_items", "items", "services", "order_services"]
        var rawArray: [LipslayJSON] = []
        for src in [inv, rootResponse] {
            for k in keys {
                let arr = src.jsonArray(k)
                if !arr.isEmpty {
                    rawArray = arr
                    break
                }
            }
            if !rawArray.isEmpty { break }
        }

        var rows: [CustomerTaxInvoiceLineItem] = []
        for (idx, item) in rawArray.enumerated() {
            let nested = item.json("service").object != nil ? item.json("service") : item.json("product")
            let title = firstNonEmpty(
                in: [item, nested],
                keys: ["title", "service_name", "product_name", "name", "description"]
            ) ?? "Item #\(idx + 1)"

            let qty = max(1, item.int("quantity", default: item.int("qty", default: 1)))

            let duration = firstNonEmpty(in: [item, nested], keys: ["duration"])
                .flatMap { ($0 == "0" || $0 == "0m") ? nil : $0 } ?? ""
            let subtitle = firstNonEmpty(in: [item], keys: ["subtitle", "meta"]) ?? ""
            var metaParts: [String] = []
            if !duration.isEmpty { metaParts.append(duration) }
            if !subtitle.isEmpty && subtitle.caseInsensitiveCompare(duration) != .orderedSame {
                metaParts.append(subtitle)
            }

            let parsedLineTotal = firstNonNegativeDouble(
                in: [item],
                keys: ["line_total", "total_aed", "total", "amount_aed", "amount"]
            )
            let parsedUnitPrice = firstNonNegativeDouble(
                in: [item, nested],
                keys: ["unit_price", "sale_price", "price_aed", "price"]
            )

            let resolvedLineTotal: Double
            let resolvedUnitPrice: Double
            if let lt = parsedLineTotal {
                resolvedLineTotal = lt
                resolvedUnitPrice = parsedUnitPrice ?? (lt / Double(qty))
            } else if let up = parsedUnitPrice {
                resolvedUnitPrice = up
                resolvedLineTotal = up * Double(qty)
            } else {
                resolvedUnitPrice = 0
                resolvedLineTotal = 0
            }

            rows.append(
                CustomerTaxInvoiceLineItem(
                    title: title,
                    meta: metaParts.joined(separator: " • "),
                    qty: qty,
                    unitPrice: resolvedUnitPrice,
                    lineTotal: resolvedLineTotal
                )
            )
        }

        if rows.isEmpty {
            let fallbackTitle = firstNonEmpty(
                in: [inv, rootResponse],
                keys: ["service", "service_name", "title", "kind"]
            ) ?? (source.isShopOrder ? "Lipslay Mall Order" : "Lipslay Home Service")
            rows.append(
                CustomerTaxInvoiceLineItem(
                    title: fallbackTitle,
                    meta: "",
                    qty: 1,
                    unitPrice: fallbackTotal,
                    lineTotal: fallbackTotal
                )
            )
        }

        return rows
    }

    // MARK: - Native A4 PDF Generator (`UIGraphicsPDFRenderer`)

    private func generateA4PDF(for doc: CustomerTaxInvoiceDocument) -> URL? {
        let rawId = source.orderId.isEmpty ? doc.invoiceNumber : source.orderId
        let safeOrderId = rawId.replacingOccurrences(of: "[^A-Za-z0-9_\\-]", with: "_", options: .regularExpression)
        let fileName = "Lipslay-Invoice-\(safeOrderId.isEmpty ? "Receipt" : safeOrderId).pdf"
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)

        let pageRect = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4 @ 72 dpi
        let margin: CGFloat = 40
        let contentWidth = pageRect.width - (margin * 2)

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "Lipslay Tax Invoice \(doc.invoiceNumber)",
            kCGPDFContextCreator as String: "Lipslay Customer iOS"
        ]

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        do {
            try renderer.writePDF(to: outURL) { context in
                context.beginPage()
                var y: CGFloat = margin

                let ink = UIColor(red: 0.06, green: 0.09, blue: 0.16, alpha: 1)
                let muted = UIColor(red: 0.39, green: 0.45, blue: 0.55, alpha: 1)
                let coral = UIColor(red: 0.88, green: 0.11, blue: 0.28, alpha: 1)
                let emerald = UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 1)
                let lineGray = UIColor(red: 0.89, green: 0.91, blue: 0.94, alpha: 1)

                func drawText(
                    _ text: String,
                    x: CGFloat,
                    yPos: CGFloat,
                    width: CGFloat,
                    font: UIFont,
                    color: UIColor,
                    align: NSTextAlignment = .left
                ) -> CGFloat {
                    let para = NSMutableParagraphStyle()
                    para.alignment = align
                    para.lineBreakMode = .byWordWrapping
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: font,
                        .foregroundColor: color,
                        .paragraphStyle: para
                    ]
                    let ns = text as NSString
                    let bounding = ns.boundingRect(
                        with: CGSize(width: width, height: .greatestFiniteMagnitude),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: attrs,
                        context: nil
                    )
                    ns.draw(with: CGRect(x: x, y: yPos, width: width, height: ceil(bounding.height) + 2),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: attrs,
                            context: nil)
                    return ceil(bounding.height)
                }

                func drawDivider(at yPos: CGFloat, color: UIColor = lineGray, thickness: CGFloat = 1) {
                    let path = UIBezierPath()
                    path.move(to: CGPoint(x: margin, y: yPos))
                    path.addLine(to: CGPoint(x: pageRect.width - margin, y: yPos))
                    color.setStroke()
                    path.lineWidth = thickness
                    path.stroke()
                }

                // Header Pill + Title
                let badgeRect = CGRect(x: margin, y: y, width: 76, height: 22)
                let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: 11)
                coral.setFill()
                badgePath.fill()
                _ = drawText("LIPSLAY", x: margin, yPos: y + 4, width: 76, font: .systemFont(ofSize: 10, weight: .heavy), color: .white, align: .center)

                // Right Invoice # / Date / Status
                var rightY = y
                rightY += drawText("Invoice # \(doc.invoiceNumber)", x: margin + contentWidth * 0.5, yPos: rightY, width: contentWidth * 0.5, font: .systemFont(ofSize: 13, weight: .bold), color: ink, align: .right) + 3
                if !doc.dateText.isEmpty {
                    rightY += drawText("Date: \(doc.dateText)", x: margin + contentWidth * 0.5, yPos: rightY, width: contentWidth * 0.5, font: .systemFont(ofSize: 10, weight: .regular), color: muted, align: .right) + 3
                }
                rightY += drawText("Status: \(doc.statusText.uppercased())", x: margin + contentWidth * 0.5, yPos: rightY, width: contentWidth * 0.5, font: .systemFont(ofSize: 10, weight: .bold), color: emerald, align: .right)

                y += 30
                y += drawText("TAX INVOICE / OFFICIAL RECEIPT", x: margin, yPos: y, width: contentWidth * 0.65, font: .systemFont(ofSize: 17, weight: .bold), color: ink) + 3
                y += drawText("Lipslay Marketplace • United Arab Emirates", x: margin, yPos: y, width: contentWidth * 0.65, font: .systemFont(ofSize: 10, weight: .regular), color: muted)

                y = max(y, rightY) + 16
                drawDivider(at: y)
                y += 14

                // Billed To & Payment Method
                let colW = contentWidth * 0.48
                var leftColY = y
                leftColY += drawText("BILLED TO", x: margin, yPos: leftColY, width: colW, font: .systemFont(ofSize: 9, weight: .bold), color: muted) + 4
                leftColY += drawText(doc.customerName.isEmpty ? "Verified Lipslay Customer" : doc.customerName, x: margin, yPos: leftColY, width: colW, font: .systemFont(ofSize: 11.5, weight: .semibold), color: ink) + 2
                if !doc.customerEmail.isEmpty {
                    leftColY += drawText(doc.customerEmail, x: margin, yPos: leftColY, width: colW, font: .systemFont(ofSize: 10, weight: .regular), color: muted) + 2
                }
                if !doc.trnNumber.isEmpty {
                    leftColY += drawText("TRN: \(doc.trnNumber)", x: margin, yPos: leftColY, width: colW, font: .systemFont(ofSize: 10, weight: .semibold), color: ink) + 2
                }

                var rightColY = y
                let rightX = margin + contentWidth - colW
                rightColY += drawText("PAYMENT METHOD", x: rightX, yPos: rightColY, width: colW, font: .systemFont(ofSize: 9, weight: .bold), color: muted, align: .right) + 4
                rightColY += drawText(doc.paymentMethodLabel, x: rightX, yPos: rightColY, width: colW, font: .systemFont(ofSize: 11.5, weight: .semibold), color: ink, align: .right) + 2
                rightColY += drawText("Currency: \(doc.currency)", x: rightX, yPos: rightColY, width: colW, font: .systemFont(ofSize: 10, weight: .regular), color: muted, align: .right)

                y = max(leftColY, rightColY) + 18

                // Table Header
                let descW = contentWidth * 0.52
                let qtyW = contentWidth * 0.10
                let unitW = contentWidth * 0.18
                let totW = contentWidth * 0.20

                _ = drawText("DESCRIPTION", x: margin, yPos: y, width: descW, font: .systemFont(ofSize: 9.5, weight: .bold), color: muted)
                _ = drawText("QTY", x: margin + descW, yPos: y, width: qtyW, font: .systemFont(ofSize: 9.5, weight: .bold), color: muted, align: .center)
                _ = drawText("UNIT PRICE", x: margin + descW + qtyW, yPos: y, width: unitW, font: .systemFont(ofSize: 9.5, weight: .bold), color: muted, align: .right)
                _ = drawText("LINE TOTAL", x: margin + descW + qtyW + unitW, yPos: y, width: totW, font: .systemFont(ofSize: 9.5, weight: .bold), color: muted, align: .right)
                y += 18
                drawDivider(at: y, color: ink, thickness: 1.5)
                y += 8

                // Line Items
                for row in doc.lineItems {
                    if y > pageRect.height - 150 {
                        context.beginPage()
                        y = margin
                    }
                    var rowBottom = y
                    let titleH = drawText(row.title, x: margin, yPos: y, width: descW - 8, font: .systemFont(ofSize: 11, weight: .semibold), color: ink)
                    rowBottom = max(rowBottom, y + titleH)
                    if !row.meta.isEmpty {
                        let metaH = drawText(row.meta, x: margin, yPos: y + titleH + 2, width: descW - 8, font: .systemFont(ofSize: 9.5, weight: .regular), color: muted)
                        rowBottom = max(rowBottom, y + titleH + 2 + metaH)
                    }
                    _ = drawText("\(row.qty)", x: margin + descW, yPos: y, width: qtyW, font: .systemFont(ofSize: 11, weight: .regular), color: ink, align: .center)
                    _ = drawText(Money.format(row.unitPrice), x: margin + descW + qtyW, yPos: y, width: unitW, font: .systemFont(ofSize: 11, weight: .regular), color: ink, align: .right)
                    _ = drawText("\(doc.currency) \(Money.format(row.lineTotal))", x: margin + descW + qtyW + unitW, yPos: y, width: totW, font: .systemFont(ofSize: 11, weight: .semibold), color: ink, align: .right)

                    y = rowBottom + 8
                    drawDivider(at: y)
                    y += 8
                }

                if y > pageRect.height - 160 {
                    context.beginPage()
                    y = margin
                }

                y += 8
                let sumLabelX = margin + contentWidth * 0.45
                let sumLabelW = contentWidth * 0.30
                let sumValX = sumLabelX + sumLabelW
                let sumValW = contentWidth * 0.25

                func drawTotalLine(_ title: String, _ val: String, color: UIColor = ink, bold: Bool = false, fontSize: CGFloat = 11) {
                    let f = UIFont.systemFont(ofSize: fontSize, weight: bold ? .bold : .regular)
                    _ = drawText(title, x: sumLabelX, yPos: y, width: sumLabelW, font: f, color: bold ? ink : muted, align: .left)
                    _ = drawText(val, x: sumValX, yPos: y, width: sumValW, font: UIFont.systemFont(ofSize: fontSize, weight: bold ? .heavy : .semibold), color: color, align: .right)
                    y += fontSize + 8
                }

                drawTotalLine("Subtotal", "\(doc.currency) \(Money.format(doc.subtotal))")
                if doc.discount > 0.004 {
                    drawTotalLine("Discount / Credit", "-\(doc.currency) \(Money.format(doc.discount))", color: emerald)
                }
                if doc.feeAmount > 0.004 {
                    drawTotalLine(doc.feeLabel, "\(doc.currency) \(Money.format(doc.feeAmount))")
                }
                if doc.vatAmount > 0.004 || !doc.trnNumber.isEmpty {
                    drawTotalLine(doc.vatLabel, "\(doc.currency) \(Money.format(doc.vatAmount))")
                }

                drawDivider(at: y, color: ink, thickness: 1.5)
                y += 10
                drawTotalLine("Grand Total", "\(doc.currency) \(Money.format(doc.grandTotal))", color: coral, bold: true, fontSize: 14)

                // Footer
                let footerY = pageRect.height - margin - 24
                drawDivider(at: footerY - 10)
                _ = drawText(
                    "Official Computer-Generated Tax Invoice • Lipslay Marketplace (https://lipslay.ae)",
                    x: margin,
                    yPos: footerY,
                    width: contentWidth,
                    font: .systemFont(ofSize: 9.5, weight: .regular),
                    color: muted,
                    align: .center
                )
            }
            return outURL
        } catch {
            return nil
        }
    }

    // MARK: - Print Invoice (`UIPrintInteractionController`)

    private func printInvoice(_ doc: CustomerTaxInvoiceDocument) {
        let targetURL = pdfURL ?? generateA4PDF(for: doc)
        guard let url = targetURL else {
            printErrorMessage = "Unable to generate PDF for printing."
            return
        }
        guard UIPrintInteractionController.canPrint(url) else {
            printErrorMessage = "Printing is not supported for this document on this device."
            return
        }

        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .general
        info.jobName = "Lipslay Invoice \(doc.invoiceNumber)"
        controller.printInfo = info
        controller.printingItem = url
        controller.present(animated: true) { _, completed, error in
            if let error, !completed {
                Task { @MainActor in
                    printErrorMessage = error.localizedDescription
                }
            }
        }
    }

    // MARK: - Parsing Helpers

    private func firstNonEmpty(in sources: [LipslayJSON], keys: [String]) -> String? {
        for src in sources {
            for k in keys {
                let raw = src.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
                if !raw.isEmpty
                    && raw.caseInsensitiveCompare("null") != .orderedSame
                    && raw.caseInsensitiveCompare("undefined") != .orderedSame {
                    return raw
                }
            }
        }
        return nil
    }

    private func firstNonNegativeDouble(in sources: [LipslayJSON], keys: [String]) -> Double? {
        for src in sources {
            for k in keys {
                guard let obj = src.object, let rawVal = obj[k], !(rawVal is NSNull) else { continue }
                if let num = rawVal as? NSNumber {
                    let d = num.doubleValue
                    if !d.isNaN && d >= 0 { return d }
                } else if let str = rawVal as? String {
                    let clean = str
                        .replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: ",", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = Double(clean), !d.isNaN && d >= 0 { return d }
                }
            }
        }
        return nil
    }

    private func firstPositiveDouble(in sources: [LipslayJSON], keys: [String]) -> Double? {
        for src in sources {
            for k in keys {
                guard let obj = src.object, let rawVal = obj[k], !(rawVal is NSNull) else { continue }
                if let num = rawVal as? NSNumber {
                    let d = num.doubleValue
                    if !d.isNaN && d > 0 { return d }
                } else if let str = rawVal as? String {
                    let clean = str
                        .replacingOccurrences(of: "AED", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: ",", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if let d = Double(clean), !d.isNaN && d > 0 { return d }
                }
            }
        }
        return nil
    }

    private func formatDate(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let tIdx = trimmed.firstIndex(of: "T"), trimmed.distance(from: trimmed.startIndex, to: tIdx) >= 10 {
            return String(trimmed[..<tIdx])
        }
        return trimmed
    }

    private func formatPaymentMethod(_ raw: String) -> String {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch clean {
        case "stripe", "card", "online_card", "credit_card", "debit_card", "stripe_card":
            return "Stripe Card"
        case "wallet", "lipslay_wallet", "customer-wallet", "cash_wallet":
            return "Lipslay Wallet"
        case "cod", "cash", "cash on delivery", "cash_on_delivery":
            return "Cash"
        case "loyalty", "loyalty_reward", "free":
            return "Lipslay Loyalty Reward"
        default:
            if clean.isEmpty { return "Card / Wallet" }
            return clean.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}
