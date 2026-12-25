import SwiftUI
import FirebaseCore
import FirebaseMessaging
import GoogleSignIn
import Stripe
import StripePaymentSheet
#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

@main
struct LipslayCustomerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var environment = AppEnvironment.shared

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let tourScreen = CustomerDebugUITourHostView.requestedScreen {
                CustomerDebugUITourHostView(screen: tourScreen)
                    .environmentObject(environment)
                    .environmentObject(environment.session)
                    .lipslayTheme()
            } else {
                customerStandardRoot
            }
            #else
            customerStandardRoot
            #endif
        }
    }

    private var customerStandardRoot: some View {
        RootView()
            .environmentObject(environment)
            .environmentObject(environment.session)
            .lipslayTheme()
            .task {
                CustomerOfflineActionQueue.shared.startMonitoring()
            }
            .onOpenURL { url in
                if StripeAPI.handleURLCallback(with: url) {
                    return
                }
                if GIDSignIn.sharedInstance.handle(url) {
                    return
                }
                DeepLinks.handle(url: url)
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL {
                    if StripeAPI.handleURLCallback(with: url) {
                        return
                    }
                    DeepLinks.handle(url: url)
                }
            }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Strictly guard FirebaseApp.configure() on a real GoogleService-Info.plist without REPLACE_ME placeholders.
        #if DEBUG
        let isUiTour = CommandLine.arguments.contains("-uiTourScreen")
        #else
        let isUiTour = false
        #endif
        if let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           let rawPlist = try? String(contentsOfFile: plistPath, encoding: .utf8),
           !rawPlist.contains("REPLACE_ME"),
           let options = FirebaseOptions(contentsOfFile: plistPath),
           !options.googleAppID.isEmpty,
           !options.googleAppID.contains("REPLACE_ME"),
           !(options.apiKey ?? "").isEmpty,
           !(options.apiKey ?? "").contains("REPLACE_ME") {
            FirebaseApp.configure(options: options)
            if !isUiTour {
                if SessionStore.shared.onboardingSeen || SessionStore.shared.isLoggedIn {
                    PushService.shared.requestAuthorization()
                } else {
                    PushService.shared.configureDelegateOnly()
                }
            }
            PushService.shared.start()
        } else if !isUiTour {
            // Defer first-launch OS Notification prompt until Onboarding Slide 3 ("Enable Alerts & Continue").
            if SessionStore.shared.onboardingSeen || SessionStore.shared.isLoggedIn {
                PushService.shared.requestAuthorization()
            } else {
                PushService.shared.configureDelegateOnly()
            }
        }

        // Google Sign-In — iOS client ID (with Web OAuth fallback in AuthViewModel).
        GoogleSignInService.configure()

        // PushKit VoIP — native CallKit ringing when backgrounded or killed.
        PushKitRegistry.shared.register()

        // LOCK-164 Google AdMob SDK initialization (~6263210222).
        #if canImport(GoogleMobileAds)
        GADMobileAds.sharedInstance().start(completionHandler: nil)
        #endif

        return true
    }

    func application(_ app: UIApplication,
                     open url: URL,
                     options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        if StripeAPI.handleURLCallback(with: url) {
            return true
        }
        if GIDSignIn.sharedInstance.handle(url) {
            return true
        }
        return DeepLinks.handle(url: url)
    }

    func application(_ application: UIApplication,
                     didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushService.shared.didRegister(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication,
                     didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Non-fatal: Simulator or unsigned environment may not issue APNs token.
    }
}

#if DEBUG
struct CustomerDebugUITourHostView: View {
    let screen: String

    static var requestedScreen: String? {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "-uiTourScreen"), idx + 1 < args.count {
            return args[idx + 1]
        }
        return ProcessInfo.processInfo.environment["LIPSLAY_UI_TOUR_SCREEN"]
    }

    init(screen: String) {
        self.screen = screen
        switch screen {
        case "chats":
            DeepLinks.tabSelection.stash(CustomerRootTab.chats.rawValue)
        case "ai":
            DeepLinks.tabSelection.stash(CustomerRootTab.lipslayAi.rawValue)
        case "reels":
            DeepLinks.tabSelection.stash(CustomerRootTab.reels.rawValue)
        case "calls_me":
            DeepLinks.tabSelection.stash(CustomerRootTab.callsAndMe.rawValue)
        default:
            break
        }
    }

    var body: some View {
        switch screen {
        case "chats", "ai", "reels", "calls_me":
            RootView()
        case "onboarding":
            OnboardingView(onFinish: {})
        case "home":
            HomeView()
        case "agencies":
            NavigationStack { CustomerAgenciesDirectoryView() }
        case "shop":
            ShopView()
        case "hamsafar":
            HamsafarView()
        case "jobs":
            CustomerAiJobsAndStaffHubSheet(defaultCountry: "UAE", defaultCity: "Dubai")
        case "wallet":
            NavigationStack { WalletView() }
        case "rewards":
            RewardsHubView()
        case "complaints":
            NavigationStack { CustomerComplaintsView() }
        case "live_stage":
            LiveSimulcastHubSheet()
        case "vault_pin":
            CustomerChatVaultPinSheet(initialMode: .setup, onUnlocked: {})
        case "poll_create":
            CustomerCreatePollSheet(onSendPoll: { _, _, _ in })
        case "call_history":
            CustomerCallHistorySheetView()
        case "call_link":
            CustomerCreateCallLinkSheet()
        case "contacts_circle":
            CustomerContactsAndNewChatSheet(onOpenConversation: { _ in })
        case "add_contact":
            CustomerAddContactSheet(onSavedAndOpenChat: { _ in })
        case "my_qr":
            CustomerMyQrCodeSheet()
        case "e2ee_safety":
            CustomerE2EESafetyNumberSheet(peerName: "Lipslay Concierge", peerUserId: 12394)
        case "reels_analytics":
            CustomerReelsAnalyticsSheet()
        case "webrtc_call":
            ActiveCallView(
                session: CallSession(
                    callId: "ui_tour_call",
                    chatUuid: "ui_tour_chat",
                    video: true,
                    callerName: "Lipslay Concierge",
                    peerAvatar: "",
                    isCaller: true,
                    signaling: "http",
                    iceServers: CallSession.defaultIceServers(),
                    livekitToken: nil,
                    livekitUrl: nil
                )
            )
        default:
            MainTabView()
        }
    }
}
#endif
