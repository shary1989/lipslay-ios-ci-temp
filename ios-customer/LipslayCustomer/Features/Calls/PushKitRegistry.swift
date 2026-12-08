import Foundation
import Combine
import PushKit

/// PushKit VoIP registry — wakes a backgrounded or terminated iOS app for native CallKit ringing.
///
/// SAFETY RULES:
///  1. Registers the `.voip` hex token via `POST /device-token` with `voip_token` so backend
///     `CustomerOrdersAndPaymentsTrait` saves `voip_token` without breaking APNs/FCM registration.
///  2. iOS 13+ CRITICAL RULE: `didReceiveIncomingPushWith` ALWAYS synchronously reports a call to
///     `CXProvider.reportNewIncomingCall` with ZERO early returns so iOS never terminates the app.
final class PushKitRegistry: NSObject, PKPushRegistryDelegate {
    static let shared = PushKitRegistry()

    private var registry: PKPushRegistry?
    private(set) var voipToken: String?
    private var authCancellable: AnyCancellable?

    override init() {
        super.init()
        authCancellable = SessionStore.shared.$token
            .receive(on: DispatchQueue.main)
            .sink { [weak self] token in
                guard let self else { return }
                let clean = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty {
                    self.syncVoipTokenIfAvailable()
                }
            }
    }

    func register() {
        guard registry == nil else { return }
        let reg = PKPushRegistry(queue: DispatchQueue.main)
        reg.delegate = self
        reg.desiredPushTypes = [.voIP]
        registry = reg
    }

    func syncVoipTokenIfAvailable() {
        guard let token = voipToken, !token.isEmpty, SessionStore.shared.isLoggedIn else { return }
        Task {
            _ = try? await AppEnvironment.shared.api.post("/device-token", [
                "voip_token": token,
                "token": token,
                "platform": "ios",
                "device_type": "ios",
                "app": "customer"
            ])
        }
    }

    // MARK: - PKPushRegistryDelegate

    func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        voipToken = token
        syncVoipTokenIfAvailable()
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        if type == .voIP {
            voipToken = nil
        }
    }

    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        // CRITICAL iOS 13+ PushKit Rule: ZERO early returns — synchronously report to CXProvider every time.
        CallKitProvider.shared.reportIncomingFromVoipPush(
            payload: payload.dictionaryPayload,
            completion: completion
        )
    }
}
