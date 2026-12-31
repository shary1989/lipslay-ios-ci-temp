import SwiftUI
import Contacts
import UserNotifications
import UIKit

/// Primary 4-tab enum (`💬 Chats`, `✨ Lipslay AI`, `🎥 Reels`, `📞 Calls & Me`)
/// with legacy 5-tab index compatibility for DeepLinks.
enum CustomerRootTab: Int, CaseIterable, Hashable {
    case chats = 0
    case lipslayAi = 1
    case reels = 2
    case callsAndMe = 3

    // Legacy compatibility aliases
    static let experts = CustomerRootTab.callsAndMe
    static let hamsafar = CustomerRootTab.callsAndMe
    static let me = CustomerRootTab.callsAndMe

    static func normalizeIndex(_ raw: Int) -> Int {
        switch raw {
        case 0: return CustomerRootTab.chats.rawValue
        case 1: return CustomerRootTab.lipslayAi.rawValue
        case 2: return CustomerRootTab.reels.rawValue
        case 3, 4: return CustomerRootTab.callsAndMe.rawValue
        default: return CustomerRootTab.chats.rawValue
        }
    }
}

/// Root container: boots directly into the guest-ready 4-tab WhatsApp + Lipslay AI layout
/// (`#0 💬 Chats` | `#1 ✨ Lipslay AI` | `#2 🎥 Reels` | `#3 📞 Calls & Me`),
/// with biometric session guard, modal Login gate, in-app chat banner, and native
/// call overlays (including live `MM:SS` Green Minimize Return Bar).
struct RootView: View {
    @EnvironmentObject private var environment: AppEnvironment
    @EnvironmentObject private var session: SessionStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var callCenter = CallCenter.shared
    @StateObject private var biometric = BiometricService.shared
    @StateObject private var realtime = RealtimeChatClient.shared

    private enum ActiveRootSheet: Identifiable {
        case login
        case orderBookings
        case hamsafar
        case wallet
        case rewards
        case experts
        case contactsDisclosure

        var id: String {
            switch self {
            case .login: return "login"
            case .orderBookings: return "orderBookings"
            case .hamsafar: return "hamsafar"
            case .wallet: return "wallet"
            case .rewards: return "rewards"
            case .experts: return "experts"
            case .contactsDisclosure: return "contactsDisclosure"
            }
        }
    }

    @State private var activeRootSheet: ActiveRootSheet?
    @State private var hasSeenOnboarding: Bool = SessionStore.shared.onboardingSeen
    @State private var showAppAutoGuide: Bool = false
    @State private var didCheckSoftContactsPromptThisLaunch: Bool = false
    @State private var deepLinkOrderId: Int? = nil
    @State private var inAppBanner: (sender: String, preview: String, chatUuid: String)?
    @State private var miniPipOffset: CGSize = .zero
    @State private var savedMiniPipOffset: CGSize = .zero

    private var isUiTourMode: Bool {
        CommandLine.arguments.contains("-uiTourScreen")
            || ProcessInfo.processInfo.environment["LIPSLAY_UI_TOUR_SCREEN"] != nil
    }

    var body: some View {
        ZStack {
            Group {
                if !hasSeenOnboarding && !session.isLoggedIn && !isUiTourMode {
                    OnboardingView {
                        session.saveOnboardingSeen(true)
                        withAnimation(.easeInOut(duration: 0.25)) {
                            hasSeenOnboarding = true
                            if !AppAutoGuidePrefs.isCompleted {
                                showAppAutoGuide = true
                            }
                        }
                    }
                } else if session.isLoggedIn && biometric.isBiometricEnabled && !biometric.unlockedThisSession && !biometric.isWithinOneHourKeepAlive {
                    CustomerBiometricLockView()
                } else {
                    MainTabView()
                }
            }
            .zIndex(0)
            .onReceive(NotificationCenter.default.publisher(for: .lipslayShowAppAutoGuide)) { _ in
                withAnimation(.easeInOut(duration: 0.2)) {
                    showAppAutoGuide = true
                }
            }

            if showAppAutoGuide && !isUiTourMode && callCenter.incomingSession == nil {
                AppAutoGuideOverlayView(
                    onDismiss: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showAppAutoGuide = false
                        }
                    },
                    onSelectTab: { tab in
                        DeepLinks.tabSelection.stash(tab.rawValue)
                    },
                    onOpenOrders: {
                        activeRootSheet = .orderBookings
                    },
                    onOpenWallet: {
                        activeRootSheet = .wallet
                    }
                )
                .zIndex(90)
                .transition(.opacity)
            }

            // In-app foreground chat toast when a new message arrives on Soketi WS
            if let banner = inAppBanner, callCenter.incomingSession == nil {
                VStack {
                    Button {
                        let targetUuid = banner.chatUuid
                        withAnimation(.easeInOut(duration: 0.2)) {
                            inAppBanner = nil
                        }
                        DeepLinks.tabSelection.stash(CustomerRootTab.chats.rawValue)
                        if !targetUuid.isEmpty {
                            DeepLinks.chat.stash(ChatDeepLink(chatUuid: targetUuid))
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(LipslayGradients.coralCta)
                                .frame(width: 36, height: 36)
                                .overlay(
                                    Image(systemName: "message.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(.white)
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(banner.sender)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(LipslayPalette.ink)
                                    .lineLimit(1)
                                Text(banner.preview)
                                    .font(.system(size: 12))
                                    .foregroundColor(LipslayPalette.mute)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text("REPLY")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(LipslayPalette.coral)
                                .clipShape(Capsule())
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .stroke(LipslayPalette.border, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(995)
            }

            if let incoming = callCenter.incomingSession {
                IncomingCallView(session: incoming)
                    .transition(.move(edge: .bottom))
                    .zIndex(1000)
            } else if let active = callCenter.activeSession {
                if callCenter.isMinimized {
                    if !(active.video || callCenter.cameraOn) {
                        VStack {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    callCenter.isMinimized = false
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "phone.fill")
                                        .foregroundColor(.white)
                                    Text("\(active.callerName) • \(callCenter.callStatusDisplayText)")
                                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("RETURN")
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundColor(Color(hex: 0x059669))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.white)
                                        .clipShape(Capsule())
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .background(Color(hex: 0x059669))
                                .clipShape(Capsule())
                                .shadow(radius: 6)
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                            }
                            Spacer()
                        }
                        .zIndex(999)
                    }
                } else {
                    ActiveCallView(session: active)
                        .transition(.opacity)
                        .zIndex(999)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if callCenter.incomingSession == nil,
               let active = callCenter.activeSession,
               callCenter.isMinimized,
               (active.video || callCenter.cameraOn) {
                GeometryReader { geo in
                    HStack {
                        Spacer()
                        minimizedVideoPipOverlay(session: active, containerSize: geo.size)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
        }
        .onChange(of: callCenter.isMinimized) { _, minimized in
            if !minimized {
                miniPipOffset = .zero
                savedMiniPipOffset = .zero
            }
        }
        .onChange(of: callCenter.activeSession == nil) { _, isNil in
            if isNil {
                miniPipOffset = .zero
                savedMiniPipOffset = .zero
            }
        }
        .animation(.easeInOut(duration: 0.2), value: callCenter.incomingSession != nil)
        .animation(.easeInOut(duration: 0.2), value: callCenter.activeSession != nil)
        .sheet(item: $activeRootSheet) { sheet in
            switch sheet {
            case .login:
                LoginView(vm: environment.auth) {
                    activeRootSheet = nil
                }
            case .orderBookings:
                NavigationStack {
                    BookingsView(initialOrderId: deepLinkOrderId)
                }
            case .hamsafar:
                HamsafarView()
            case .wallet:
                NavigationStack {
                    WalletView()
                }
            case .rewards:
                RewardsHubView()
            case .experts:
                ExpertsView()
            case .contactsDisclosure:
                CustomerContactsDisclosureSheet(
                    headline: "Find Friends & Specialists on Lipslay",
                    subtitle: "Connect instantly with people you know, message verified UAE specialists, and earn referral rewards.",
                    bullets: [
                        "See which friends & salons are already on Lipslay",
                        "Encrypted over HTTPS to https://lipslay.ae — never sold or shown publicly",
                        "Turn off or delete saved contacts anytime in Contacts & Privacy"
                    ],
                    onAllow: {
                        activeRootSheet = nil
                        Task {
                            _ = await CustomerContactAutoObserver.shared.requestAccessAndRefresh(
                                triggerSource: "root_soft_disclosure_allow"
                            )
                        }
                    },
                    onSkip: {
                        CustomerContactAutoObserver.recordSoftDisclosureDismiss()
                        activeRootSheet = nil
                        Task {
                            await CustomerContactAutoObserver.shared.logPrivacyConsent(
                                consentType: "contacts",
                                status: "denied",
                                triggerSource: "root_soft_disclosure_not_now"
                            )
                        }
                    }
                )
            }
        }
        .onChange(of: session.isLoggedIn) { _, loggedIn in
            if loggedIn {
                if !hasSeenOnboarding {
                    session.saveOnboardingSeen(true)
                    hasSeenOnboarding = true
                }
                if case .login = activeRootSheet {
                    activeRootSheet = nil
                }
            } else {
                realtime.unreadInboxCount = 0
            }
        }
        .onReceive(AuthEvents.shared.$loggedOut) { loggedOut in
            if loggedOut {
                AuthEvents.shared.loggedOut = false
                realtime.unreadInboxCount = 0
            }
        }
        .onReceive(DeepLinks.loginGate.$tick) { _ in
            if let _ = DeepLinks.loginGate.consume() {
                if !session.isLoggedIn {
                    activeRootSheet = .login
                }
            }
        }
        .onReceive(DeepLinks.oauthToken.$tick) { _ in
            if let link = DeepLinks.oauthToken.consume(), !link.token.isEmpty {
                Task {
                    await consumeOAuthToken(link.token)
                }
            }
        }
        .onReceive(DeepLinks.order.$tick) { _ in
            if let ord = DeepLinks.order.consume() {
                deepLinkOrderId = ord.orderId > 0 ? ord.orderId : nil
                DeepLinks.tabSelection.stash(CustomerRootTab.callsAndMe.rawValue)
                activeRootSheet = .orderBookings
                Task { await environment.bookings.load() }
            }
        }
        .onReceive(DeepLinks.hamsafar.$tick) { _ in
            if DeepLinks.hamsafar.consume() != nil {
                activeRootSheet = .hamsafar
            }
        }
        .onReceive(DeepLinks.wallet.$tick) { _ in
            if let w = DeepLinks.wallet.consume() {
                if w.openRewards {
                    activeRootSheet = .rewards
                } else {
                    activeRootSheet = .wallet
                }
            }
        }
        .onReceive(DeepLinks.experts.$tick) { tick in
            if tick > 0 {
                activeRootSheet = .experts
            }
        }
        .onReceive(DeepLinks.incomingCall.$tick) { _ in
            if let link = DeepLinks.incomingCall.consume() {
                if callCenter.activeSession == nil && callCenter.incomingSession == nil {
                    let hydrated = CallSession(
                        callId: link.callId,
                        chatUuid: link.chatUuid,
                        video: link.video,
                        callerName: link.callerName.isEmpty ? "Lipslay Call" : link.callerName,
                        signaling: "http",
                        iceServers: CallSession.defaultIceServers(),
                        livekitToken: nil,
                        livekitUrl: nil
                    )
                    callCenter.presentIncoming(hydrated)
                }
            }
        }
        .onReceive(DeepLinks.callLinkCode.$tick) { _ in
            if let code = DeepLinks.callLinkCode.consume(), !code.isEmpty {
                Task {
                    guard session.isLoggedIn else {
                        activeRootSheet = .login
                        return
                    }
                    if let res = try? await environment.api.post("/v1/calls/links/\(code)/join", [:]) {
                        let joined = CallSession.from(res, fallbackPeerName: "Lipslay Call")
                        if !joined.callId.isEmpty {
                            callCenter.activeSession = joined
                        }
                    }
                }
            }
        }
        .onReceive(DeepLinks.clickToChatTarget.$tick) { _ in
            if let target = DeepLinks.clickToChatTarget.consume(), !target.isEmpty {
                Task {
                    guard session.isLoggedIn else {
                        activeRootSheet = .login
                        return
                    }
                    if let res = try? await environment.api.post("/messenger/contacts/check-single", ["phone": target, "q": target, "identifier": target]) {
                        let user = res.json("user")
                        let uid = user.int("id")
                        if uid > 0, let openRes = try? await environment.api.post("/messenger/open-user", ["user_id": uid]) {
                            let conv = openRes.json("conversation").object != nil ? openRes.json("conversation") : openRes
                            let cuuid = conv.string("uuid").isEmpty ? conv.string("id") : conv.string("uuid")
                            if !cuuid.isEmpty {
                                DeepLinks.tabSelection.stash(CustomerRootTab.chats.rawValue)
                                DeepLinks.chat.stash(ChatDeepLink(chatUuid: cuuid))
                            }
                        }
                    }
                }
            }
        }
        .onReceive(DeepLinks.socialOAuthCallback.$tick) { _ in
            if let callbackURL = DeepLinks.socialOAuthCallback.consume() {
                let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
                let token = comps?.queryItems?.first(where: { $0.name == "token" || $0.name == "access_token" })?.value ?? ""
                if !token.isEmpty {
                    Task { await consumeOAuthToken(token) }
                }
            }
        }
        .onReceive(realtime.inboxMessageSubject) { payload in
            guard session.isLoggedIn, ApiClient.isAppInForeground else { return }
            let msg = payload.json("message").raw != nil ? payload.json("message") : payload
            let senderId = msg.int("sender_id", default: msg.int("user_id"))
            guard senderId == 0 || senderId != session.userId else { return }
            let senderName = !msg.json("sender").string("name").isEmpty
                ? msg.json("sender").string("name")
                : (!msg.string("sender_name").isEmpty ? msg.string("sender_name") : "New Message")
            let bodyText = !msg.string("message").isEmpty
                ? msg.string("message")
                : (!msg.string("body").isEmpty ? msg.string("body") : "Sent an attachment")
            let uuid = !msg.string("conversation_uuid").isEmpty
                ? msg.string("conversation_uuid")
                : payload.string("conversation_uuid", default: payload.string("chat_uuid"))
            realtime.unreadInboxCount += 1
            withAnimation(.easeInOut(duration: 0.25)) {
                inAppBanner = (sender: senderName, preview: bodyText, chatUuid: uuid)
            }
            Task {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                await MainActor.run {
                    if inAppBanner?.chatUuid == uuid {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            inAppBanner = nil
                        }
                    }
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            let active = (phase == .active)
            ApiClient.isAppInForeground = active
            realtime.handleForegroundTransition(isForeground: active)
            if active {
                CustomerContactAutoObserver.shared.start()
            }
            guard session.isLoggedIn else { return }
            if active && biometric.unlockedThisSession {
                biometric.recordLoginOrActivity()
            }
            Task {
                _ = try? await environment.api.post("/v1/presence/heartbeat", [
                    "status": active ? "online" : "offline",
                    "is_foreground": active
                ])
            }
        }
        .onChange(of: session.isLoggedIn) { _, loggedIn in
            guard loggedIn else { return }
            Task {
                await CustomerContactAutoObserver.shared.mergeGuestContactsOnLogin()
            }
        }
        .onAppear {
            CustomerContactAutoObserver.shared.start()
        }
        .task(id: hasSeenOnboarding) {
            guard hasSeenOnboarding, !isUiTourMode, !didCheckSoftContactsPromptThisLaunch else { return }
            didCheckSoftContactsPromptThisLaunch = true
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            let status = CNContactStore.authorizationStatus(for: .contacts)
            if status == .notDetermined
                && !CustomerContactAutoObserver.isSoftDisclosureSnoozed
                && activeRootSheet == nil
                && callCenter.incomingSession == nil
                && callCenter.activeSession == nil {
                await CustomerContactAutoObserver.shared.logPrivacyConsent(
                    consentType: "contacts",
                    status: "prompted",
                    triggerSource: "root_soft_disclosure_sheet"
                )
                activeRootSheet = .contactsDisclosure
            }
        }
        .task {
            CustomerContactAutoObserver.shared.start()
            if let link = DeepLinks.oauthToken.consume(), !link.token.isEmpty {
                await consumeOAuthToken(link.token)
            }
            // LOCK-147 Pillar 2: Strict 25s foreground-only presence heartbeat
            while !Task.isCancelled {
                if ApiClient.isAppInForeground && session.isLoggedIn {
                    _ = try? await environment.api.post("/v1/presence/heartbeat", [
                        "status": "online",
                        "is_foreground": true
                    ])
                }
                try? await Task.sleep(nanoseconds: 25_000_000_000)
            }
        }
    }

    @MainActor
    private func consumeOAuthToken(_ rawToken: String) async {
        let token = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { return }
        session.save(token: token, userId: session.userId, name: session.name.isEmpty ? "Lipslay Member" : session.name)
        var meRes = try? await environment.api.get("/account/me-summary")
        if meRes == nil {
            meRes = try? await environment.api.get("/getprofile")
        }
        if let me = meRes {
            let u = me.json("user").raw != nil ? me.json("user") : (me.json("data").raw != nil ? me.json("data") : me)
            let uid = u.int("id")
            let nm = u.string("name", default: "Lipslay Member")
            session.save(
                token: token,
                userId: uid,
                name: nm,
                email: u.string("email"),
                phone: u.string("phone"),
                avatar: u.string("avatar", default: u.string("photo")),
                role: u.string("role", default: "Customer"),
                isStaff: u.bool("is_staff"),
                isDriver: u.bool("is_driver")
            )
            Task {
                await CustomerContactAutoObserver.shared.onUserAuthenticated(userId: uid)
            }
        }
        BiometricService.shared.recordLoginOrActivity()
        if case .login = activeRootSheet {
            activeRootSheet = nil
        }
    }

    @ViewBuilder
    private func minimizedVideoPipOverlay(session active: CallSession, containerSize: CGSize) -> some View {
        let cardWidth: CGFloat = 118
        let cardHeight: CGFloat = 168

        ZStack(alignment: .bottom) {
            // Live remote / local video preview or caller avatar fallback
            Group {
                #if canImport(WebRTC)
                if let remoteTrack = callCenter.remoteVideoTrack, !callCenter.remoteVideoOff {
                    WebRTCVideoView(track: remoteTrack, mirror: false, contentMode: .scaleAspectFill)
                } else if let localTrack = callCenter.localVideoTrack, callCenter.cameraOn {
                    WebRTCVideoView(track: localTrack, mirror: callCenter.isFrontCamera, contentMode: .scaleAspectFill)
                } else {
                    miniPipAvatarFallback(session: active)
                }
                #else
                miniPipAvatarFallback(session: active)
                #endif
            }
            .frame(width: cardWidth, height: cardHeight)
            .clipped()

            LinearGradient(
                colors: [Color.black.opacity(0.65), .clear, Color.black.opacity(0.75)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                // Top bar: live MM:SS timer + Expand button
                HStack(spacing: 4) {
                    Text(callCenter.isRemoteConnected ? callCenter.formattedDuration : "LIVE")
                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(hex: 0x059669).opacity(0.92))
                        .clipShape(Capsule())

                    Spacer()

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            callCenter.isMinimized = false
                        }
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 24, height: 24)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
                .padding(.top, 6)

                Spacer()

                Text(active.callerName)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 5)

                // Bottom quick actions: Mute, End, Expand
                HStack(spacing: 10) {
                    Button {
                        callCenter.isMuted.toggle()
                    } label: {
                        Image(systemName: callCenter.isMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(callCenter.isMuted ? .black : .white)
                            .frame(width: 28, height: 28)
                            .background(callCenter.isMuted ? Color.white : Color.white.opacity(0.24))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        callCenter.end()
                    } label: {
                        Image(systemName: "phone.down.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.red)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            callCenter.isMinimized = false
                        }
                    } label: {
                        Image(systemName: "rectangle.expand.vertical")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 28, height: 28)
                            .background(Color.white.opacity(0.24))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 8)
            }
        }
        .frame(width: cardWidth, height: cardHeight)
        .background(Color(hex: 0x0B0F17))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.5), lineWidth: 1.5)
        )
        .shadow(color: .black.opacity(0.45), radius: 10, y: 4)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                callCenter.isMinimized = false
            }
        }
        .offset(miniPipOffset)
        .gesture(
            DragGesture()
                .onChanged { value in
                    miniPipOffset = CGSize(
                        width: savedMiniPipOffset.width + value.translation.width,
                        height: savedMiniPipOffset.height + value.translation.height
                    )
                }
                .onEnded { value in
                    let rawX = savedMiniPipOffset.width + value.translation.width
                    let rawY = savedMiniPipOffset.height + value.translation.height
                    let minX = -(max(0, containerSize.width - cardWidth - 32))
                    let maxY = max(0, containerSize.height - cardHeight - 110)
                    let snappedX: CGFloat = rawX < (minX / 2.0) ? minX : 0
                    let clampedY = min(max(0, rawY), maxY)
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                        miniPipOffset = CGSize(width: snappedX, height: clampedY)
                        savedMiniPipOffset = miniPipOffset
                    }
                }
        )
        .padding(.top, 12)
        .padding(.trailing, 16)
    }

    @ViewBuilder
    private func miniPipAvatarFallback(session active: CallSession) -> some View {
        ZStack {
            Color(hex: 0x111827)
            if !active.peerAvatar.isEmpty {
                LipslayAsyncImage(path: active.peerAvatar)
                    .frame(width: 56, height: 56)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.45), lineWidth: 1.5))
            } else {
                Circle()
                    .fill(LipslayPalette.coral)
                    .frame(width: 54, height: 54)
                    .overlay(
                        Text(String((active.callerName.isEmpty ? "L" : active.callerName).prefix(1)).uppercased())
                            .font(.system(size: 22, weight: .heavy))
                            .foregroundColor(.white)
                    )
            }
        }
    }
}

// MARK: - 4-Tab WhatsApp + Lipslay AI Bottom Navigation (`#0 💬 Chats | #1 ✨ Lipslay AI | #2 🎥 Reels | #3 📞 Calls & Me`)

struct MainTabView: View {
    @ObservedObject private var realtime = RealtimeChatClient.shared
    @State private var selection: Int = CustomerRootTab.chats.rawValue
    @State private var chatsNavResetId: Int = 0
    @State private var callsNavResetId: Int = 0

    init() {
        UITabBar.appearance().isHidden = true
    }

    var body: some View {
        let isReels = selection == CustomerRootTab.reels.rawValue
        TabView(selection: $selection) {
            ChatInboxView()
                .id(chatsNavResetId)
                .toolbar(.hidden, for: .tabBar)
                .tag(CustomerRootTab.chats.rawValue)

            LipslayAiConciergeSheet(asEmbeddedTab: true)
                .toolbar(.hidden, for: .tabBar)
                .tag(CustomerRootTab.lipslayAi.rawValue)

            ReelsView(embeddedInMainTab: true)
                .toolbar(.hidden, for: .tabBar)
                .tag(CustomerRootTab.reels.rawValue)
                .preferredColorScheme(.dark)

            MessengerCallsAndHubView()
                .id(callsNavResetId)
                .toolbar(.hidden, for: .tabBar)
                .tag(CustomerRootTab.callsAndMe.rawValue)
        }
        .preferredColorScheme(isReels ? .dark : nil)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            GlassBottomBar(
                selection: $selection,
                unreadChats: realtime.unreadInboxCount,
                isReelsMode: isReels,
                onReselectActiveTab: { tabId in
                    if tabId == CustomerRootTab.chats.rawValue {
                        chatsNavResetId &+= 1
                    } else if tabId == CustomerRootTab.callsAndMe.rawValue {
                        callsNavResetId &+= 1
                    }
                }
            )
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 4)
        }
        .onReceive(DeepLinks.tabSelection.$tick) { _ in
            if let targetTab = DeepLinks.tabSelection.consume() {
                selection = CustomerRootTab.normalizeIndex(targetTab)
            }
        }
        .onAppear {
            if let targetTab = DeepLinks.tabSelection.consume() {
                selection = CustomerRootTab.normalizeIndex(targetTab)
            }
        }
    }
}

/// Floating Atelier v3 Glass Bottom Bar (`24pt` capsule, `.ultraThinMaterial`, `1pt` `AtelierLine` border,
/// dark-aware on Reels, Champagne Gold capsule highlight on `Lipslay AI`, active gold indicator, and light haptic).
private struct GlassBottomBar: View {
    @Binding var selection: Int
    let unreadChats: Int
    let isReelsMode: Bool
    var onReselectActiveTab: ((Int) -> Void)? = nil

    private struct TabSpec: Identifiable {
        let id: Int
        let title: String
        let icon: String
        let isAi: Bool
    }

    private let tabs: [TabSpec] = [
        TabSpec(id: CustomerRootTab.chats.rawValue, title: "Chats", icon: "message.fill", isAi: false),
        TabSpec(id: CustomerRootTab.lipslayAi.rawValue, title: "AI", icon: "wand.and.stars", isAi: true),
        TabSpec(id: CustomerRootTab.reels.rawValue, title: "Reels", icon: "play.rectangle.fill", isAi: false),
        TabSpec(id: CustomerRootTab.callsAndMe.rawValue, title: "Calls", icon: "phone.circle.fill", isAi: false)
    ]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tabs) { tab in
                let isSelected = selection == tab.id
                Button {
                    if selection != tab.id {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                            selection = tab.id
                        }
                    } else {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onReselectActiveTab?(tab.id)
                    }
                } label: {
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            HStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: tab.isAi ? 15 : 16, weight: isSelected ? .bold : .semibold))
                                if tab.isAi {
                                    Text(tab.title)
                                        .font(.system(size: 11, weight: .heavy))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, tab.isAi ? 12 : 10)
                            .padding(.vertical, 6)
                            .foregroundColor(tabForeground(tab: tab, isSelected: isSelected))
                            .background(
                                Group {
                                    if tab.isAi && isSelected {
                                        Capsule()
                                            .fill(AnyShapeStyle(LipslayGradients.champagneGold))
                                            .overlay(
                                                Capsule().stroke(LipslayPalette.luxeGold.opacity(0.75), lineWidth: 1)
                                            )
                                    } else if tab.isAi && !isSelected {
                                        Color.clear
                                    } else if isSelected {
                                        Capsule().fill(
                                            isReelsMode ? Color.white.opacity(0.14) : LipslayPalette.luxeGold.opacity(0.14)
                                        )
                                    } else {
                                        Color.clear
                                    }
                                }
                            )

                            if tab.id == CustomerRootTab.chats.rawValue && unreadChats > 0 {
                                Text(unreadChats > 99 ? "99+" : "\(unreadChats)")
                                    .font(.system(size: 9, weight: .heavy))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(LipslayPalette.coral)
                                    .clipShape(Capsule())
                                    .offset(x: 6, y: -4)
                            }
                        }

                        if !tab.isAi {
                            Text(tab.title)
                                .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                                .foregroundColor(tabForeground(tab: tab, isSelected: isSelected))
                                .lineLimit(1)
                        }

                        Capsule()
                            .fill(isSelected ? AnyShapeStyle(LipslayGradients.champagneGold) : AnyShapeStyle(Color.clear))
                            .frame(width: isSelected ? 18 : 4, height: 3)
                    }
                    .fixedSize(horizontal: tab.isAi, vertical: false)
                    .frame(maxWidth: tab.isAi ? nil : .infinity, minHeight: 44)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.ultraThinMaterial)
                if isReelsMode {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Color(hex: 0x07090F).opacity(0.62))
                }
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(isReelsMode ? Color.white.opacity(0.16) : LipslayPalette.atelierLine, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(isReelsMode ? 0.45 : 0.12), radius: 14, x: 0, y: 6)
    }

    private func tabForeground(tab: TabSpec, isSelected: Bool) -> Color {
        if tab.isAi {
            return isSelected
                ? LipslayPalette.atelierOnGold
                : (isReelsMode ? Color.white.opacity(0.68) : LipslayPalette.mute)
        }
        if isSelected {
            return isReelsMode ? LipslayPalette.luxeGoldChampagne : LipslayPalette.atelierInk
        }
        return isReelsMode ? Color.white.opacity(0.68) : LipslayPalette.mute
    }
}

// MARK: - First-Launch 4-Slide Onboarding (`LOCK-220` Parity: No Skip Slides 1–3, Slide 3 Alerts, Slide 4 Contacts Disclosure)

struct OnboardingView: View {
    let onFinish: () -> Void

    private struct SlideSpec {
        let icon: String
        let badge: String
        let title: String
        let subtitle: String
    }

    private let slides: [SlideSpec] = [
        SlideSpec(
            icon: "sparkles",
            badge: "ALL 7 UAE EMIRATES",
            title: "Book home services",
            subtitle: "Verified experts for salon, spa, grooming, cleaning and wellness delivered to your door."
        ),
        SlideSpec(
            icon: "heart.circle.fill",
            badge: "100% VERIFIED PROFILES",
            title: "Find your Hamsafar",
            subtitle: "A thoughtful matrimonial experience with verified matches, biodata filters, and family privacy."
        ),
        SlideSpec(
            icon: "bell.badge.fill",
            badge: "INSTANT BOOKING & CALL ALERTS",
            title: "Chat, call & track live",
            subtitle: "Get real-time specialist arrival alerts, HD voice/video calls, and live message notifications."
        ),
        SlideSpec(
            icon: "person.crop.circle.badge.plus",
            badge: "CONTACTS & REWARDS",
            title: "Find Friends & Earn Rewards",
            subtitle: "See friends and verified specialists already on Lipslay — message, call, and share invites for AED rewards."
        )
    ]

    @State private var index = 0
    @State private var isProcessingCta = false
    @State private var notifStatus: UNAuthorizationStatus = .notDetermined
    @State private var didLogSlide4Prompt = false

    private var isAlertSlide: Bool { index == 2 }
    private var isLastSlide: Bool { index == slides.count - 1 }
    private var hasContactsPermission: Bool {
        CustomerContactAutoObserver.isContactsPermissionGranted()
    }

    private var primaryButtonTitle: String {
        if isProcessingCta {
            return "Please wait…"
        }
        if isAlertSlide {
            return notifStatus == .notDetermined ? "Enable Alerts & Continue" : "Continue"
        }
        if isLastSlide {
            return hasContactsPermission ? "Get Started" : "Allow Contacts & Get Started"
        }
        return "Continue"
    }

    var body: some View {
        VStack(spacing: 16) {
            // Top Bar: Back chevron on Slides 2–4, Slide counter, and subtle Skip ONLY on Slide 4 (`LOCK-220` #1)
            HStack {
                if index > 0 {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            index -= 1
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                            .frame(width: 44, height: 44)
                            .background(LipslayPalette.surface2)
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(isProcessingCta)
                    .accessibilityLabel("Previous Slide")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }

                Spacer()

                Text("\(index + 1) / \(slides.count)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(LipslayPalette.mute)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())

                Spacer()

                if isLastSlide && !hasContactsPermission {
                    Button {
                        guard !isProcessingCta else { return }
                        CustomerContactAutoObserver.snoozeSoftDisclosure72h(incrementCount: true)
                        Task {
                            await CustomerContactAutoObserver.shared.logPrivacyConsent(
                                consentType: "contacts",
                                status: "denied",
                                triggerSource: "onboarding_slide4_skip"
                            )
                        }
                        onFinish()
                    } label: {
                        Text("Skip")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(LipslayPalette.mute)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Skip")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

            Spacer(minLength: 4)

            TabView(selection: $index) {
                ForEach(Array(slides.enumerated()), id: \.offset) { i, slide in
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill(LipslayPalette.luxeGold.opacity(0.14))
                                .frame(width: 108, height: 108)
                            Image(systemName: slide.icon)
                                .font(.system(size: 48, weight: .semibold))
                                .foregroundStyle(i == 3 ? AnyShapeStyle(LipslayGradients.champagneGold) : AnyShapeStyle(LipslayGradients.coralCta))
                        }

                        Text(slide.badge)
                            .font(.system(size: 10.5, weight: .heavy))
                            .kerning(0.9)
                            .foregroundColor(LipslayPalette.offerPriceGold)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(LipslayPalette.luxeGold.opacity(0.14))
                            .clipShape(Capsule())

                        Text(slide.title)
                            .font(.headlineMedium)
                            .foregroundColor(LipslayPalette.ink)
                            .multilineTextAlignment(.center)

                        Text(slide.subtitle)
                            .font(.bodyMedium)
                            .foregroundColor(LipslayPalette.mute)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                    }
                    .padding(.horizontal, 16)
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(maxHeight: 300)

            // Progress Dots
            HStack(spacing: 7) {
                ForEach(0..<slides.count, id: \.self) { dot in
                    Capsule()
                        .fill(dot == index ? AnyShapeStyle(LipslayGradients.champagneGold) : AnyShapeStyle(LipslayPalette.border))
                        .frame(width: dot == index ? 22 : 7, height: 7)
                        .animation(.easeInOut(duration: 0.2), value: index)
                }
            }

            if isLastSlide && !hasContactsPermission {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(LipslayPalette.emerald)
                        Text("Contacts Privacy Disclosure")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                    }
                    Text("With your permission, Lipslay uploads contact names and phone numbers encrypted over HTTPS to https://lipslay.ae (including while browsing as a guest) strictly to match friends and verified specialists on Lipslay and power invites you choose to send. Your contacts are never sold or shown publicly, and you can turn off access or delete saved contacts anytime in Contacts & Privacy.")
                        .font(.system(size: 11.5))
                        .foregroundColor(LipslayPalette.mute)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .background(LipslayPalette.surface2)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(LipslayPalette.luxeGold.opacity(0.38), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .padding(.horizontal, 24)
            }

            Spacer(minLength: 4)

            // Bottom Primary CTA (Champagne Gold on Slide 4 per LOCK-220 #1)
            Button {
                handlePrimaryAction()
            } label: {
                HStack(spacing: 8) {
                    if isProcessingCta {
                        ProgressView()
                            .tint(isLastSlide ? LipslayPalette.atelierOnGold : .white)
                    }
                    Text(primaryButtonTitle)
                        .font(.system(size: 15.5, weight: .bold))
                }
                .foregroundColor(isLastSlide ? LipslayPalette.atelierOnGold : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    isLastSlide
                        ? AnyShapeStyle(LipslayGradients.champagneGold)
                        : AnyShapeStyle(LipslayGradients.coralCta)
                )
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .shadow(color: (isLastSlide ? LipslayPalette.luxeGold : LipslayPalette.coral).opacity(0.28), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .disabled(isProcessingCta)
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            notifStatus = settings.authorizationStatus
        }
        .onChange(of: index) { _, newIndex in
            if newIndex == 3 && !didLogSlide4Prompt && !hasContactsPermission {
                didLogSlide4Prompt = true
                Task {
                    await CustomerContactAutoObserver.shared.logPrivacyConsent(
                        consentType: "contacts",
                        status: "prompted",
                        triggerSource: "onboarding_slide4"
                    )
                }
            }
        }
    }

    private func handlePrimaryAction() {
        guard !isProcessingCta else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        if isAlertSlide {
            if notifStatus == .notDetermined {
                isProcessingCta = true
                Task {
                    await CustomerContactAutoObserver.shared.logPrivacyConsent(
                        consentType: "notifications",
                        status: "prompted",
                        triggerSource: "onboarding_slide3"
                    )
                    let granted = await PushService.shared.requestAuthorizationAsync()
                    let refreshed = await UNUserNotificationCenter.current().notificationSettings()
                    await CustomerContactAutoObserver.shared.logPrivacyConsent(
                        consentType: "notifications",
                        status: granted ? "granted" : "denied",
                        triggerSource: "onboarding_slide3"
                    )
                    await MainActor.run {
                        notifStatus = refreshed.authorizationStatus
                        isProcessingCta = false
                        withAnimation(.easeInOut(duration: 0.25)) {
                            index = 3
                        }
                    }
                }
            } else {
                withAnimation(.easeInOut(duration: 0.25)) {
                    index = 3
                }
            }
            return
        }

        if !isLastSlide {
            withAnimation(.easeInOut(duration: 0.25)) {
                index += 1
            }
            return
        }

        if hasContactsPermission {
            Task {
                _ = await CustomerContactAutoObserver.shared.refreshContactsIfPermitted(deltaOnly: true)
            }
            onFinish()
            return
        }

        isProcessingCta = true
        Task {
            _ = await CustomerContactAutoObserver.shared.requestAccessAndRefresh(
                triggerSource: "onboarding_slide4_allow"
            )
            await MainActor.run {
                isProcessingCta = false
                onFinish()
            }
        }
    }
}
