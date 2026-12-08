import Foundation
import UIKit
import Stripe
import StripePaymentSheet

/// Authentication context presenting 3D-Secure challenges from the topmost active `UIViewController`.
private final class StripeHostAuthenticationContext: NSObject, STPAuthenticationContext {
    private weak var hostController: UIViewController?

    init(hostController: UIViewController?) {
        self.hostController = hostController
        super.init()
    }

    func authenticationPresentingViewController() -> UIViewController {
        if let top = StripeService.topViewController(from: hostController) {
            return top
        }
        return hostController ?? UIViewController()
    }
}

/// Stripe Live Billing Bridge (`LOCK-163` parity with `StripePaymentBridge.kt`).
///
/// Supports:
///  1. Real-time inline card tokenization (`createCardPaymentMethod` -> `pm_...`)
///  2. Real-time inline PaymentIntent confirmation with native in-app 3D-Secure (`confirmInlineCardPayment`)
///  3. Real-time inline SetupIntent confirmation for saving cards (`confirmInlineSetupIntent`)
///  4. Stripe `PaymentSheet` (`presentPayment`) fallback when inline fields are left blank
///
/// ZERO SECRETS HARDCODED: Publishable key is resolved dynamically at runtime from
/// `/account/wallet`, `/app-config`, `/v1/universal/rewards/dashboard`, or intent responses.
@MainActor
final class StripeService {
    static let shared = StripeService()

    private var cachedLiveKey: String = ""

    /// Walks the active window's `presentedViewController` chain so presenting
    /// `PaymentSheet` or 3DS challenges from inside a SwiftUI `.sheet` never fails.
    nonisolated static func topViewController(from base: UIViewController? = nil) -> UIViewController? {
        MainActor.assumeIsolated {
            let root: UIViewController? = base ?? {
                let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
                let window = scene?.windows.first(where: { $0.isKeyWindow })
                    ?? scene?.windows.first(where: { $0.rootViewController != nil })
                return window?.rootViewController
            }()
            guard var top = root else { return nil }
            while let next = top.presentedViewController, !next.isBeingDismissed {
                top = next
            }
            return top
        }
    }

    /// Validates that a Stripe publishable key is non-empty and strictly a LIVE key (`pk_live_`).
    nonisolated static func isValidLivePublishableKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.lowercased().hasPrefix("pk_live_")
    }

    func cachePublishableKeyIfValid(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.isValidLivePublishableKey(trimmed) {
            cachedLiveKey = trimmed
            STPAPIClient.shared.publishableKey = trimmed
        }
    }

    /// Dynamically resolves the live Stripe publishable key from memory or backend config endpoints.
    func resolvePublishableKey(preferred: String = "") async throws -> String {
        let direct = preferred.trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty {
            guard Self.isValidLivePublishableKey(direct) else {
                throw ApiError(message: "Non-live Stripe key rejected by LOCK-163 policy.", code: 422)
            }
            cachePublishableKeyIfValid(direct)
            return direct
        }

        if Self.isValidLivePublishableKey(cachedLiveKey) {
            STPAPIClient.shared.publishableKey = cachedLiveKey
            return cachedLiveKey
        }

        if let existing = STPAPIClient.shared.publishableKey, Self.isValidLivePublishableKey(existing) {
            cachedLiveKey = existing
            return existing
        }

        let api = AppEnvironment.shared.api
        let probePaths = ["/account/wallet", "/app-config", "/v1/universal/rewards/dashboard"]
        for path in probePaths {
            if let res = try? await api.get(path) {
                let data = res.json("data").object != nil ? res.json("data") : res
                let candidates = [
                    data.string("stripe_publishable_key"),
                    data.string("publishable_key"),
                    data.string("publishableKey"),
                    data.string("pk"),
                    res.string("stripe_publishable_key"),
                    res.string("publishable_key"),
                    res.string("pk")
                ]
                if let valid = candidates.first(where: { Self.isValidLivePublishableKey($0) }) {
                    let clean = valid.trimmingCharacters(in: .whitespacesAndNewlines)
                    cachePublishableKeyIfValid(clean)
                    return clean
                }
            }
        }

        throw ApiError(message: "Live Stripe publishable key could not be resolved from server.", code: 503)
    }

    // MARK: - Inline Card Validation & Params Builder

    private func buildCardPaymentMethodParams(
        number: String,
        expMonth: Int,
        expYear: Int,
        cvc: String,
        cardholderName: String?
    ) throws -> STPPaymentMethodParams {
        let digits = number.filter(\.isNumber)
        guard (13...19).contains(digits.count) else {
            throw ApiError(message: "Please enter a valid 16-digit card number.", code: 422)
        }
        guard (1...12).contains(expMonth) else {
            throw ApiError(message: "Card expiry month must be between 01 and 12.", code: 422)
        }
        let normalizedYear = expYear < 100 ? (2000 + expYear) : expYear
        let currentYear = Calendar.current.component(.year, from: Date())
        let currentMonth = Calendar.current.component(.month, from: Date())
        if normalizedYear < currentYear || (normalizedYear == currentYear && expMonth < currentMonth) {
            throw ApiError(message: "This card has expired. Please check MM/YY.", code: 422)
        }
        let cleanCvc = cvc.filter(\.isNumber)
        guard (3...4).contains(cleanCvc.count) else {
            throw ApiError(message: "Please enter the 3 or 4 digit CVC/CVV security code.", code: 422)
        }

        let cardParams = STPPaymentMethodCardParams()
        cardParams.number = digits
        cardParams.expMonth = NSNumber(value: expMonth)
        cardParams.expYear = NSNumber(value: normalizedYear % 100)
        cardParams.cvc = cleanCvc

        let billing = STPPaymentMethodBillingDetails()
        let trimmedHolder = (cardholderName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHolder.isEmpty {
            billing.name = trimmedHolder
        }

        return STPPaymentMethodParams(card: cardParams, billingDetails: billing, metadata: nil)
    }

    // MARK: - 1. Create `pm_...` PaymentMethod (`STPAPIClient.shared.createPaymentMethod`)

    func createCardPaymentMethod(
        number: String,
        expMonth: Int,
        expYear: Int,
        cvc: String,
        cardholderName: String? = nil,
        publishableKey: String = ""
    ) async throws -> String {
        let resolvedKey = try await resolvePublishableKey(preferred: publishableKey)
        STPAPIClient.shared.publishableKey = resolvedKey
        let pmParams = try buildCardPaymentMethodParams(
            number: number,
            expMonth: expMonth,
            expYear: expYear,
            cvc: cvc,
            cardholderName: cardholderName
        )

        return try await withCheckedThrowingContinuation { continuation in
            STPAPIClient.shared.createPaymentMethod(with: pmParams) { paymentMethod, error in
                if let pmId = paymentMethod?.stripeId, !pmId.isEmpty {
                    continuation.resume(returning: pmId)
                } else {
                    let msg = error?.localizedDescription ?? "Card verification failed. Please check your card details."
                    continuation.resume(throwing: ApiError(message: msg, code: 402))
                }
            }
        }
    }

    // MARK: - 2. Confirm Inline Card Payment (`STPPaymentHandler.shared().confirmPayment` + 3D-Secure)

    func confirmInlineCardPayment(
        clientSecret: String,
        number: String,
        expMonth: Int,
        expYear: Int,
        cvc: String,
        cardholderName: String? = nil,
        publishableKey: String = ""
    ) async throws -> String {
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
            throw ApiError(message: "Missing Stripe payment client secret.", code: 422)
        }
        let resolvedKey = try await resolvePublishableKey(preferred: publishableKey)
        STPAPIClient.shared.publishableKey = resolvedKey

        let pmParams = try buildCardPaymentMethodParams(
            number: number,
            expMonth: expMonth,
            expYear: expYear,
            cvc: cvc,
            cardholderName: cardholderName
        )

        if secret.hasPrefix("seti_") {
            return try await confirmInlineSetupIntent(
                clientSecret: secret,
                paymentMethodParams: pmParams
            )
        }

        let intentParams = STPPaymentIntentParams(clientSecret: secret)
        intentParams.paymentMethodParams = pmParams
        intentParams.returnURL = "lipslay://stripe-redirect"

        let authContext = StripeHostAuthenticationContext(hostController: Self.topViewController())
        let fallbackIntentId = secret.components(separatedBy: "_secret_").first ?? ""

        return try await withCheckedThrowingContinuation { continuation in
            STPPaymentHandler.shared().confirmPayment(intentParams, with: authContext) { status, paymentIntent, error in
                switch status {
                case .succeeded:
                    let resolvedId = paymentIntent?.stripeId ?? fallbackIntentId
                    continuation.resume(returning: resolvedId)
                case .canceled:
                    continuation.resume(throwing: ApiError(message: "3D-Secure authentication was cancelled.", code: 400))
                case .failed:
                    let msg = error?.localizedDescription ?? "Card payment was declined by issuer."
                    continuation.resume(throwing: ApiError(message: msg, code: 402))
                @unknown default:
                    continuation.resume(throwing: ApiError(message: "Unexpected payment confirmation state.", code: 402))
                }
            }
        }
    }

    /// Confirms an existing PaymentIntent `client_secret` that requires 3DS action (`requires_action`) or uses a saved `pm_...`.
    func confirmPaymentIntentWithMethodId(
        clientSecret: String,
        paymentMethodId: String? = nil,
        publishableKey: String = ""
    ) async throws -> String {
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else {
            throw ApiError(message: "Missing Stripe client secret.", code: 422)
        }
        let resolvedKey = try await resolvePublishableKey(preferred: publishableKey)
        STPAPIClient.shared.publishableKey = resolvedKey

        let intentParams = STPPaymentIntentParams(clientSecret: secret)
        if let pmId = paymentMethodId?.trimmingCharacters(in: .whitespacesAndNewlines), !pmId.isEmpty {
            intentParams.paymentMethodId = pmId
        }
        intentParams.returnURL = "lipslay://stripe-redirect"

        let authContext = StripeHostAuthenticationContext(hostController: Self.topViewController())
        let fallbackIntentId = secret.components(separatedBy: "_secret_").first ?? ""

        return try await withCheckedThrowingContinuation { continuation in
            STPPaymentHandler.shared().confirmPayment(intentParams, with: authContext) { status, paymentIntent, error in
                switch status {
                case .succeeded:
                    continuation.resume(returning: paymentIntent?.stripeId ?? fallbackIntentId)
                case .canceled:
                    continuation.resume(throwing: ApiError(message: "Card verification was cancelled.", code: 400))
                case .failed:
                    continuation.resume(throwing: ApiError(message: error?.localizedDescription ?? "Card payment failed.", code: 402))
                @unknown default:
                    continuation.resume(throwing: ApiError(message: "Card payment could not be verified.", code: 402))
                }
            }
        }
    }

    private func confirmInlineSetupIntent(
        clientSecret: String,
        paymentMethodParams: STPPaymentMethodParams
    ) async throws -> String {
        let setupParams = STPSetupIntentConfirmParams(clientSecret: clientSecret)
        setupParams.paymentMethodParams = paymentMethodParams
        setupParams.returnURL = "lipslay://stripe-redirect"

        let authContext = StripeHostAuthenticationContext(hostController: Self.topViewController())
        return try await withCheckedThrowingContinuation { continuation in
            STPPaymentHandler.shared().confirmSetupIntent(setupParams, with: authContext) { status, setupIntent, error in
                switch status {
                case .succeeded:
                    let pmId = setupIntent?.paymentMethodID ?? setupIntent?.stripeID ?? ""
                    continuation.resume(returning: pmId)
                case .canceled:
                    continuation.resume(throwing: ApiError(message: "Card setup was cancelled.", code: 400))
                case .failed:
                    continuation.resume(throwing: ApiError(message: error?.localizedDescription ?? "Unable to save card.", code: 402))
                @unknown default:
                    continuation.resume(throwing: ApiError(message: "Card setup did not complete.", code: 402))
                }
            }
        }
    }

    // MARK: - 3. Stripe `PaymentSheet` Fallback (when inline card fields are empty)

    func presentPayment(
        clientSecret: String,
        publishableKey: String,
        customerId: String? = nil,
        ephemeralKey: String? = nil
    ) async -> Bool {
        guard let presenter = Self.topViewController() else { return false }
        return await presentPayment(
            presenting: presenter,
            clientSecret: clientSecret,
            publishableKey: publishableKey,
            customerId: customerId,
            ephemeralKey: ephemeralKey
        )
    }

    func presentPayment(
        presenting: UIViewController,
        clientSecret: String,
        publishableKey: String,
        customerId: String? = nil,
        ephemeralKey: String? = nil
    ) async -> Bool {
        let secret = clientSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !secret.isEmpty else { return false }

        guard let resolvedKey = try? await resolvePublishableKey(preferred: publishableKey) else {
            return false
        }
        STPAPIClient.shared.publishableKey = resolvedKey

        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = "Lipslay UAE"
        configuration.allowsDelayedPaymentMethods = false
        configuration.returnURL = "lipslay://stripe-redirect"

        if let cid = customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !cid.isEmpty,
           let eph = ephemeralKey?.trimmingCharacters(in: .whitespacesAndNewlines), !eph.isEmpty {
            configuration.customer = .init(id: cid, ephemeralKeySecret: eph)
        }

        let sheet: PaymentSheet
        if secret.hasPrefix("seti_") {
            sheet = PaymentSheet(setupIntentClientSecret: secret, configuration: configuration)
        } else {
            sheet = PaymentSheet(paymentIntentClientSecret: secret, configuration: configuration)
        }

        let host = Self.topViewController(from: presenting) ?? presenting

        return await withCheckedContinuation { continuation in
            sheet.present(from: host) { result in
                switch result {
                case .completed:
                    continuation.resume(returning: true)
                case .canceled, .failed:
                    continuation.resume(returning: false)
                }
            }
        }
    }
}
