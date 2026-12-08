import SwiftUI

@main
struct LipslayDriverApp: App {
    @UIApplicationDelegateAdaptor(DriverAppDelegate.self) private var appDelegate
    @StateObject private var session = DriverSessionStore.shared
    @StateObject private var theme = DriverThemeManager.shared
    @StateObject private var locationTracker = DriverLocationTracker.shared
    @StateObject private var voipManager = DriverVoipCallManager.shared

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let tourScreen = DriverDebugUITourHostView.requestedScreen {
                DriverDebugUITourHostView(screen: tourScreen)
                    .environmentObject(session)
                    .environmentObject(theme)
                    .environmentObject(locationTracker)
                    .environmentObject(voipManager)
                    .environment(DriverAuthStore.shared)
            } else {
                driverStandardRoot
            }
            #else
            driverStandardRoot
            #endif
        }
    }

    private var driverStandardRoot: some View {
        DriverAppGateView()
            .environmentObject(session)
            .environmentObject(theme)
            .environmentObject(locationTracker)
            .environmentObject(voipManager)
            .environment(DriverAuthStore.shared)
            .preferredColorScheme(theme.preferredColorScheme)
            .onOpenURL { url in
                _ = DriverStripeService.handleRedirectURL(url)
            }
    }
}

struct DriverAppGateView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @EnvironmentObject private var locationTracker: DriverLocationTracker
    @ObservedObject private var voipManager = DriverVoipCallManager.shared
    @ObservedObject private var bookingStore = DriverBookingStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @State private var showSplash = true
    @State private var awaitingBiometric = false
    @State private var biometricErrorMessage: String? = nil

    var body: some View {
        ZStack(alignment: .top) {
            ZStack {
                if showSplash {
                    DriverSplashView {
                        withAnimation(.easeInOut(duration: 0.35)) {
                            showSplash = false
                        }
                        evaluateLaunchUnlock()
                    }
                } else if !session.isLoggedIn {
                    DriverLoginView()
                } else if awaitingBiometric {
                    DriverBiometricLockView(
                        errorMessage: biometricErrorMessage,
                        onRetry: {
                            biometricErrorMessage = nil
                            DriverBiometricAuth.authenticate { ok in
                                if ok {
                                    awaitingBiometric = false
                                    biometricErrorMessage = nil
                                    session.unlockedThisLaunch = true
                                } else if !DriverBiometricAuth.canEvaluateDeviceAuthentication() {
                                    biometricErrorMessage = "Device passcode or Face ID / Touch ID is not set up on this device. Enable a passcode in Settings or sign in again."
                                } else {
                                    biometricErrorMessage = "Authentication failed. Please try again or sign in with a different account."
                                }
                            }
                        },
                        onSwitchAccount: {
                            awaitingBiometric = false
                            biometricErrorMessage = nil
                            session.clear()
                        }
                    )
                } else {
                    DriverRootTabView()
                        .sheet(isPresented: $locationTracker.showDisclosureSheet) {
                            DriverLocationDisclosureSheet(
                                onAgree: { locationTracker.confirmDisclosureAndRequestSystemPermission() },
                                onCancel: { locationTracker.showDisclosureSheet = false }
                            )
                            .environmentObject(session)
                            .environment(DriverAuthStore.shared)
                        }
                        .sheet(
                            isPresented: Binding(
                                get: {
                                    session.isLoggedIn
                                        && !locationTracker.showDisclosureSheet
                                        && !voipManager.shouldPresentFullScreenCall
                                        && bookingStore.activeUrgentDispatchJob != nil
                                },
                                set: { isPresented in
                                    if !isPresented, let job = bookingStore.activeUrgentDispatchJob {
                                        let jid = job.int("id", fallback: job.int("order_id"))
                                        bookingStore.dismissUrgentDispatchModal(jobId: jid)
                                    }
                                }
                            )
                        ) {
                            if let job = bookingStore.activeUrgentDispatchJob {
                                DriverUrgentDispatchModalView(job: job)
                                    .environmentObject(session)
                            }
                        }
                }
            }

            // Root-Hoisted Minimized Call Overlay: Draggable 118x168 Video PiP Card OR Audio Return Pill
            DriverFloatingCallPipOverlay(voip: voipManager)
                .zIndex(999)
        }
        .onAppear {
            DriverThemeManager.shared.applyInterfaceStyle()
            DriverContactAutoObserver.shared.start()
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { voipManager.shouldPresentFullScreenCall },
                set: { wantOpen in
                    if !wantOpen && voipManager.hasActiveCall {
                        voipManager.isMinimized = true
                    }
                }
            )
        ) {
            DriverVoipCallFullScreenView(voip: voipManager)
                .environmentObject(session)
                .environment(DriverAuthStore.shared)
        }
        .onChange(of: session.isLoggedIn) { _, loggedIn in
            if loggedIn {
                DriverBiometricAuth.recordLoginOrActivity()
                if session.dutyOn {
                    DriverQueueRealtime.shared.connectIfNeeded()
                } else {
                    DriverQueueRealtime.shared.disconnect()
                }
                DriverScheduledOutboxStore.shared.startAutoDispatcherIfNeeded()
                voipManager.startWatchingIfNeeded()
                Task { await voipManager.syncPushTokensOnLogin() }
                syncInitialUnreadChats()
            } else {
                DriverQueueRealtime.shared.disconnect()
                voipManager.stopWatchingAndEndAll()
                DriverIncomingCallWatcher.shared.stopWatching()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            let active = (phase == .active)
            DriverApiClient.isAppInForeground = active
            if active {
                DriverThemeManager.shared.applyInterfaceStyle()
            }
            guard session.isLoggedIn else { return }
            if active {
                DriverBiometricAuth.recordLoginOrActivity()
                if session.dutyOn {
                    DriverQueueRealtime.shared.connectIfNeeded()
                } else {
                    DriverQueueRealtime.shared.disconnect()
                }
                DriverScheduledOutboxStore.shared.startAutoDispatcherIfNeeded()
                voipManager.startWatchingIfNeeded()
                syncInitialUnreadChats()
            }
            Task {
                _ = try? await DriverApiClient.shared.post("/v1/presence/heartbeat", body: [
                    "status": active ? "online" : "offline",
                    "is_foreground": active
                ])
            }
        }
        .task {
            if session.isLoggedIn {
                if session.dutyOn {
                    DriverQueueRealtime.shared.connectIfNeeded()
                } else {
                    DriverQueueRealtime.shared.disconnect()
                }
                DriverScheduledOutboxStore.shared.startAutoDispatcherIfNeeded()
                voipManager.startWatchingIfNeeded()
                await voipManager.syncPushTokensOnLogin()
                syncInitialUnreadChats()
            }
            // LOCK-147 Pillar 2: Strict 25s foreground-only presence heartbeat
            while !Task.isCancelled {
                if DriverApiClient.isAppInForeground && session.isLoggedIn {
                    _ = try? await DriverApiClient.shared.post("/v1/presence/heartbeat", body: [
                        "status": "online",
                        "is_foreground": true
                    ])
                }
                try? await Task.sleep(nanoseconds: 25_000_000_000)
            }
        }
    }

    private func evaluateLaunchUnlock() {
        guard session.isLoggedIn else { return }
        // LOCK-171: Skip biometric lock when disabled or within 1-hour keep-alive window
        if !session.rememberMe || !session.biometricEnabled || DriverBiometricAuth.isWithinOneHourKeepAlive() {
            session.unlockedThisLaunch = true
            DriverBiometricAuth.recordLoginOrActivity()
            return
        }
        if !session.unlockedThisLaunch {
            awaitingBiometric = true
            biometricErrorMessage = nil
            DriverBiometricAuth.authenticate { ok in
                if ok {
                    awaitingBiometric = false
                    biometricErrorMessage = nil
                    session.unlockedThisLaunch = true
                } else if !DriverBiometricAuth.canEvaluateDeviceAuthentication() {
                    biometricErrorMessage = "Device passcode or Face ID / Touch ID is not set up on this device. Enable a passcode in Settings or sign in again."
                }
            }
        }
    }

    private func syncInitialUnreadChats() {
        Task {
            guard let res = try? await DriverAPIClient.shared.get("v1/chat/conversations") else { return }
            let list = res.dictArray("data").isEmpty ? res.dictArray("conversations") : res.dictArray("data")
            let allowed = list.map { DriverConversation.parse($0) }.filter { $0.isAllowedForDriverViewer }
            let unreadTotal = allowed.reduce(0) { $0 + max(0, $1.unread) }
            await MainActor.run {
                session.setUnreadChatsCount(unreadTotal)
            }
        }
    }
}

struct DriverSplashView: View {
    let onDone: () -> Void
    @State private var scale: CGFloat = 0.86
    @State private var opacity: Double = 0.0

    var body: some View {
        ZStack {
            DriverPalette.navyGradient
                .ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.016, green: 0.184, blue: 0.180),
                                    Color(red: 0.059, green: 0.463, blue: 0.431),
                                    Color(red: 0.059, green: 0.090, blue: 0.165)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 92, height: 92)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Color(red: 0.961, green: 0.620, blue: 0.043), lineWidth: 2.5)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                    Text("L•DP")
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 0.984, green: 0.749, blue: 0.141))
                }
                Text("LIPSLAY DRIVER PARTNER")
                    .font(.system(size: 24, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .tracking(1.3)
                Text("Manage Lipslay UAE salon trips, route navigation & shift logs")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
            }
            .scaleEffect(scale)
            .opacity(opacity)
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.72)) {
                scale = 1.0
                opacity = 1.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                onDone()
            }
        }
    }
}

struct DriverBiometricLockView: View {
    var errorMessage: String? = nil
    let onRetry: () -> Void
    let onSwitchAccount: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "faceid")
                .font(.system(size: 56))
                .foregroundStyle(DriverPalette.navBlue)
            Text("Driver Session Locked")
                .font(.title2.bold())
            Text("Authenticate with Face ID or Passcode to access your active Lipslay Driver dispatch queue.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(DriverPalette.danger)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            }
            DriverPrimaryButton(title: "Unlock with Face ID / Passcode", icon: "lock.open.fill", useNavy: true) {
                onRetry()
            }
            .padding(.horizontal, 32)
            Button("Sign in with a different account", role: .destructive) {
                onSwitchAccount()
            }
            .font(.footnote.weight(.semibold))
            Spacer()
        }
        .padding()
    }
}

struct DriverRootTabView: View {
    @EnvironmentObject private var session: DriverSessionStore
    @State private var selectedTab: Int

    init(initialTab: Int = 0) {
        _selectedTab = State(initialValue: initialTab)
        Self.configureAtelierTabBarAppearance()
    }

    private static func configureAtelierTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = DriverTheme.surfaceUIColor
        appearance.shadowColor = DriverTheme.borderUIColor

        let normalColor = DriverTheme.mutedUIColor
        let selectedColor = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1.0) // Atelier Coral #E11D48

        for itemAppearance in [
            appearance.stackedLayoutAppearance,
            appearance.inlineLayoutAppearance,
            appearance.compactInlineLayoutAppearance
        ] {
            itemAppearance.normal.iconColor = normalColor
            itemAppearance.normal.titleTextAttributes = [.foregroundColor: normalColor]
            itemAppearance.selected.iconColor = selectedColor
            itemAppearance.selected.titleTextAttributes = [
                .foregroundColor: selectedColor,
                .font: UIFont.systemFont(ofSize: 10, weight: .bold)
            ]
        }

        let pillSize = CGSize(width: 68, height: 42)
        let renderer = UIGraphicsImageRenderer(size: pillSize)
        let pillImage = renderer.image { ctx in
            let rect = CGRect(origin: .zero, size: pillSize).insetBy(dx: 3, dy: 2)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 14)
            UIColor(red: 0.831, green: 0.686, blue: 0.216, alpha: 0.14).setFill() // Champagne Gold #D4AF37 pill
            path.fill()
            UIColor(red: 0.831, green: 0.686, blue: 0.216, alpha: 0.35).setStroke()
            path.lineWidth = 1
            path.stroke()
        }.resizableImage(withCapInsets: UIEdgeInsets(top: 14, left: 16, bottom: 14, right: 16))

        appearance.selectionIndicatorImage = pillImage
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            DriverJobsView()
                .tabItem {
                    Label("Jobs", systemImage: "box.truck.badge.clock.fill")
                }
                .tag(0)
                .toolbarBackground(DriverTheme.surface, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)

            DriverWholesaleView()
                .tabItem {
                    Label("B2B", systemImage: "shippingbox.fill")
                }
                .tag(1)
                .toolbarBackground(DriverTheme.surface, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)

            DriverChatView()
                .tabItem {
                    Label("Chat", systemImage: "bubble.left.and.bubble.right.fill")
                }
                .badge(session.unreadChatsCount)
                .tag(2)
                .toolbarBackground(DriverTheme.surface, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)

            DriverReelsView(isTabActive: selectedTab == 3)
                .tabItem {
                    Label("Reels", systemImage: "play.rectangle.on.rectangle.fill")
                }
                .tag(3)
                .toolbarBackground(DriverTheme.surface, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)

            DriverMeView(selectedRootTab: $selectedTab)
                .tabItem {
                    Label("Profile", systemImage: "person.crop.circle.fill")
                }
                .tag(4)
                .toolbarBackground(DriverTheme.surface, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        }
        .tint(DriverTheme.coralAccent)
        .onChange(of: selectedTab) { _, _ in
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        .onChange(of: session.requestedJobsSubTab) { _, requested in
            if requested != nil && selectedTab != 0 {
                selectedTab = 0
            }
        }
    }
}

// MARK: - Draggable 118x168 Mini Video PiP Card + Audio Return Pill Overlay
struct DriverFloatingCallPipOverlay: View {
    @ObservedObject var voip = DriverVoipCallManager.shared

    @State private var savedOffset: CGSize = .zero
    @State private var dragOffset: CGSize = .zero
    @State private var initializedPosition = false

    var body: some View {
        if let sess = voip.activeSession, voip.hasActiveCall && voip.isMinimized {
            let isVideoCall = sess.isVideo || voip.isVideoEnabled || voip.remoteVideoTrack != nil
            if isVideoCall {
                GeometryReader { geo in
                    let pipW: CGFloat = 118
                    let pipH: CGFloat = 168
                    let maxX = max(16, geo.size.width - pipW - 12)
                    let maxY = max(56, geo.size.height - pipH - 92)
                    let curX = min(maxX, max(12, savedOffset.width + dragOffset.width))
                    let curY = min(maxY, max(56, savedOffset.height + dragOffset.height))

                    videoPipCard(sess: sess)
                        .frame(width: pipW, height: pipH)
                        .position(x: curX + pipW / 2, y: curY + pipH / 2)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    dragOffset = value.translation
                                }
                                .onEnded { value in
                                    savedOffset = CGSize(
                                        width: min(maxX, max(12, savedOffset.width + value.translation.width)),
                                        height: min(maxY, max(56, savedOffset.height + value.translation.height))
                                    )
                                    dragOffset = .zero
                                }
                        )
                        .onAppear {
                            if !initializedPosition {
                                initializedPosition = true
                                savedOffset = CGSize(width: maxX, height: 64)
                            }
                        }
                }
                .allowsHitTesting(true)
            } else {
                DriverMinimizedCallReturnBar(voip: voip)
            }
        }
    }

    @ViewBuilder
    private func videoPipCard(sess: DriverActiveCallSession) -> some View {
        ZStack {
            DriverTheme.background

            if voip.isRemoteVideoEnabled, voip.remoteVideoTrack != nil {
                DriverRTCVideoView(track: voip.remoteVideoTrack, mirror: false)
            } else if voip.isVideoEnabled, voip.localVideoTrack != nil {
                DriverRTCVideoView(track: voip.localVideoTrack, mirror: voip.isUsingFrontCamera)
            } else {
                VStack(spacing: 6) {
                    DriverAvatarView(url: sess.peerAvatar, name: sess.peerName, size: 46)
                    Text(sess.peerName)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                }
            }

            LinearGradient(
                colors: [Color.black.opacity(0.65), Color.clear, Color.black.opacity(0.78)],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(voip.phase == .connected ? DriverPalette.emerald : DriverPalette.amber)
                        .frame(width: 6, height: 6)
                    Text(voip.phase == .connected ? voip.formattedDuration : "CALL")
                        .font(.system(size: 9.5, weight: .heavy, design: .monospaced))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                            voip.isMinimized = false
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(4)
                            .background(Color.white.opacity(0.20))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 7)
                .padding(.top, 7)

                Spacer()

                HStack(spacing: 10) {
                    Button {
                        voip.toggleMute()
                    } label: {
                        Image(systemName: voip.isMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(voip.isMuted ? DriverPalette.amber : Color.white.opacity(0.22))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        voip.hangupActiveCallUI()
                    } label: {
                        Image(systemName: "phone.down.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(DriverPalette.danger)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 8)
            }
        }
        .frame(width: 118, height: 168)
        .environment(\.colorScheme, .dark)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.28), lineWidth: 1.2)
        )
        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
        .onTapGesture {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                voip.isMinimized = false
            }
        }
    }
}

#if DEBUG
struct DriverDebugUITourHostView: View {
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
            DriverLoginView()
        case "jobs":
            DriverRootTabView(initialTab: 0)
        case "b2b":
            DriverRootTabView(initialTab: 1)
        case "chat":
            DriverRootTabView(initialTab: 2)
        case "reels":
            DriverRootTabView(initialTab: 3)
        case "profile":
            DriverRootTabView(initialTab: 4)
        case "poll_create":
            DriverCreatePollSheet(onCreate: { _, _, _ in })
        case "live_stage":
            DriverLiveBroadcastPreviewSheet()
        case "earnings":
            NavigationStack { DriverEarningsView() }
        case "withdraw":
            NavigationStack { DriverWithdrawView() }
        case "rewards":
            NavigationStack { DriverPowerPassAndAffiliateView() }
        default:
            DriverLoginView()
        }
    }
}
#endif
