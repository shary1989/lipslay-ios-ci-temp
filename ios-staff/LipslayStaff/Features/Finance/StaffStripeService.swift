import Foundation
import UIKit
import SwiftUI
import Stripe
import StripePaymentSheet

// MARK: - Top-Most UIViewController Authentication Context for Stripe 3D-Secure (`LOCK-163`)

@MainActor
final class StaffStripeAuthContext: NSObject, STPAuthenticationContext {
    nonisolated func authenticationPresentingViewController() -> UIViewController {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                Self.resolveTopViewController() ?? UIViewController()
            }
        } else {
            return DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    Self.resolveTopViewController() ?? UIViewController()
                }
            }
        }
    }

    static func resolveTopViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }

        let keyWindow = scenes
            .flatMap { $0.windows }
            .first(where: { $0.isKeyWindow })
            ?? scenes.flatMap { $0.windows }.first

        var current = keyWindow?.rootViewController
        while let presented = current?.presentedViewController {
            current = presented
        }
        if let nav = current as? UINavigationController {
            return nav.visibleViewController ?? nav
        }
        if let tab = current as? UITabBarController {
            return tab.selectedViewController ?? tab
        }
        return current
    }
}

// MARK: - Production Stripe Native SDK Service (`LOCK-163` — Zero Raw Card PAN REST Posts, Zero Hardcoded Keys)

@MainActor
final class StaffStripeService {
    static let shared = StaffStripeService()

    private let authContext = StaffStripeAuthContext()
    private var cachedPublishableKey: String = ""

    private init() {}

    /// Dynamically resolves the live/test Stripe publishable key from backend config endpoints — NEVER hardcoded!
    func resolvePublishableKey(preferred: String = "") async throws -> String {
        let cleanPreferred = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanPreferred.hasPrefix("pk_") {
            cachedPublishableKey = cleanPreferred
            return cleanPreferred
        }
        if cachedPublishableKey.hasPrefix("pk_") {
            return cachedPublishableKey
        }

        let configPaths = ["app-config", "account/wallet", "v1/universal/rewards/dashboard"]
        for path in configPaths {
            if let res = try? await StaffAPIClient.shared.get(path) {
                let dataObj = res.dict("data") ?? res.dict("wallet") ?? res
                let candidate = [
                    dataObj.string("stripe_publishable_key"),
                    dataObj.string("publishable_key"),
                    dataObj.string("stripe_key"),
                    dataObj.string("pk"),
                    res.string("stripe_publishable_key"),
                    res.string("publishable_key"),
                    res.string("stripe_key")
                ].first(where: { $0.hasPrefix("pk_") }) ?? ""

                if !candidate.isEmpty {
                    cachedPublishableKey = candidate
                    return candidate
                }
            }
        }

        throw StaffApiError(
            message: "Stripe publishable key could not be loaded from server configuration. Please pull to refresh and try again.",
            code: 503
        )
    }

    static func parseExpiry(_ mmYY: String) throws -> (month: UInt, year: UInt) {
        let digits = mmYY.filter(\.isNumber)
        guard digits.count >= 4 else {
            throw StaffApiError(message: "Please enter card expiry in MM/YY format.", code: 400)
        }
        let mStr = String(digits.prefix(2))
        let yStr = String(digits.dropFirst(2).prefix(2))
        guard let month = UInt(mStr), (1...12).contains(month),
              let shortYear = UInt(yStr) else {
            throw StaffApiError(message: "Invalid card expiry month or year.", code: 400)
        }
        return (month, 2000 + shortYear)
    }

    static func detectCardBrand(_ digitsOnly: String) -> String {
        if digitsOnly.hasPrefix("4") { return "VISA" }
        if digitsOnly.hasPrefix("5") || digitsOnly.hasPrefix("2") { return "MASTERCARD" }
        if digitsOnly.hasPrefix("34") || digitsOnly.hasPrefix("37") { return "AMEX" }
        return "CARD"
    }

    /// 1. Tokenizes & confirms a PaymentIntent with in-app 3D-Secure (`STPPaymentHandler.shared().confirmPayment`).
    func confirmInlineCardPayment(
        clientSecret: String,
        number: String,
        expMonth: UInt,
        expYear: UInt,
        cvc: String,
        cardholderName: String,
        publishableKey: String
    ) async throws -> String {
        let resolvedPK = try await resolvePublishableKey(preferred: publishableKey)
        let cleanSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanSecret.contains("_secret_") else {
            throw StaffApiError(message: "Invalid payment session received from server.", code: 422)
        }

        let cleanDigits = number.filter(\.isNumber)
        let cleanCvc = cvc.filter(\.isNumber)
        guard cleanDigits.count >= 15, cleanCvc.count >= 3 else {
            throw StaffApiError(message: "Please enter a valid 16-digit card number and 3/4-digit CVC.", code: 400)
        }

        StripeAPI.defaultPublishableKey = resolvedPK
        let apiClient = STPAPIClient(publishableKey: resolvedPK)
        STPPaymentHandler.shared().apiClient = apiClient

        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = cleanDigits
        cardParams.expMonth = NSNumber(value: expMonth)
        cardParams.expYear = NSNumber(value: expYear)
        cardParams.cvc = cleanCvc

        let billingDetails = STPPaymentMethodBillingDetails()
        let trimmedHolder = cardholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHolder.isEmpty {
            billingDetails.name = trimmedHolder
        }
        let email = StaffSessionStore.shared.email.trimmingCharacters(in: .whitespacesAndNewlines)
        if !email.isEmpty {
            billingDetails.email = email
        }

        let paymentMethodParams = STPPaymentMethodParams(
            card: cardParams,
            billingDetails: billingDetails,
            metadata: nil
        )

        let intentParams = STPPaymentIntentParams(clientSecret: cleanSecret)
        intentParams.paymentMethodParams = paymentMethodParams
        intentParams.returnURL = "lipslaystaff://stripe-redirect"

        return try await withCheckedThrowingContinuation { continuation in
            STPPaymentHandler.shared().confirmPayment(intentParams, with: self.authContext) { status, paymentIntent, error in
                switch status {
                case .succeeded:
                    let piId = paymentIntent?.stripeId
                        ?? String(cleanSecret.components(separatedBy: "_secret_").first ?? "")
                    continuation.resume(returning: piId)
                case .canceled:
                    continuation.resume(throwing: StaffApiError(message: "3D-Secure verification was cancelled.", code: 499))
                case .failed:
                    let msg = error?.localizedDescription ?? "Card payment was declined by your bank."
                    continuation.resume(throwing: StaffApiError(message: msg, code: 402))
                @unknown default:
                    continuation.resume(throwing: StaffApiError(message: "Unexpected payment status.", code: 500))
                }
            }
        }
    }

    /// 2. Creates a tokenized Stripe `PaymentMethod` (`pm_...`) via `STPAPIClient` for `payment_method = "card_direct"`.
    func createCardPaymentMethod(
        number: String,
        expMonth: UInt,
        expYear: UInt,
        cvc: String,
        cardholderName: String,
        publishableKey: String
    ) async throws -> String {
        let resolvedPK = try await resolvePublishableKey(preferred: publishableKey)
        let cleanDigits = number.filter(\.isNumber)
        let cleanCvc = cvc.filter(\.isNumber)
        guard cleanDigits.count >= 15, cleanCvc.count >= 3 else {
            throw StaffApiError(message: "Please enter a valid card number and CVC.", code: 400)
        }

        StripeAPI.defaultPublishableKey = resolvedPK
        let apiClient = STPAPIClient(publishableKey: resolvedPK)

        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = cleanDigits
        cardParams.expMonth = NSNumber(value: expMonth)
        cardParams.expYear = NSNumber(value: expYear)
        cardParams.cvc = cleanCvc

        let billingDetails = STPPaymentMethodBillingDetails()
        let trimmedHolder = cardholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHolder.isEmpty {
            billingDetails.name = trimmedHolder
        }

        let pmParams = STPPaymentMethodParams(
            card: cardParams,
            billingDetails: billingDetails,
            metadata: nil
        )

        return try await withCheckedThrowingContinuation { continuation in
            apiClient.createPaymentMethod(with: pmParams) { paymentMethod, error in
                if let pmId = paymentMethod?.stripeId, !pmId.isEmpty {
                    continuation.resume(returning: pmId)
                } else {
                    let msg = error?.localizedDescription ?? "Unable to tokenize card details."
                    continuation.resume(throwing: StaffApiError(message: msg, code: 400))
                }
            }
        }
    }

    /// Completes 3D-Secure `requires_action` challenge when `card_direct` backend initiation requests authentication.
    func handleNextAction(
        clientSecret: String,
        publishableKey: String
    ) async throws -> String {
        let resolvedPK = try await resolvePublishableKey(preferred: publishableKey)
        StripeAPI.defaultPublishableKey = resolvedPK
        let apiClient = STPAPIClient(publishableKey: resolvedPK)
        STPPaymentHandler.shared().apiClient = apiClient

        return try await withCheckedThrowingContinuation { continuation in
            STPPaymentHandler.shared().handleNextAction(
                forPayment: clientSecret,
                with: self.authContext,
                returnURL: "lipslaystaff://stripe-redirect"
            ) { status, paymentIntent, error in
                switch status {
                case .succeeded:
                    let piId = paymentIntent?.stripeId
                        ?? String(clientSecret.components(separatedBy: "_secret_").first ?? "")
                    continuation.resume(returning: piId)
                case .canceled:
                    continuation.resume(throwing: StaffApiError(message: "3D-Secure authentication was cancelled.", code: 499))
                case .failed:
                    let msg = error?.localizedDescription ?? "3D-Secure authentication failed."
                    continuation.resume(throwing: StaffApiError(message: msg, code: 402))
                @unknown default:
                    continuation.resume(throwing: StaffApiError(message: "Payment authentication could not complete.", code: 500))
                }
            }
        }
    }

    /// 3. Presents native `StripePaymentSheet.PaymentSheet` when inline card fields are left empty.
    func presentPaymentSheet(
        clientSecret: String,
        publishableKey: String,
        customerId: String? = nil,
        ephemeralKeySecret: String? = nil,
        merchantDisplayName: String = "Lipslay UAE"
    ) async throws -> String {
        let resolvedPK = try await resolvePublishableKey(preferred: publishableKey)
        let cleanSecret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard cleanSecret.contains("_secret_") else {
            throw StaffApiError(message: "Unable to launch Stripe Payment Sheet without a valid client secret.", code: 422)
        }
        guard let topVC = StaffStripeAuthContext.resolveTopViewController() else {
            throw StaffApiError(message: "Unable to find active window to present Stripe Payment Sheet.", code: 500)
        }

        StripeAPI.defaultPublishableKey = resolvedPK
        STPAPIClient.shared.publishableKey = resolvedPK

        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = merchantDisplayName
        configuration.returnURL = "lipslaystaff://stripe-redirect"
        configuration.allowsDelayedPaymentMethods = false
        if let cid = customerId, !cid.isEmpty,
           let eph = ephemeralKeySecret, !eph.isEmpty {
            configuration.customer = .init(id: cid, ephemeralKeySecret: eph)
        }

        let sheet = PaymentSheet(paymentIntentClientSecret: cleanSecret, configuration: configuration)
        let extractedPiId = String(cleanSecret.components(separatedBy: "_secret_").first ?? "")

        return try await withCheckedThrowingContinuation { continuation in
            sheet.present(from: topVC) { result in
                switch result {
                case .completed:
                    continuation.resume(returning: extractedPiId)
                case .canceled:
                    continuation.resume(throwing: StaffApiError(message: "Payment cancelled.", code: 499))
                case .failed(let error):
                    continuation.resume(throwing: StaffApiError(message: error.localizedDescription, code: 402))
                }
            }
        }
    }
}
