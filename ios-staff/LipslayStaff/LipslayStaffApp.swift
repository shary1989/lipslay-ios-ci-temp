import SwiftUI
import UIKit
import UserNotifications
import LocalAuthentication
#if canImport(FirebaseCore)
import FirebaseCore
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif
#if canImport(Stripe)
import Stripe
#endif
#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

extension Notification.Name {
    static let staffSwitchRootTab = Notification.Name("staffSwitchRootTab")
}

// MARK: - AppDelegate (`PushKit` Launch Registration + Standard `APNs` + Guarded `FirebaseMessaging` + `GoogleMobileAds`)

final class StaffAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // 1. Guard FirebaseApp.configure() strictly when a real GoogleService-Info.plist exists in bundle
        #if canImport(FirebaseCore)
        if FirebaseApp.app() == nil,
           let plistPath = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           let dict = NSDictionary(contentsOfFile: plistPath),
           let apiKey = dict["API_KEY"] as? String,
           !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !apiKey.contains("PLACEHOLDER"),
           !apiKey.contains("YOUR_") {
            FirebaseApp.configure()
            #if canImport(FirebaseMessaging)
            Messaging.messaging().delegate = self
            #endif
        }
        #endif

        // 1b. Initialize Google Mobile Ads SDK (`LOCK-164` Canonical Staff iOS AdMob App ID)
        #if canImport(GoogleMobileAds)
        GADMobileAds.sharedInstance().start(completionHandler: nil)
        #endif

        // 2. Register PushKit VoIP & Contacts observer immediately on app launch (NEVER deferred to SwiftUI `.task {}`)
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                StaffVoipCallManager.shared.registerPushKitOnLaunch()
                StaffContactAutoObserver.shared.start()
            }
        } else {
            Task { @MainActor in
                StaffVoipCallManager.shared.registerPushKitOnLaunch()
                StaffContactAutoObserver.shared.start()
            }
        }

        // 3. Register Standard APNs Remote Notifications
        #if DEBUG
        let skipNotificationPrompt = CommandLine.arguments.contains("-uiTourScreen")
        #else
        let skipNotificationPrompt = false
        #endif
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        if !skipNotificationPrompt {
            center.requestAuthorization(options: [.alert, .badge, .sound]) { _, _ in
                Task { @MainActor in
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }

        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        let hexToken = deviceToken.map { String(format: "%02x", $0) }.joined()
        #if canImport(FirebaseCore) && canImport(FirebaseMessaging)
        if FirebaseApp.app() != nil {
            Messaging.messaging().apnsToken = deviceToken
        }
        #endif
        Task { @MainActor in
            StaffVoipCallManager.shared.updateStandardPushTokens(apnsHex: hexToken)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Non-fatal in Simulator
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let userInfo = response.notification.request.content.userInfo
        let hasChat = (userInfo["conversation_uuid"] != nil) || (userInfo["chat_id"] != nil) || (userInfo["call_id"] != nil)
        let targetTab = hasChat ? 2 : ((userInfo["order_id"] != nil || userInfo["booking_id"] != nil) ? 1 : 0)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .staffSwitchRootTab, object: nil, userInfo: ["tab": targetTab])
        }
        completionHandler()
    }
}

#if canImport(FirebaseMessaging)
extension StaffAppDelegate: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        guard let token = fcmToken, !token.isEmpty else { return }
        Task { @MainActor in
            StaffVoipCallManager.shared.updateStandardPushTokens(fcm: token)
        }
    }
}
#endif

// MARK: - Main App Entry Point

@main
struct LipslayStaffApp: App {
    @UIApplicationDelegateAdaptor(StaffAppDelegate.self) private var appDelegate
    @StateObject private var session = StaffSessionStore.shared
    @StateObject private var theme = StaffThemeManager.shared

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let tourScreen = StaffDebugUITourHostView.requestedScreen {
                StaffDebugUITourHostView(screen: tourScreen)
                    .toolbarColorScheme(theme.mode.colorScheme, for: .navigationBar, .tabBar)
                    .preferredColorScheme(theme.mode.colorScheme)
                    .environmentObject(session)
                    .environmentObject(theme)
                    .environment(StaffAuthStore.shared)
                    .onAppear { theme.applyInterfaceStyle() }
            } else {
                staffStandardRoot
            }
            #else
            staffStandardRoot
            #endif
        }
    }

    private var staffStandardRoot: some View {
        StaffRootView()
            .toolbarColorScheme(theme.mode.colorScheme, for: .navigationBar, .tabBar)
            .preferredColorScheme(theme.mode.colorScheme)
            .environmentObject(session)
            .environmentObject(theme)
            .environment(StaffAuthStore.shared)
            .onAppear { theme.applyInterfaceStyle() }
            .onOpenURL { incomingURL in
                #if canImport(Stripe)
                _ = StripeAPI.handleURLCallback(with: incomingURL)
                #endif
            }
    }
}

// MARK: - Root Container (5 Bottom Tabs + Audio Call Return Pill + Draggable Mini Video PiP + Face ID Lock)

struct StaffRootView: View {
    @ObservedObject private var session = StaffSessionStore.shared
    @ObservedObject private var voipManager = StaffVoipCallManager.shared
    @ObservedObject private var theme = StaffThemeManager.shared
    @ObservedObject private var unreadStore = StaffUnreadBadgeStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("staff_biometric_lock_enabled") private var biometricLockEnabled = false

    @State private var selectedTab = 0
    @State private var showLegalSheet = false
    @State private var isBiometricUnlocked = false
    @State private var isPatternUnlocked: Bool = !(StaffSessionStore.shared.isLoggedIn && StaffPatternLockStore.isConfigured)

    private var isResolvedDark: Bool {
        theme.mode == .dark || (theme.mode == .system && colorScheme == .dark)
    }

    private func isVideoCallActive(_ call: StaffVoipCallSession) -> Bool {
        #if canImport(WebRTC)
        return call.video || voipManager.cameraOn || voipManager.remoteVideoTrack != nil || voipManager.localVideoTrack != nil
        #else
        return call.video || voipManager.cameraOn
        #endif
    }

    var body: some View {
        ZStack {
            Group {
                if !session.isLoggedIn {
                    StaffLoginView()
                } else if !isPatternUnlocked {
                    StaffPatternLockGateView(
                        specialistName: session.name.isEmpty ? "Specialist" : session.name,
                        onUnlocked: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isPatternUnlocked = true
                                isBiometricUnlocked = true
                            }
                        },
                        onSignOutInstead: {
                            Task { await StaffAuthStore.shared.performGracefulLogout() }
                        }
                    )
                    .transition(.opacity)
                } else {
                    VStack(spacing: 0) {
                        // Root-Hoisted Green Minimize Return Pill for Audio-Only Calls with Live MM:SS Timer
                        if let liveCall = voipManager.activeCall, voipManager.isMinimized, !isVideoCallActive(liveCall) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    voipManager.isMinimized = false
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "phone.fill")
                                        .foregroundStyle(.white)
                                    Text("Active Call • \(liveCall.peerName)")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(voipManager.connectionState == "connected" ? voipManager.formattedDuration : voipManager.connectionState.capitalized)
                                        .font(.caption.monospacedDigit().weight(.heavy))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.black.opacity(0.22))
                                        .clipShape(Capsule())
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(StaffPalette.emerald)
                            }
                            .buttonStyle(.plain)
                        }

                        // Strictly 5 Bottom Tabs aligned with Android Staff (Home, Jobs, Chat, Reels, Me)
                        TabView(selection: $selectedTab) {
                            StaffHomeView(onSwitchTab: { selectedTab = $0 })
                                .tabItem {
                                    Label("Home", systemImage: "house.fill")
                                }
                                .tag(0)

                            StaffJobsView()
                                .tabItem {
                                    Label("Jobs", systemImage: "calendar.badge.clock")
                                }
                                .tag(1)

                            StaffChatView()
                                .tabItem {
                                    Label("Chat", systemImage: "bubble.left.and.bubble.right.fill")
                                }
                                .badge(unreadStore.chatUnreadCount)
                                .tag(2)

                            StaffReelsStudioView(isTabActive: selectedTab == 3)
                                .tabItem {
                                    Label("Reels", systemImage: "play.rectangle.on.rectangle.fill")
                                }
                                .tag(3)

                            StaffMeView()
                                .tabItem {
                                    Label("Me", systemImage: "person.crop.circle.fill")
                                }
                                .tag(4)
                        }
                        .tint(StaffTheme.gold)
                        .toolbarColorScheme(isResolvedDark ? .dark : .light, for: .navigationBar, .tabBar)
                        .onAppear {
                            applyAtelierTabBarAppearance(dark: isResolvedDark)
                        }
                        .onChange(of: isResolvedDark) { _, dark in
                            applyAtelierTabBarAppearance(dark: dark)
                        }
                        .onChange(of: selectedTab) { _, _ in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        }
                    }
                    .task {
                        if !session.legalAccepted {
                            let accepted = await StaffLegalPolicyService.resolveAccepted()
                            if !accepted {
                                showLegalSheet = true
                            }
                        }
                        voipManager.startForegroundWatcherIfNeeded()
                        await refreshChatUnreadBadge()
                    }
                    .sheet(isPresented: $showLegalSheet) {
                        ZeroToleranceLegalPolicySheet(isPresented: $showLegalSheet)
                    }
                }
            }

            // Draggable 118x168pt Mini Video Call PiP Overlay (VF-01 Parity)
            if let liveCall = voipManager.activeCall, voipManager.isMinimized, isVideoCallActive(liveCall) {
                StaffFloatingCallPipOverlay(manager: voipManager, call: liveCall)
                    .transition(.scale.combined(with: .opacity))
            }

            if session.isLoggedIn && isPatternUnlocked && biometricLockEnabled && !isBiometricUnlocked {
                StaffBiometricLockOverlayView(
                    specialistName: session.name.isEmpty ? "Specialist" : session.name,
                    onUnlocked: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isBiometricUnlocked = true
                        }
                    },
                    onSignOutInstead: {
                        Task { await StaffAuthStore.shared.performGracefulLogout() }
                    }
                )
                .transition(.opacity)
            }

            if voipManager.incomingCall != nil || (voipManager.activeCall != nil && !voipManager.isMinimized) {
                StaffVoipCallOverlayView(manager: voipManager)
                    .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .staffSwitchRootTab)) { note in
            if let tab = note.userInfo?["tab"] as? Int, (0...4).contains(tab) {
                selectedTab = tab
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            let isFg = (newPhase == .active)
            StaffApiClient.isAppInForeground = isFg
            if !isFg {
                StaffCallRingtonePlayer.shared.stop()
                if session.isLoggedIn {
                    Task {
                        _ = try? await StaffApiClient.shared.post("/v1/presence/heartbeat", [
                            "status": "offline",
                            "is_foreground": false
                        ])
                    }
                }
            }
        }
        .onChange(of: session.isLoggedIn) { _, loggedIn in
            if !loggedIn {
                StaffLocationTracker.shared.stopAllTracking()
                StaffCallRingtonePlayer.shared.stop()
                isBiometricUnlocked = false
            } else {
                // Fresh interactive sign-in during an active session does not re-prompt cold-start lock
                isPatternUnlocked = true
                isBiometricUnlocked = true
                StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: StaffAuthStore.shared.user?.isOnline ?? true)
                Task { await voipManager.reuploadTokensAfterLogin() }
            }
        }
        .task(id: session.isLoggedIn) {
            guard session.isLoggedIn else {
                StaffLocationTracker.shared.stopAllTracking()
                return
            }
            if !biometricLockEnabled {
                isBiometricUnlocked = true
            }
            while !Task.isCancelled {
                if StaffApiClient.isAppInForeground {
                    _ = try? await StaffApiClient.shared.post("/v1/presence/heartbeat", [
                        "status": "online",
                        "is_foreground": true
                    ])
                }
                try? await Task.sleep(nanoseconds: 25_000_000_000)
            }
        }
    }

    private func applyAtelierTabBarAppearance(dark: Bool) {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = dark
            ? UIColor(Color(hex: 0x0F131C))
            : UIColor(Color(hex: 0xFFFFFF))
        appearance.shadowColor = dark
            ? UIColor(Color.white.opacity(0.12))
            : UIColor(Color(hex: 0xE9E2D5))

        let normalColor = dark
            ? UIColor(Color(hex: 0x94A3B8))
            : UIColor(Color(hex: 0x5C6473))
        let goldColor = UIColor(StaffTheme.gold)
        let coralColor = UIColor(StaffPalette.coral)

        for itemAppearance in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ] {
            itemAppearance.normal.iconColor = normalColor
            itemAppearance.normal.titleTextAttributes = [
                .foregroundColor: normalColor,
                .font: UIFont.systemFont(ofSize: 10.5, weight: .semibold)
            ]
            itemAppearance.selected.iconColor = goldColor
            itemAppearance.selected.titleTextAttributes = [
                .foregroundColor: coralColor,
                .font: UIFont.systemFont(ofSize: 10.5, weight: .bold)
            ]
            itemAppearance.normal.badgeBackgroundColor = coralColor
            itemAppearance.selected.badgeBackgroundColor = coralColor
        }

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().tintColor = goldColor
        UITabBar.appearance().unselectedItemTintColor = normalColor
    }

    private func refreshChatUnreadBadge() async {
        guard session.isLoggedIn else { return }
        if let res = try? await StaffAPIClient.shared.get("messenger/inbox") {
            let list = res.dictArray("conversations").isEmpty
                ? (res.dict("data")?.dictArray("conversations") ?? res.dictArray("data"))
                : res.dictArray("conversations")
            let total = list.reduce(0) { acc, item in
                let cnt = item.int("unread_count", fallback: item.int("unread"))
                return acc + max(0, cnt)
            }
            unreadStore.chatUnreadCount = total
        }
    }
}

// MARK: - Face ID (`LAContext`) Biometric Session Lock Overlay

struct StaffBiometricLockOverlayView: View {
    let specialistName: String
    let onUnlocked: () -> Void
    let onSignOutInstead: () -> Void

    @State private var authErrorText: String?
    @State private var isEvaluating = false

    var body: some View {
        ZStack {
            StaffTheme.background.ignoresSafeArea()

            VStack(spacing: 22) {
                Spacer()

                Circle()
                    .fill(StaffTheme.gold.opacity(0.16))
                    .frame(width: 88, height: 88)
                    .overlay(
                        Image(systemName: "faceid")
                            .font(.system(size: 40, weight: .semibold))
                            .foregroundStyle(StaffTheme.gold)
                    )

                VStack(spacing: 6) {
                    Text("Session Locked")
                        .font(.title2.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Welcome back, \(specialistName). Unlock your Lipslay Specialist Console with Face ID or Passcode.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 36)
                }

                if let err = authErrorText {
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffPalette.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                Button {
                    authenticateWithFaceID()
                } label: {
                    HStack(spacing: 8) {
                        if isEvaluating {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: "faceid")
                            Text("Unlock with Face ID")
                                .fontWeight(.bold)
                        }
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: 260)
                    .padding(.vertical, 14)
                    .background(StaffTheme.gold)
                    .clipShape(Capsule())
                }
                .disabled(isEvaluating)

                Button("Sign Out & Use Password", action: onSignOutInstead)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StaffTheme.textMuted)
                    .padding(.top, 4)

                Spacer()
            }
        }
        .onAppear {
            authenticateWithFaceID()
        }
    }

    private func authenticateWithFaceID() {
        guard !isEvaluating else { return }
        isEvaluating = true
        authErrorText = nil

        let context = LAContext()
        var nsError: NSError?
        let reason = "Unlock your Lipslay Specialist & Partner session."

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &nsError) {
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, evalError in
                DispatchQueue.main.async {
                    isEvaluating = false
                    if success {
                        onUnlocked()
                    } else {
                        authErrorText = evalError?.localizedDescription ?? "Authentication cancelled."
                    }
                }
            }
        } else {
            isEvaluating = false
            onUnlocked()
        }
    }
}

struct ZeroToleranceLegalPolicySheet: View {
    @Binding var isPresented: Bool
    @State private var isAccepting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.largeTitle)
                            .foregroundStyle(StaffPalette.coral)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Lipslay Specialist Charter")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(StaffPalette.ink)
                            Text("Professional Conduct, Client Safety & Zero-Tolerance Policy")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(StaffPalette.mute)
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        policyBullet("1. Punctuality & Hygiene", "Arrive 10 minutes before your scheduled slot with a 100% sealed, sterile hygiene kit.")
                        policyBullet("2. Zero-Bypass Guarantee", "All bookings, reschedules, and repeat appointments must be processed exclusively inside the Lipslay platform.")
                        policyBullet("3. Professional Conduct & Client Safety", "Respect client privacy, gender-specific service routing, cultural norms, and doorstep safety protocols across all 7 UAE Emirates.")
                        policyBullet("4. Live Status Updates", "Update each booking stage (Confirmed → On The Way → In Progress → Complete) in real time.")
                    }
                    .padding(16)
                    .background(StaffPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 16))

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.danger)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffPalette.danger.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    StaffPrimaryButton(
                        title: "I Agree & Accept Specialist Charter",
                        icon: "checkmark.seal.fill",
                        busy: isAccepting
                    ) {
                        isAccepting = true
                        errorMessage = nil
                        Task {
                            do {
                                try await StaffLegalPolicyService.accept()
                                isAccepting = false
                                isPresented = false
                            } catch {
                                isAccepting = false
                                errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
                            }
                        }
                    }
                }
                .padding(20)
            }
            .background(StaffPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Specialist Policy")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
        }
    }

    private func policyBullet(_ title: String, _ desc: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(StaffPalette.ink)
            Text(desc).font(.caption).foregroundStyle(StaffPalette.mute)
        }
    }
}

// MARK: - Draggable Mini Video Call PiP Overlay (`118x168pt` Floating Card)

struct StaffFloatingCallPipOverlay: View {
    @ObservedObject var manager: StaffVoipCallManager
    let call: StaffVoipCallSession

    @State private var savedOffset: CGSize = .zero
    @GestureState private var dragDelta: CGSize = .zero

    private let cardWidth: CGFloat = 118
    private let cardHeight: CGFloat = 168

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                pipCard
                    .padding(.top, 58)
                    .padding(.trailing, 14)
                    .offset(
                        x: savedOffset.width + dragDelta.width,
                        y: savedOffset.height + dragDelta.height
                    )
                    .gesture(
                        DragGesture()
                            .updating($dragDelta) { value, state, _ in
                                state = value.translation
                            }
                            .onEnded { value in
                                let minX = -(geo.size.width - cardWidth - 28)
                                let maxX: CGFloat = 0
                                let minY: CGFloat = -44
                                let maxY = max(minY, geo.size.height - cardHeight - 150)

                                let nextX = min(maxX, max(minX, savedOffset.width + value.translation.width))
                                let nextY = min(maxY, max(minY, savedOffset.height + value.translation.height))
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                                    savedOffset = CGSize(width: nextX, height: nextY)
                                }
                            }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .ignoresSafeArea(.keyboard)
    }

    private var pipCard: some View {
        ZStack {
            Color(hex: 0x0B0F19)

            videoOrAvatarContent

            LinearGradient(
                colors: [Color.black.opacity(0.65), Color.clear, Color.black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(manager.connectionState == "connected" ? StaffPalette.emerald : StaffTheme.gold)
                        .frame(width: 6, height: 6)
                    Text(manager.connectionState == "connected" ? manager.formattedDuration : manager.connectionState.capitalized)
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.black.opacity(0.55))
                .clipShape(Capsule())
                .padding(.top, 8)

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        manager.isMuted.toggle()
                    } label: {
                        Image(systemName: manager.isMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(manager.isMuted ? .black : .white)
                            .frame(width: 28, height: 28)
                            .background(manager.isMuted ? Color.white : Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            manager.isMinimized = false
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.black.opacity(0.55))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        manager.endActiveOrIncomingCall()
                    } label: {
                        Image(systemName: "phone.down.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(StaffPalette.danger)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 8)
            }
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(StaffTheme.gold.opacity(0.85), lineWidth: 1.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 10, x: 0, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                manager.isMinimized = false
            }
        }
    }

    @ViewBuilder
    private var videoOrAvatarContent: some View {
        #if canImport(WebRTC)
        if let remoteTrack = manager.remoteVideoTrack {
            StaffWebRTCVideoRepresentable(track: remoteTrack, mirror: false, contentMode: .scaleAspectFill)
        } else if manager.cameraOn, let localTrack = manager.localVideoTrack {
            StaffWebRTCVideoRepresentable(track: localTrack, mirror: manager.isFrontCamera, contentMode: .scaleAspectFill)
        } else {
            avatarFallback
        }
        #else
        avatarFallback
        #endif
    }

    private var avatarFallback: some View {
        VStack(spacing: 6) {
            StaffAvatarView(url: call.peerAvatar, name: call.peerName, size: 52)
                .overlay(Circle().stroke(StaffTheme.gold.opacity(0.7), lineWidth: 1.5))
            Text(call.peerName)
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 8)
        }
    }
}

#if DEBUG
struct StaffDebugUITourHostView: View {
    let screen: String

    static var requestedScreen: String? {
        let args = CommandLine.arguments
        if let idx = args.firstIndex(of: "-uiTourScreen"), idx + 1 < args.count {
            return args[idx + 1]
        }
        return ProcessInfo.processInfo.environment["LIPSLAY_UI_TOUR_SCREEN"]
    }

    var body: some View {
        switch screen {
        case "login":
            StaffLoginView()
        case "home":
            staffTabShell(initialTab: 0)
        case "jobs":
            staffTabShell(initialTab: 1)
        case "chat":
            staffTabShell(initialTab: 2)
        case "reels":
            staffTabShell(initialTab: 3)
        case "me":
            staffTabShell(initialTab: 4)
        case "live_stage":
            StaffLiveBroadcastStageSheet()
        case "crm":
            NavigationStack { StaffCrmView() }
        case "rota":
            NavigationStack { StaffRotaTimelineView() }
        case "wallet":
            NavigationStack { StaffWalletManageView() }
        case "grow":
            NavigationStack { StaffGrowHubView() }
        case "onboarding":
            NavigationStack { StaffPartnerOnboardingWizardView() }
        case "vault_pin":
            StaffChatVaultPinSheet(isSetupMode: true, onUnlockedOrSet: {})
        case "poll_create":
            StaffCreatePollSheet(onSendPoll: { _, _, _ in })
        default:
            StaffLoginView()
        }
    }

    private func staffTabShell(initialTab: Int) -> some View {
        TabView(selection: .constant(initialTab)) {
            StaffHomeView()
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(0)
            StaffJobsView()
                .tabItem { Label("Jobs", systemImage: "calendar.badge.clock") }
                .tag(1)
            StaffChatView()
                .tabItem { Label("Chat", systemImage: "bubble.left.and.bubble.right.fill") }
                .tag(2)
            StaffReelsStudioView(isTabActive: initialTab == 3)
                .tabItem { Label("Reels", systemImage: "play.rectangle.on.rectangle.fill") }
                .tag(3)
            StaffMeView()
                .tabItem { Label("Me", systemImage: "person.crop.circle.fill") }
                .tag(4)
        }
        .tint(StaffTheme.gold)
    }
}
#endif
