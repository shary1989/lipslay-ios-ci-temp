import Foundation
import Combine
import UIKit
import UserNotifications
import FirebaseCore
import FirebaseMessaging

/// Firebase Cloud Messaging + APNs integration (parity with `CustomerPush.kt`).
/// Strictly sends ONLY APNs/FCM notification tokens to `/device-token` — NEVER VoIP tokens.
final class PushService: NSObject, UNUserNotificationCenterDelegate, MessagingDelegate {
    static let shared = PushService()

    private var api: ApiClient { AppEnvironment.shared.api }
    private(set) var fcmToken: String?
    private(set) var apnsHexToken: String?
    private var authCancellable: AnyCancellable?

    override init() {
        super.init()
        authCancellable = SessionStore.shared.$token
            .receive(on: DispatchQueue.main)
            .sink { [weak self] token in
                guard let self else { return }
                let trimmed = (token ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return }
                if let fcm = self.fcmToken, !fcm.isEmpty {
                    self.registerToken(fcm)
                } else if let apns = self.apnsHexToken, !apns.isEmpty {
                    self.registerToken(apns)
                }
            }
    }

    func configureDelegateOnly() {
        UNUserNotificationCenter.current().delegate = self
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().delegate = self
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        DispatchQueue.main.async {
            UIApplication.shared.registerForRemoteNotifications()
        }
    }

    @MainActor
    func requestAuthorizationAsync() async -> Bool {
        UNUserNotificationCenter.current().delegate = self
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        if settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional {
            UIApplication.shared.registerForRemoteNotifications()
            return true
        }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        UIApplication.shared.registerForRemoteNotifications()
        return granted
    }

    func requestAuthorizationOnly() {
        requestAuthorization()
    }

    /// Called by `AppDelegate.didRegisterForRemoteNotificationsWithDeviceToken`.
    func didRegister(deviceToken: Data) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        if !hex.isEmpty {
            apnsHexToken = hex
        }
        if FirebaseApp.app() != nil {
            Messaging.messaging().apnsToken = deviceToken
        } else if !hex.isEmpty {
            registerToken(hex)
        }
    }

    /// Call once after `FirebaseApp.configure()` to observe token refresh.
    func start() {
        guard FirebaseApp.app() != nil else { return }
        Messaging.messaging().delegate = self
        Messaging.messaging().token { [weak self] token, _ in
            self?.fcmToken = token
            self?.registerToken(token)
        }
    }

    // MARK: - MessagingDelegate

    func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        self.fcmToken = fcmToken
        registerToken(fcmToken)
    }

    /// Parity with `CustomerPush.registerToken()` — registers standard push token (NEVER VoIP token).
    func registerToken(_ token: String?) {
        guard let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else { return }
        guard SessionStore.shared.isLoggedIn else { return }
        var payload: [String: Any] = [
            "device_token": token,
            "platform": "ios",
            "device_type": "Customer App"
        ]
        if let apnsHexToken, !apnsHexToken.isEmpty {
            payload["apns_token"] = apnsHexToken
        }
        Task {
            _ = try? await api.post("/device-token", payload)
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        route(userInfo: response.notification.request.content.userInfo)
        completionHandler()
    }

    /// Route an incoming FCM / APNs data payload.
    func route(userInfo: [AnyHashable: Any]) {
        let nestedData: [AnyHashable: Any] = {
            if let dict = userInfo["data"] as? [AnyHashable: Any] {
                return dict
            }
            if let str = userInfo["data"] as? String,
               let data = str.data(using: .utf8),
               let dict = try? JSONSerialization.jsonObject(with: data) as? [AnyHashable: Any] {
                return dict
            }
            return [:]
        }()
        var merged = userInfo
        for (k, v) in nestedData where merged[k] == nil {
            merged[k] = v
        }

        let kind = (merged["kind"] as? String) ?? (merged["type"] as? String) ?? ""

        if kind == "incoming_call" {
            let rawCallId = (merged["call_id"] as? String)
                ?? (merged["call_id"].map { "\($0)" })
                ?? (merged["incoming_call_id"] as? String)
                ?? (merged["incoming_call_id"].map { "\($0)" })
                ?? ""
            let callId = rawCallId.trimmingCharacters(in: .whitespacesAndNewlines)
            if !callId.isEmpty {
                let isVideo = (merged["video"] as? Bool) == true
                    || (merged["video"] as? Int) == 1
                    || (merged["video"] as? String) == "1"
                    || (merged["video"] as? String)?.lowercased() == "true"
                    || (merged["incoming_call_video"] as? String) == "1"
                let link = IncomingCallDeepLink(
                    callId: callId,
                    chatUuid: (merged["chat_uuid"] as? String) ?? "",
                    video: isVideo,
                    callerName: (merged["caller_name"] as? String) ?? ""
                )
                DeepLinks.incomingCall.stash(link)
                CallKitProvider.shared.reportIncoming(
                    callId: callId,
                    chatUuid: link.chatUuid,
                    callerName: link.callerName,
                    video: link.video
                )
            }
            return
        }

        routeDefault(merged)
    }

    private func routeDefault(_ userInfo: [AnyHashable: Any]) {
        if let chatUuid = userInfo["chat_uuid"] as? String, !chatUuid.isEmpty {
            DeepLinks.tabSelection.stash(0)
            DeepLinks.chat.stash(ChatDeepLink(chatUuid: chatUuid))
        } else {
            let orderId = (userInfo["order_id"] as? Int) ?? Int("\(userInfo["order_id"] ?? "")") ?? 0
            if orderId > 0 {
                DeepLinks.order.stash(OrderDeepLink(orderId: orderId))
            }
        }
    }
}
