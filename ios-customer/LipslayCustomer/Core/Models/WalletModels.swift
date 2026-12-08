import Foundation

/// Strictly-typed wallet models matching the backend v1 JSON contract
/// (parity with `data/WalletModels.kt` + `data/WalletRepository.kt`).

struct WalletBalance {
    let balance: Double
    let currency: String

    static func from(_ json: LipslayJSON) -> WalletBalance {
        WalletBalance(
            balance: Money.amount(json.value("balance").raw ?? json.raw),
            currency: json.string("currency").isEmpty ? "AED" : json.string("currency")
        )
    }

    static func fromBalanceObject(_ json: LipslayJSON) -> WalletBalance {
        let wallet = json.json("wallet")
        let source = wallet.raw == nil ? json : wallet
        return WalletBalance(
            balance: Money.amount(source.value("balance").raw ?? source.raw),
            currency: source.string("currency").isEmpty ? "AED" : source.string("currency")
        )
    }
}

struct SavedCardItem: Identifiable, Equatable {
    let id: String // Stripe `pm_...`
    let brand: String
    let last4: String
    let expMonth: Int
    let expYear: Int
    let isDefault: Bool

    var displayLabel: String {
        "\(brand.uppercased()) •••• \(last4)"
    }

    var expiryLabel: String {
        guard expMonth > 0 && expYear > 0 else { return "" }
        let shortYear = expYear % 100
        return String(format: "%02d/%02d", expMonth, shortYear)
    }

    static func from(_ json: LipslayJSON) -> SavedCardItem? {
        let cardObj = json.json("card").object != nil ? json.json("card") : json
        let pmId = json.string("id", default: json.string("payment_method_id", default: json.string("stripe_payment_method_id")))
        let last4 = cardObj.string("last4", default: json.string("last4"))
        guard !pmId.isEmpty || !last4.isEmpty else { return nil }
        return SavedCardItem(
            id: pmId.isEmpty ? "pm_\(last4)" : pmId,
            brand: cardObj.string("brand", default: json.string("brand", default: "Card")),
            last4: last4.isEmpty ? "0000" : last4,
            expMonth: cardObj.int("exp_month", default: json.int("exp_month")),
            expYear: cardObj.int("exp_year", default: json.int("exp_year")),
            isDefault: json.bool("is_default", default: json.bool("default"))
        )
    }
}

struct WalletLedgerEntry: Identifiable {
    let id = UUID()
    let transactionId: String
    let date: String
    let reference: String?
    let descriptionText: String
    let direction: String
    let status: String
    let amount: Double
    let runningBalance: Double
    let currency: String

    var isCredit: Bool {
        let d = direction.lowercased()
        return d.contains("credit") || d == "in" || d == "deposit" || d == "topup"
    }

    static func from(_ json: LipslayJSON) -> WalletLedgerEntry {
        let ref = json.string("reference", default: json.string("title", default: json.string("type")))
        let txId = json.string("transaction_id", default: json.string("id", default: UUID().uuidString.prefix(8).uppercased()))
        let desc = json.string("description", default: json.string("note", default: ref))
        let rawDir = json.string("direction", default: json.string("entry_type", default: json.double("amount") >= 0 ? "credit" : "debit"))
        let dateStr = json.string("date", default: json.string("created_at", default: "Recent"))
        return WalletLedgerEntry(
            transactionId: txId,
            date: dateStr,
            reference: ref.isEmpty ? nil : ref,
            descriptionText: desc,
            direction: rawDir,
            status: json.string("status", default: "completed"),
            amount: abs(Money.amount(json.value("amount").raw ?? json.value("amount_aed").raw)),
            runningBalance: Money.amount(json.value("running_balance").raw ?? json.value("balance_after").raw),
            currency: json.string("currency").isEmpty ? "AED" : json.string("currency")
        )
    }
}

struct WalletStatementPage {
    let entries: [WalletLedgerEntry]
    let page: Int
    let lastPage: Int
    let total: Int

    static func from(_ json: LipslayJSON, page: Int) -> WalletStatementPage {
        let data = json.jsonArray("data")
        let meta = json.json("meta")
        return WalletStatementPage(
            entries: data.map { WalletLedgerEntry.from($0) },
            page: page,
            lastPage: meta.int("last_page", default: page),
            total: meta.int("total", default: data.count)
        )
    }
}
