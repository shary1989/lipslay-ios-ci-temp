import SwiftUI
import UIKit
import UserNotifications
#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

// MARK: - APNs Push Notification Coordinator (`POST /api/device-token` & `POST /api/v1/notifications/unbind-token`)

@MainActor
final class PartnerPushNotificationManager {
    static let shared = PartnerPushNotificationManager()

    private let defaultsKey = "lipslay.partnerhub.pending_apns_token.v1"
    private(set) var apnsHexToken: String?

    private init() {
        if let saved = UserDefaults.standard.string(forKey: defaultsKey),
           !saved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.apnsHexToken = saved.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    func handleRegisteredDeviceToken(_ tokenData: Data) {
        let hex = tokenData.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        apnsHexToken = hex
        UserDefaults.standard.set(hex, forKey: defaultsKey)
        Task {
            await syncApnsTokenIfAuthenticated()
        }
    }

    func syncApnsTokenIfAuthenticated() async {
        guard let bearer = KeychainService.shared.readToken(), !bearer.isEmpty else {
            return
        }
        guard let hex = apnsHexToken, !hex.isEmpty else {
            return
        }
        await PartnerHubApiClient.shared.registerPushDeviceToken(hex, deviceType: "Partner Hub")
    }

    func unbindCurrentTokensBeforeLogout() async {
        guard let bearer = KeychainService.shared.readToken(), !bearer.isEmpty else {
            return
        }
        await PartnerHubApiClient.shared.unbindPushDeviceToken(
            apnsToken: apnsHexToken,
            voipToken: PartnerVoipCallManager.shared.voipToken
        )
    }
}

// MARK: - UIApplicationDelegate + UNUserNotificationCenterDelegate

final class PartnerHubAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 1. Register PushKit VoIP registry immediately at launch so cold-wake VoIP pushes never miss delegate setup
        PartnerVoipCallManager.shared.registerPushKit()

        // 2. Initialize Google Mobile Ads SDK (`LOCK-164`) when linked via Swift Package Manager
        #if canImport(GoogleMobileAds)
        GADMobileAds.sharedInstance().start(completionHandler: nil)
        #endif

        // 3. Configure UNUserNotificationCenter & request APNs remote notification token
        #if DEBUG
        let skipNotificationPrompt = CommandLine.arguments.contains("-uiTourScreen")
        #else
        let skipNotificationPrompt = false
        #endif
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        if !skipNotificationPrompt {
            center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in
                DispatchQueue.main.async {
                    application.registerForRemoteNotifications()
                }
            }
        }

        return true
    }

    func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        Task { @MainActor in
            PartnerPushNotificationManager.shared.handleRegisteredDeviceToken(deviceToken)
        }
    }

    func application(
        _ application: UIApplication,
        didFailToRegisterForRemoteNotificationsWithError error: Error
    ) {
        // Non-fatal on Simulator or offline environments
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        if let rawUrl = (userInfo["url"] as? String) ?? (userInfo["deep_link"] as? String),
           let deepLink = URL(string: rawUrl) {
            NotificationCenter.default.post(
                name: Notification.Name("LipslayPartnerHubOpenPushURL"),
                object: deepLink
            )
        } else if let rawConvId = (userInfo["conversation_id"] as? String)
                    ?? (userInfo["conversation_id"] as? NSNumber)?.stringValue
                    ?? (userInfo["chat_uuid"] as? String)
                    ?? (userInfo["conversation_uuid"] as? String) {
            let trimmed = rawConvId.trimmingCharacters(in: .whitespacesAndNewlines)
            let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? trimmed
            let urlString = trimmed.isEmpty ? "lipslaypartner://chats" : "lipslaypartner://chats/\(encoded)"
            if let chatUrl = URL(string: urlString) {
                NotificationCenter.default.post(
                    name: Notification.Name("LipslayPartnerHubOpenPushURL"),
                    object: chatUrl
                )
            }
        } else if userInfo["conversation_id"] != nil || userInfo["chat_uuid"] != nil {
            if let chatUrl = URL(string: "lipslaypartner://chats") {
                NotificationCenter.default.post(
                    name: Notification.Name("LipslayPartnerHubOpenPushURL"),
                    object: chatUrl
                )
            }
        }
        completionHandler()
    }
}

// MARK: - SwiftUI App Entry Point

@main
struct LipslayPartnerHubApp: App {
    @UIApplicationDelegateAdaptor(PartnerHubAppDelegate.self) private var appDelegate
    @StateObject private var viewModel = PartnerHubViewModel()
    @StateObject private var themeManager = PartnerThemeManager.shared

    init() {
        PartnerVoipCallManager.shared.registerPushKit()
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let tourScreen = PartnerDebugUITourHostView.requestedScreen {
                PartnerDebugUITourHostView(screen: tourScreen)
                    .environmentObject(viewModel)
                    .preferredColorScheme(themeManager.mode.colorScheme)
                    .onAppear { themeManager.applyInterfaceStyle() }
            } else {
                partnerStandardRoot
            }
            #else
            partnerStandardRoot
            #endif
        }
    }

    private var partnerStandardRoot: some View {
        ContentView()
            .environmentObject(viewModel)
            .preferredColorScheme(themeManager.mode.colorScheme)
            .onAppear { themeManager.applyInterfaceStyle() }
            .onOpenURL { incomingURL in
                viewModel.handleIncomingURL(incomingURL)
            }
            .onReceive(NotificationCenter.default.publisher(for: Notification.Name("LipslayPartnerHubOpenPushURL"))) { note in
                if let url = note.object as? URL {
                    viewModel.handleIncomingURL(url)
                }
            }
    }
}

#if DEBUG
struct PartnerDebugUITourHostView: View {
    let screen: String
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    static var requestedScreen: String? {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "-uiTourScreen"), idx + 1 < args.count {
            return args[idx + 1]
        }
        return ProcessInfo.processInfo.environment["LIPSLAY_UI_TOUR_SCREEN"]
    }

    var body: some View {
        Group {
            switch screen {
            case "marketplace":
                ContentView()
                    .onAppear { viewModel.selectedTab = .marketplace }
            case "reels":
                ContentView()
                    .onAppear { viewModel.selectedTab = .reels }
            case "chats":
                ContentView()
                    .onAppear { viewModel.selectedTab = .chats }
            case "studio":
                ContentView()
                    .onAppear {
                        viewModel.returnToStudioHub()
                        viewModel.selectedTab = .studio
                    }
            case "loyalty":
                ContentView()
                    .onAppear { viewModel.selectedTab = .loyaltyVault }
            case "wallet":
                ContentView()
                    .onAppear { viewModel.selectedTab = .wallet }
            case "quick_create":
                CreatorQuickCreateSheet()
            case "multi_live":
                MultiLiveAndCommentDmView()
            case "link_studio":
                LinkStudioTabView()
            case "quick_lead":
                QuickLeadSalesView(isSheetModal: true)
            case "expert_boost":
                ExpertBoostTabView()
            case "toolkit":
                CreatorToolkitAndAcademyView(initialSection: 0)
            case "auth_signin":
                AuthSignInSheet()
            default:
                ContentView()
            }
        }
    }
}
#endif
