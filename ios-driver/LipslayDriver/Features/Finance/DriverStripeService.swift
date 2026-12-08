import Foundation
import UIKit

#if canImport(Stripe)
import Stripe
#endif

#if canImport(StripePaymentSheet)
import StripePaymentSheet
#endif

// MARK: - Stripe Confirmation Outcome (`LOCK-163` Zero Raw PAN, Full 3DS2 In-App)
struct DriverStripeConfirmationOutcome {
    let succeeded: Bool
    let paymentIntentId: String
}

#if canImport(Stripe)
private final class DriverStripeAuthContext: NSObject, STPAuthenticationContext {
    func authenticationPresentingViewController() -> UIViewController {
        if Thread.isMainThread {
            return MainActor.assumeIsolated {
                DriverStripeService.topMostViewController() ?? UIViewController()
            }
        }
        var resolved: UIViewController?
        DispatchQueue.main.sync {
            resolved = MainActor.assumeIsolated {
                DriverStripeService.topMostViewController()
            }
        }
        return resolved ?? UIViewController()
    }
}
#endif

@MainActor
final class DriverStripeService {
    static let shared = DriverStripeService()

    private(set) var cachedPublishableKey: String = ""
    #if canImport(Stripe)
    private let authContext = DriverStripeAuthContext()
    #endif

    private init() {}

    static func handleRedirectURL(_ url: URL) -> Bool {
        #if canImport(Stripe)
        return StripeAPI.handleURLCallback(with: url)
        #else
        return false
        #endif
    }

    static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let activeScene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let root = activeScene?.windows.first(where: { $0.isKeyWindow })?.rootViewController
                ?? activeScene?.windows.first?.rootViewController else {
            return nil
        }
        var current = root
        while let presented = current.presentedViewController {
            current = presented
        }
        return current
    }

    // MARK: - Dynamic Publishable Key Resolution (Zero Hardcoded Secrets!)
    func applyPublishableKey(_ rawKey: String) {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("pk_"), trimmed.count > 24, !trimmed.hasSuffix("_configured") else { return }
        cachedPublishableKey = trimmed
        #if canImport(Stripe)
        StripeAPI.defaultPublishableKey = trimmed
        STPAPIClient.shared.publishableKey = trimmed
        #endif
    }

    func extractPublishableKey(from json: DriverJSON) -> String {
        let dataObj = json.object("data")
        let stripeObj = json.object("stripe") ?? dataObj?.object("stripe")
        let candidates: [String] = [
            json.string("publishable_key"),
            json.string("pk"),
            json.string("stripe_key"),
            json.string("stripe_publishable_key"),
            dataObj?.string("publishable_key") ?? "",
            dataObj?.string("pk") ?? "",
            dataObj?.string("stripe_key") ?? "",
            dataObj?.string("stripe_publishable_key") ?? "",
            stripeObj?.string("publishable_key") ?? "",
            stripeObj?.string("key") ?? "",
            stripeObj?.string("pk") ?? ""
        ]
        for candidate in candidates {
            let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("pk_") && trimmed.count > 24 && !trimmed.hasSuffix("_configured") {
                applyPublishableKey(trimmed)
                return trimmed
            }
        }
        return ""
    }

    func resolvePublishableKey() async -> String {
        if cachedPublishableKey.hasPrefix("pk_") {
            return cachedPublishableKey
        }
        if let plistKey = Bundle.main.object(forInfoDictionaryKey: "STRIPE_PUBLISHABLE_KEY") as? String,
           plistKey.hasPrefix("pk_") {
            applyPublishableKey(plistKey)
            return plistKey
        }
        let discoveryEndpoints = [
            "/account/wallet",
            "/app-config",
            "/v1/universal/rewards/dashboard"
        ]
        for ep in discoveryEndpoints {
            if let res = try? await DriverApiClient.shared.get(ep) {
                let found = extractPublishableKey(from: res)
                if !found.isEmpty {
                    return found
                }
            }
        }
        return cachedPublishableKey
    }

    // MARK: - 1. Tokenize Card via Stripe SDK (`STPAPIClient.shared.createPaymentMethod`)
    func createCardPaymentMethod(
        cardNumber: String,
        expMonth: Int,
        expYear: Int,
        cvc: String,
        cardholderName: String,
        publishableKey: String
    ) async throws -> String {
        applyPublishableKey(publishableKey)
        guard cachedPublishableKey.hasPrefix("pk_") else {
            throw DriverApiError.message("Stripe publishable key unavailable.", 503)
        }

        #if canImport(Stripe)
        let cleanNumber = cardNumber.filter { $0.isNumber }
        let cleanCvc = cvc.filter { $0.isNumber }
        let normalizedYear = expYear < 100 ? (2000 + expYear) : expYear

        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = cleanNumber
        cardParams.expMonth = NSNumber(value: expMonth)
        cardParams.expYear = NSNumber(value: normalizedYear)
        cardParams.cvc = cleanCvc

        let billing = STPPaymentMethodBillingDetails()
        let trimmedHolder = cardholderName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHolder.isEmpty {
            billing.name = trimmedHolder
        }

        let pmParams = STPPaymentMethodParams(card: cardParams, billingDetails: billing, metadata: nil)

        return try await withCheckedThrowingContinuation { continuation in
            STPAPIClient.shared.createPaymentMethod(with: pmParams) { paymentMethod, error in
                if let error {
                    continuation.resume(throwing: DriverApiError.message(error.localizedDescription, 402))
                } else if let pmId = paymentMethod?.stripeId, !pmId.isEmpty {
                    continuation.resume(returning: pmId)
                } else {
                    continuation.resume(throwing: DriverApiError.message("Could not tokenize card details.", 402))
                }
            }
        }
        #else
        throw DriverApiError.message("Stripe iOS SDK is not linked in this build.", 503)
        #endif
    }

    // MARK: - 2. Confirm PaymentIntent with Native In-App 3DS2 (`STPPaymentHandler.shared().confirmPayment`)
    func confirmPaymentIntentWith3DS(
        clientSecret: String,
        publishableKey: String,
        existingPaymentMethodId: String? = nil,
        cardNumber: String = "",
        expMonth: Int = 0,
        expYear: Int = 0,
        cvc: String = "",
        cardholderName: String = ""
    ) async throws -> DriverStripeConfirmationOutcome {
        applyPublishableKey(publishableKey)
        guard cachedPublishableKey.hasPrefix("pk_") else {
            throw DriverApiError.message("Stripe publishable key is not configured.", 503)
        }

        #if canImport(Stripe)
        let intentParams = STPPaymentIntentParams(clientSecret: clientSecret)
        intentParams.returnURL = "lipslaydriver://stripe-redirect"

        if let existingPm = existingPaymentMethodId, !existingPm.isEmpty {
            intentParams.paymentMethodId = existingPm
        } else {
            let cleanNumber = cardNumber.filter { $0.isNumber }
            let cleanCvc = cvc.filter { $0.isNumber }
            let normalizedYear = expYear < 100 ? (2000 + expYear) : expYear

            let cardParams = STPPaymentMethodCardParams()
            cardParams.number = cleanNumber
            cardParams.expMonth = NSNumber(value: expMonth)
            cardParams.expYear = NSNumber(value: normalizedYear)
            cardParams.cvc = cleanCvc

            let billing = STPPaymentMethodBillingDetails()
            let trimmedHolder = cardholderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedHolder.isEmpty {
                billing.name = trimmedHolder
            }
            intentParams.paymentMethodParams = STPPaymentMethodParams(card: cardParams, billingDetails: billing, metadata: nil)
        }

        let context = self.authContext
        return try await withCheckedThrowingContinuation { continuation in
            STPPaymentHandler.shared().confirmPayment(intentParams, with: context) { status, paymentIntent, error in
                switch status {
                case .succeeded:
                    let piId = paymentIntent?.stripeId ?? Self.extractPaymentIntentId(from: clientSecret)
                    continuation.resume(returning: DriverStripeConfirmationOutcome(succeeded: true, paymentIntentId: piId))
                case .canceled:
                    continuation.resume(throwing: DriverApiError.message("3D-Secure verification was canceled.", 400))
                case .failed:
                    let msg = error?.localizedDescription ?? "Card authentication or payment failed."
                    continuation.resume(throwing: DriverApiError.message(msg, 402))
                @unknown default:
                    continuation.resume(throwing: DriverApiError.message("Unexpected payment status.", 402))
                }
            }
        }
        #else
        throw DriverApiError.message("Stripe iOS SDK is not linked in this build.", 503)
        #endif
    }

    // MARK: - 3. Native Stripe `PaymentSheet` Fallback
    func presentPaymentSheet(
        clientSecret: String,
        publishableKey: String,
        customerId: String? = nil,
        ephemeralKey: String? = nil
    ) async throws -> DriverStripeConfirmationOutcome {
        applyPublishableKey(publishableKey)
        guard cachedPublishableKey.hasPrefix("pk_") else {
            throw DriverApiError.message("Stripe publishable key is not configured.", 503)
        }

        #if canImport(StripePaymentSheet)
        guard let presenter = Self.topMostViewController() else {
            throw DriverApiError.message("Unable to present Stripe PaymentSheet right now.", 500)
        }

        var config = PaymentSheet.Configuration()
        config.merchantDisplayName = "Lipslay UAE"
        config.returnURL = "lipslaydriver://stripe-redirect"
        if let cid = customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty,
           let ek = ephemeralKey?.trimmingCharacters(in: .whitespacesAndNewlines), !ek.isEmpty {
            config.customer = .init(id: cid, ephemeralKeySecret: ek)
        }

        let sheet = PaymentSheet(paymentIntentClientSecret: clientSecret, configuration: config)
        return try await withCheckedThrowingContinuation { continuation in
            sheet.present(from: presenter) { result in
                switch result {
                case .completed:
                    let piId = Self.extractPaymentIntentId(from: clientSecret)
                    continuation.resume(returning: DriverStripeConfirmationOutcome(succeeded: true, paymentIntentId: piId))
                case .canceled:
                    continuation.resume(throwing: DriverApiError.message("Payment canceled.", 400))
                case .failed(let error):
                    continuation.resume(throwing: DriverApiError.message(error.localizedDescription, 402))
                }
            }
        }
        #else
        throw DriverApiError.message("Stripe PaymentSheet is not available.", 503)
        #endif
    }

    static func extractPaymentIntentId(from clientSecret: String) -> String {
        if clientSecret.contains("_secret_") {
            return String(clientSecret.components(separatedBy: "_secret_").first ?? "")
        }
        return ""
    }
}
