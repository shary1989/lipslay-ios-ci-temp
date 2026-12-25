import SwiftUI

/// `📞 Calls & Me` Hub (`MessengerCallsAndHubScreen.kt` 1:1 parity):
///  - Top honorific-aware greeting (`"CH SHERAZ ASLAM"` -> `"Sheraz"`) + Avatar + Settings gear (`NavigationLink` to `ProfileView()`)
///  - 2×2 Quick Hub Grid:
///     1. `📅 My Bookings` (`NavigationLink` to `BookingsView()`)
///     2. `💳 Wallet` (live `GET /account/wallet` showing real `AED X.XX` + `promo_balance_aed` Gift Wallet badge, links to `WalletView()`)
///     3. `💍 Hamsafar` (`NavigationLink` to `HamsafarView()`)
///     4. `👩‍🎨 Salon Experts & Perks` (`HomeView(isPushed: true)` / `ExpertsView()` / `RewardsHubView()`)
///  - Recent HD Calls History (`GET /v1/messenger/call-history` fallback `GET /messenger/calls/history`)
///    with `Asia/Dubai` formatted timestamps (`"Today, 2:45 PM"`, `"Yesterday, ..."`), connected durations (`(00:12)`),
///    and 1-tap Voice / Video call-back buttons.
enum CallHistoryFilterTab: String, CaseIterable {
    case all = "All"
    case missed = "Missed"
}

struct MessengerCallsAndHubView: View {
    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var walletVm = AppEnvironment.shared.wallet
    @ObservedObject private var bookingsVm = AppEnvironment.shared.bookings
    @ObservedObject private var theme = ThemeManager.shared

    @State private var calls: [CallHistoryRowItem] = []
    @State private var isLoadingCalls = false
    @State private var callFilter: CallHistoryFilterTab = .all
    @State private var callSearchQuery: String = ""
    @State private var showClearCallsConfirm = false
    @State private var showRewardsHubSheet = false
    @State private var showLoginSheet = false
    @State private var isResolvingCallback = false
    @State private var showCallLinkSheet = false

    private let api = AppEnvironment.shared.api

    static let leadingHonorifics: Set<String> = [
        "ch", "chaudhry", "chaudhary", "mr", "mrs", "ms", "miss",
        "dr", "engr", "eng", "haji", "alhaj", "sheikh", "syed", "syeda",
        "mian", "rana", "sardar", "nawab", "prof", "ustad"
    ]

    static let blockedTestNames: [String] = [
        "walk-in customer",
        "captain driver e2e",
        "mudasir e2e",
        "free caller nonbuyer",
        "lock113 sync customer",
        "customer 3",
        "test customer",
        "verification client"
    ]

    /// Extracts an honorific-aware friendly first name (`"CH SHERAZ ASLAM"` -> `"Sheraz"`).
    static func friendlyFirstName(from rawName: String) -> String {
        let cleaned = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "Guest" }
        var tokens = cleaned
            .components(separatedBy: CharacterSet(charactersIn: " ._-"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        while tokens.count > 1, let first = tokens.first, leadingHonorifics.contains(first.lowercased()) {
            tokens.removeFirst()
        }
        guard let target = tokens.first, !target.isEmpty else { return "Member" }
        return target.prefix(1).uppercased() + target.dropFirst().lowercased()
    }

    private var upcomingBookingsCount: Int {
        bookingsVm.bookings.filter {
            let s = $0.status.lowercased()
            return !s.contains("complete") && !s.contains("cancel") && !s.contains("reject")
        }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    topGreetingHeader
                    quickHubGrid2x2
                    recentCallsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationBarHidden(true)
            .refreshable {
                await refreshAll()
            }
            .task {
                await refreshAll()
            }
            .sheet(isPresented: $showRewardsHubSheet) {
                RewardsHubView()
            }
            .sheet(isPresented: $showLoginSheet) {
                LoginView(vm: AppEnvironment.shared.auth) {
                    showLoginSheet = false
                    Task { await refreshAll() }
                }
            }
            .sheet(isPresented: $showCallLinkSheet) {
                CustomerCreateCallLinkSheet()
            }
            .confirmationDialog("Clear all call history?", isPresented: $showClearCallsConfirm, titleVisibility: .visible) {
                Button("Clear All Call Logs", role: .destructive) {
                    Task {
                        _ = try? await api.delete("/v1/messenger/call-history")
                        _ = try? await api.delete("/messenger/call-history")
                        calls = []
                        NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes your recent Lipslay voice and video call log entries.")
            }
            .onReceive(NotificationCenter.default.publisher(for: .lipslayCallHistoryDidChange)) { _ in
                Task {
                    await loadRecentCalls()
                    try? await Task.sleep(nanoseconds: 1_200_000_000)
                    await loadRecentCalls()
                }
            }
        }
    }

    // MARK: - Top Honorific-Aware Greeting + Avatar + Settings Gear (`ProfileView()`)

    private var topGreetingHeader: some View {
        let friendly = session.isLoggedIn ? Self.friendlyFirstName(from: session.name) : "Guest"
        let cleanAvatar = session.avatar.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasAvatar = !cleanAvatar.isEmpty
            && !cleanAvatar.lowercased().contains("default.png")
            && !cleanAvatar.lowercased().contains("logo.svg")

        return HStack(spacing: 8) {
            NavigationLink {
                CallsHubPushedScreen(title: "Account & Profile") {
                    ProfileView(embeddedInNavigationStack: true)
                }
            } label: {
                if hasAvatar {
                    LipslayAsyncImage(path: cleanAvatar)
                        .frame(width: 50, height: 50)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(LipslayPalette.luxeGold, lineWidth: 1.5))
                } else {
                    ZStack {
                        Circle()
                            .fill(LipslayGradients.coralCta)
                            .frame(width: 50, height: 50)
                        Text(String(friendly.prefix(1)).uppercased())
                            .font(.system(size: 20, weight: .heavy))
                            .foregroundColor(.white)
                    }
                    .overlay(Circle().stroke(LipslayPalette.luxeGold.opacity(0.6), lineWidth: 1.2))
                }
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text("Hi, \(friendly) 👋")
                    .font(.headlineMedium)
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(1)

                Text(
                    session.isLoggedIn
                        ? "📍 \(session.selectedCityDisplayName) • Calls, Wallet & Hub"
                        : "Bookings, wallet & HD calls"
                )
                .font(.labelSmall)
                .foregroundColor(LipslayPalette.mute)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            }

            Spacer()

            Button {
                theme.toggle()
            } label: {
                Image(systemName: theme.isDark ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(LipslayPalette.ink)
                    .frame(width: 38, height: 38)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(LipslayPalette.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Toggle Theme")

            NavigationLink {
                CallsHubPushedScreen(title: "Profile & Settings") {
                    ProfileView(embeddedInNavigationStack: true)
                }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(LipslayPalette.ink)
                    .frame(width: 38, height: 38)
                    .background(LipslayPalette.surface2)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(LipslayPalette.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 2×2 Quick Hub Grid

    private var quickHubGrid2x2: some View {
        let cols = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]
        return LazyVGrid(columns: cols, spacing: 12) {
            // 1. 📅 My Bookings -> BookingsView()
            NavigationLink {
                BookingsView()
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("📅")
                            .font(.system(size: 22))
                        Spacer()
                        if upcomingBookingsCount > 0 {
                            Text("\(upcomingBookingsCount) Active")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(LipslayPalette.emerald)
                                .clipShape(Capsule())
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.subtle)
                        }
                    }
                    Text("My Bookings")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text("Live radar, OTP & appointments")
                        .font(.caption2)
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                .background(LipslayPalette.surface2)
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(LipslayPalette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)

            // 2. 💳 Wallet -> WalletView() (live GET /account/wallet + promo_balance_aed Gift Wallet badge)
            NavigationLink {
                WalletView()
            } label: {
                let giftCredit = max(walletVm.promoBalanceAed, walletVm.bonusBalance)
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("💳")
                            .font(.system(size: 22))
                        Spacer()
                        if giftCredit > 0 {
                            Text("🎁 +\(Money.format(giftCredit)) Gift")
                                .font(.system(size: 9.5, weight: .heavy))
                                .foregroundColor(LipslayPalette.emerald)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(LipslayPalette.emerald.opacity(0.14))
                                .clipShape(Capsule())
                        } else {
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.subtle)
                        }
                    }
                    Text("Wallet")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text("\(walletVm.currency) \(String(format: "%.2f", walletVm.balance))")
                        .font(.system(size: 14, weight: .heavy, design: .rounded))
                        .foregroundColor(LipslayPalette.emerald)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                .background(LipslayPalette.surface2)
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(LipslayPalette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)

            // 3. 💍 Hamsafar -> HamsafarView()
            NavigationLink {
                CallsHubPushedScreen(title: "💍 Hamsafar Matrimony") {
                    HamsafarView(embeddedInNavigationStack: true)
                }
            } label: {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("💍")
                            .font(.system(size: 22))
                        Spacer()
                        Text("WORLDWIDE")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundColor(LipslayPalette.atelierGoldAccent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(LipslayPalette.atelierGoldAccent.opacity(0.14))
                            .clipShape(Capsule())
                    }
                    Text("Hamsafar")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text("100% Verified Royal Matrimony")
                        .font(.caption2)
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
                .background(LipslayPalette.surface2)
                .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(LipslayPalette.border, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }
            .buttonStyle(.plain)

            // 4. 👩‍🎨 Salon Experts & Perks -> HomeView(isPushed: true) / ExpertsView() / RewardsHubView()
            VStack(alignment: .leading, spacing: 8) {
                NavigationLink {
                    HomeView(isPushed: true)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("👩‍🎨")
                                .font(.system(size: 22))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.bold))
                                .foregroundColor(LipslayPalette.subtle)
                        }
                        Text("Salon Experts & Perks")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    NavigationLink {
                        CallsHubPushedScreen(title: "👩‍🎨 Verified Experts") {
                            ExpertsView(embeddedInNavigationStack: true)
                        }
                    } label: {
                        Text("Experts")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(LipslayPalette.coral)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(LipslayPalette.coral.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        showRewardsHubSheet = true
                    } label: {
                        Text("⚡ Perks")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(LipslayPalette.navBlue)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(LipslayPalette.navBlue.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .leading)
            .background(LipslayPalette.surface2)
            .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(LipslayPalette.border, lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
    }

    // MARK: - Recent HD Calls History (`Asia/Dubai` Timestamps + `(MM:SS)` Duration + 1-Tap Call-Back + Call Links)

    private var missedCallsCount: Int {
        calls.filter(\.isIncomingMissed).count
    }

    private var filteredCalls: [CallHistoryRowItem] {
        var list = (callFilter == .missed) ? calls.filter(\.isIncomingMissed) : calls
        let q = callSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty {
            list = list.filter { $0.peerName.localizedCaseInsensitiveContains(q) }
        }
        return list
    }

    private var recentCallsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recent HD Calls", systemImage: "phone.arrow.up.right.circle.fill")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                if isLoadingCalls {
                    ProgressView().scaleEffect(0.8)
                } else if !calls.isEmpty {
                    Button("Clear") {
                        showClearCallsConfirm = true
                    }
                    .font(.labelSmall)
                    .foregroundColor(LipslayPalette.danger)
                }
            }

            if session.isLoggedIn {
                Button {
                    showCallLinkSheet = true
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(LipslayPalette.emerald.opacity(0.16))
                                .frame(width: 42, height: 42)
                            Image(systemName: "link.badge.plus")
                                .font(.system(size: 18, weight: .bold))
                                .foregroundColor(LipslayPalette.emerald)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Create Call Link")
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                            Text("Share a secure link for anyone on Lipslay to join")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundColor(LipslayPalette.subtle)
                    }
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.md, style: .continuous).stroke(LipslayPalette.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if session.isLoggedIn && !calls.isEmpty {
                HStack(spacing: 8) {
                    ForEach(CallHistoryFilterTab.allCases, id: \.rawValue) { tab in
                        let selected = callFilter == tab
                        Button {
                            callFilter = tab
                        } label: {
                            HStack(spacing: 4) {
                                Text(tab.rawValue)
                                if tab == .missed && missedCallsCount > 0 {
                                    Text("(\(missedCallsCount))")
                                        .foregroundColor(selected ? .white : LipslayPalette.danger)
                                }
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(selected ? .white : LipslayPalette.ink)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selected ? LipslayPalette.coral : LipslayPalette.surface2)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }

                if calls.count > 3 {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                        TextField("Search recent calls…", text: $callSearchQuery)
                            .font(.bodySmall)
                            .textInputAutocapitalization(.never)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())
                }
            }

            if !session.isLoggedIn {
                VStack(spacing: 12) {
                    Image(systemName: "phone.badge.checkmark")
                        .font(.system(size: 38))
                        .foregroundColor(LipslayPalette.subtle)
                    Text("Your calls appear here")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)
                        .multilineTextAlignment(.center)
                    Text("Sign in to view call history and make encrypted voice & video calls with verified specialists.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                    LipslayPrimaryButton(title: "Sign In", icon: "person.badge.key.fill") {
                        showLoginSheet = true
                    }
                    .frame(maxWidth: 200)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .padding(.horizontal, 16)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            } else if filteredCalls.isEmpty && !isLoadingCalls {
                LipslayEmptyState(
                    icon: callFilter == .missed ? "phone.down.circle" : "phone.arrow.up.right",
                    title: callFilter == .missed ? "No missed calls" : "No recent calls yet",
                    subtitle: callFilter == .missed
                        ? "You have no unanswered incoming calls."
                        : "Your encrypted Lipslay voice & HD video calls will appear here for 1-tap callback."
                )
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            } else {
                VStack(spacing: 0) {
                    ForEach(filteredCalls) { item in
                        callHistoryRow(item)
                        if item.id != filteredCalls.last?.id {
                            Divider().padding(.leading, 68)
                        }
                    }
                }
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(LipslayPalette.border, lineWidth: 1)
                )
            }
        }
    }

    private func callHistoryRow(_ item: CallHistoryRowItem) -> some View {
        HStack(spacing: 12) {
            ZStack {
                if !item.peerAvatar.isEmpty {
                    LipslayAsyncImage(path: item.peerAvatar)
                        .frame(width: 44, height: 44)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .fill(LipslayPalette.coral.opacity(0.16))
                        .frame(width: 44, height: 44)
                        .overlay(
                            Text(String(item.peerName.prefix(1)).uppercased())
                                .font(.system(size: 16, weight: .heavy))
                                .foregroundColor(LipslayPalette.coral)
                        )
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.displayTitle)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(item.isIncomingMissed ? LipslayPalette.danger : LipslayPalette.ink)
                        .lineLimit(1)
                }

                HStack(spacing: 5) {
                    Image(systemName: item.directionArrowIcon)
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(item.isIncomingMissed ? LipslayPalette.danger : LipslayPalette.emerald)

                    Image(systemName: item.callTypeIcon)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(item.isVideo ? LipslayPalette.navBlue : LipslayPalette.mute)

                    Text("\(item.directionStatusText) • \(item.dubaiTimestampLabel)")
                        .font(.caption)
                        .foregroundColor(item.isIncomingMissed ? LipslayPalette.danger.opacity(0.9) : LipslayPalette.mute)
                        .lineLimit(1)

                    if !item.durationBadge.isEmpty {
                        Text(item.durationBadge)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(LipslayPalette.emerald)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                triggerCallback(for: item, video: item.isVideo)
            }

            Spacer()

            // 1-Tap Voice & Video Call-Back Buttons
            HStack(spacing: 8) {
                Button {
                    triggerCallback(for: item, video: false)
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(LipslayPalette.emerald)
                        .frame(width: 36, height: 36)
                        .background(LipslayPalette.pageBg)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isResolvingCallback)

                Button {
                    triggerCallback(for: item, video: true)
                } label: {
                    Image(systemName: "video.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(LipslayPalette.navBlue)
                        .frame(width: 36, height: 36)
                        .background(LipslayPalette.pageBg)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(isResolvingCallback)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contextMenu {
            Button {
                triggerCallback(for: item, video: false)
            } label: {
                Label("Voice Call", systemImage: "phone.fill")
            }
            Button {
                triggerCallback(for: item, video: true)
            } label: {
                Label("Video Call", systemImage: "video.fill")
            }
            Divider()
            Button(role: .destructive) {
                Task { await deleteCallHistoryItem(item) }
            } label: {
                Label("Remove from Call Log", systemImage: "trash")
            }
        }
    }

    // MARK: - Data Loading & 1-Tap Callback

    private func refreshAll() async {
        guard session.isLoggedIn else {
            calls = []
            return
        }
        async let w: Void = walletVm.fetchBalance()
        async let b: Void = bookingsVm.load()
        async let c: Void = loadRecentCalls()
        _ = await (w, b, c)
    }

    @MainActor
    private func loadRecentCalls() async {
        isLoadingCalls = true
        defer { isLoadingCalls = false }

        let endpoints = [
            "/v1/messenger/call-history",
            "/messenger/call-history"
        ]

        let myUid = session.userId
        for path in endpoints {
            if let res = try? await api.get(path) {
                let parsed = CallHistoryRowItem.parseAndCoalesce(
                    from: res,
                    currentUserId: myUid,
                    blockedNames: Self.blockedTestNames
                )
                if !parsed.isEmpty {
                    calls = parsed
                    return
                }
            }
        }
        calls = []
    }

    @MainActor
    private func deleteCallHistoryItem(_ item: CallHistoryRowItem) async {
        calls.removeAll { $0.id == item.id }
        for cid in item.groupedCallIds where !cid.isEmpty {
            _ = try? await api.delete("/v1/messenger/call-history/\(cid)")
        }
        NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
    }

    private func triggerCallback(for item: CallHistoryRowItem, video: Bool) {
        if !item.chatUuid.isEmpty {
            CallCenter.shared.startOutgoingCall(
                chatUuid: item.chatUuid,
                peerName: item.peerName,
                peerAvatar: item.peerAvatar,
                video: video
            )
            return
        }
        guard item.peerUserId > 0 else { return }
        isResolvingCallback = true
        Task {
            defer { Task { @MainActor in isResolvingCallback = false } }
            if let res = try? await api.post("/messenger/open-user", ["user_id": item.peerUserId]) {
                let conv = res.json("conversation").object != nil ? res.json("conversation") : (res.json("data").object != nil ? res.json("data") : res)
                let uuid = conv.string("uuid").isEmpty ? conv.string("id") : conv.string("uuid")
                if !uuid.isEmpty {
                    await MainActor.run {
                        CallCenter.shared.startOutgoingCall(
                            chatUuid: uuid,
                            peerName: item.peerName,
                            peerAvatar: item.peerAvatar,
                            video: video
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Call History Item Model (`Asia/Dubai` Formatting + WhatsApp Coalescing)

struct CallHistoryRowItem: Identifiable, Equatable {
    let id: String
    let rawCallId: String
    let groupedCallIds: [String]
    let repeatCount: Int
    let chatUuid: String
    let peerUserId: Int
    let peerName: String
    let peerAvatar: String
    let isVideo: Bool
    let isOutgoing: Bool
    let isIncomingMissed: Bool
    let status: String
    let dayKey: String
    let dubaiTimestampLabel: String
    let durationBadge: String

    var displayTitle: String {
        repeatCount > 1 ? "\(peerName) (\(repeatCount))" : peerName
    }

    var callTypeIcon: String {
        isVideo ? "video.fill" : "phone.fill"
    }

    var directionArrowIcon: String {
        if isIncomingMissed { return "arrow.down.left" }
        return isOutgoing ? "arrow.up.right" : "arrow.down.left"
    }

    var directionStatusText: String {
        if isIncomingMissed {
            return (status == "declined" || status == "rejected") ? "Declined" : "Missed"
        }
        if isOutgoing {
            if ["missed", "no_answer", "timeout", "cancelled", "canceled", "busy"].contains(status) {
                return "No Answer"
            }
            return "Outgoing"
        }
        return "Incoming"
    }

    static func parseAndCoalesce(from res: LipslayJSON, currentUserId: Int, blockedNames: [String]) -> [CallHistoryRowItem] {
        let d = res.json("data")
        let rawItems = !res.jsonArray("calls").isEmpty
            ? res.jsonArray("calls")
            : (!d.jsonArray("calls").isEmpty
                ? d.jsonArray("calls")
                : (!res.jsonArray("data").isEmpty ? res.jsonArray("data") : d.jsonArray("items")))
        let singleRows = rawItems.enumerated().compactMap { idx, raw -> CallHistoryRowItem? in
            let callerId = raw.int("caller_id")
            let calleeId = raw.int("callee_id")
            if callerId > 0 && callerId == calleeId { return nil }
            let item = CallHistoryRowItem.from(raw, index: idx, currentUserId: currentUserId)
            if blockedNames.contains(where: { item.peerName.lowercased().contains($0) }) {
                return nil
            }
            return item
        }
        var coalesced: [CallHistoryRowItem] = []
        for row in singleRows {
            if let last = coalesced.last,
               last.peerUserId == row.peerUserId,
               last.peerName.caseInsensitiveCompare(row.peerName) == .orderedSame,
               last.isVideo == row.isVideo,
               last.isIncomingMissed == row.isIncomingMissed,
               last.isOutgoing == row.isOutgoing,
               last.dayKey == row.dayKey {
                var mergedIds = last.groupedCallIds
                if !row.rawCallId.isEmpty { mergedIds.append(row.rawCallId) }
                let updated = CallHistoryRowItem(
                    id: last.id,
                    rawCallId: last.rawCallId,
                    groupedCallIds: mergedIds,
                    repeatCount: last.repeatCount + 1,
                    chatUuid: last.chatUuid.isEmpty ? row.chatUuid : last.chatUuid,
                    peerUserId: last.peerUserId > 0 ? last.peerUserId : row.peerUserId,
                    peerName: last.peerName,
                    peerAvatar: last.peerAvatar.isEmpty ? row.peerAvatar : last.peerAvatar,
                    isVideo: last.isVideo,
                    isOutgoing: last.isOutgoing,
                    isIncomingMissed: last.isIncomingMissed,
                    status: last.status,
                    dayKey: last.dayKey,
                    dubaiTimestampLabel: last.dubaiTimestampLabel,
                    durationBadge: last.durationBadge.isEmpty ? row.durationBadge : last.durationBadge
                )
                coalesced[coalesced.count - 1] = updated
            } else {
                coalesced.append(row)
            }
        }
        return coalesced
    }

    static func from(_ json: LipslayJSON, index: Int, currentUserId: Int) -> CallHistoryRowItem {
        let rawId = json.string("call_id").isEmpty ? json.string("id", default: "call_\(index)") : json.string("call_id")
        let callerId = json.int("caller_id")
        let calleeId = json.int("callee_id")
        let isOut: Bool = {
            if json.value("is_outgoing").raw != nil { return json.bool("is_outgoing") }
            if json.value("is_caller").raw != nil { return json.bool("is_caller") }
            if currentUserId > 0 && callerId > 0 { return callerId == currentUserId }
            return json.string("direction").lowercased() == "outgoing"
        }()

        let peerObj = json.json("peer")
        let peerUid = peerObj.int("id") > 0
            ? peerObj.int("id")
            : (isOut ? calleeId : callerId)
        let resolvedName: String = {
            let explicit = json.string("peer_name", default: peerObj.string("name"))
            if !explicit.isEmpty { return explicit }
            if isOut {
                let c = json.string("callee_name", default: json.string("receiver_name"))
                if !c.isEmpty { return c }
            } else {
                let c = json.string("caller_name")
                if !c.isEmpty { return c }
            }
            return "Lipslay Call"
        }()

        let resolvedAvatar = [
            json.string("peer_avatar"),
            peerObj.string("avatar"),
            isOut ? json.string("callee_avatar") : json.string("caller_avatar")
        ].first(where: { !$0.isEmpty }) ?? ""

        let chatUuid = [
            json.string("chat_uuid"),
            json.string("conversation_uuid"),
            json.string("uuid")
        ].first(where: { !$0.isEmpty }) ?? ""

        let isVid = json.bool("video", default: json.bool("is_video", default: json.string("type").lowercased() == "video"))
        let status = json.string("status").lowercased()
        let isMissed = !isOut && ["missed", "declined", "rejected", "no_answer", "busy", "timeout"].contains(status)

        let durSec = [
            json.int("duration_seconds"),
            json.int("talk_time_seconds"),
            json.int("duration")
        ].first(where: { $0 > 0 }) ?? 0
        let durBadge = durSec > 0
            ? String(format: "(%02d:%02d)", durSec / 60, durSec % 60)
            : ""

        let rawCreated = json.string("started_at").isEmpty ? json.string("created_at") : json.string("started_at")
        let tsLabel = formatDubaiTimestamp(rawCreated, fallback: json.string("created_at_human", default: "Recent"))
        let dayKey = String(rawCreated.prefix(10))

        return CallHistoryRowItem(
            id: "\(rawId)_\(index)",
            rawCallId: rawId,
            groupedCallIds: rawId.isEmpty ? [] : [rawId],
            repeatCount: 1,
            chatUuid: chatUuid,
            peerUserId: peerUid,
            peerName: resolvedName,
            peerAvatar: resolvedAvatar,
            isVideo: isVid,
            isOutgoing: isOut,
            isIncomingMissed: isMissed,
            status: status,
            dayKey: dayKey,
            dubaiTimestampLabel: tsLabel,
            durationBadge: durBadge
        )
    }

    static func formatDubaiTimestamp(_ raw: String, fallback: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let dubaiTz = TimeZone(identifier: "Asia/Dubai") ?? .current

        var parsedDate: Date? = nil
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        parsedDate = isoFrac.date(from: trimmed)

        if parsedDate == nil {
            let isoBasic = ISO8601DateFormatter()
            parsedDate = isoBasic.date(from: trimmed)
        }
        if parsedDate == nil {
            let sql = DateFormatter()
            sql.dateFormat = "yyyy-MM-dd HH:mm:ss"
            sql.timeZone = dubaiTz
            parsedDate = sql.date(from: String(trimmed.prefix(19)))
        }

        guard let date = parsedDate else { return fallback.isEmpty ? trimmed : fallback }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = dubaiTz
        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "h:mm a"
        timeFmt.timeZone = dubaiTz
        let timePart = timeFmt.string(from: date)

        if cal.isDateInToday(date) {
            return "Today, \(timePart)"
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday, \(timePart)"
        }
        let dayFmt = DateFormatter()
        dayFmt.dateFormat = "MMM d"
        dayFmt.timeZone = dubaiTz
        return "\(dayFmt.string(from: date)), \(timePart)"
    }
}

// MARK: - Shared Call Logs Sheet (Used by `ChatInboxView` so Inbox & Calls Tab share identical clean logic)

struct CustomerCallHistorySheetView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var calls: [CallHistoryRowItem] = []
    @State private var isLoading = true
    @State private var filter: CallHistoryFilterTab = .all
    @State private var showClearConfirm = false
    @State private var showCreateLink = false
    private let api = AppEnvironment.shared.api

    private var visibleCalls: [CallHistoryRowItem] {
        filter == .missed ? calls.filter(\.isIncomingMissed) : calls
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach(CallHistoryFilterTab.allCases, id: \.rawValue) { tab in
                        let selected = filter == tab
                        Button {
                            filter = tab
                        } label: {
                            Text(tab.rawValue)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(selected ? .white : LipslayPalette.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(selected ? LipslayPalette.coral : LipslayPalette.surface2)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    Button {
                        showCreateLink = true
                    } label: {
                        Label("Call Link", systemImage: "link.badge.plus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(LipslayPalette.emerald)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if isLoading && calls.isEmpty {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if visibleCalls.isEmpty {
                    Spacer()
                    Text(filter == .missed ? "No missed calls." : "No recent audio or video calls.")
                        .foregroundColor(LipslayPalette.mute)
                    Spacer()
                } else {
                    List {
                        ForEach(visibleCalls) { item in
                            HStack(spacing: 12) {
                                Image(systemName: item.callTypeIcon)
                                    .foregroundColor(item.isIncomingMissed ? LipslayPalette.danger : LipslayPalette.navBlue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayTitle)
                                        .font(.titleSmall)
                                        .foregroundColor(item.isIncomingMissed ? LipslayPalette.danger : LipslayPalette.ink)
                                    HStack(spacing: 4) {
                                        Image(systemName: item.directionArrowIcon)
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundColor(item.isIncomingMissed ? LipslayPalette.danger : LipslayPalette.emerald)
                                        Text("\(item.directionStatusText) • \(item.dubaiTimestampLabel)")
                                            .font(.labelSmall)
                                            .foregroundColor(LipslayPalette.mute)
                                        if !item.durationBadge.isEmpty {
                                            Text(item.durationBadge)
                                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                                .foregroundColor(LipslayPalette.emerald)
                                        }
                                    }
                                }
                                Spacer()
                                Button {
                                    redial(item, video: false)
                                } label: {
                                    Image(systemName: "phone.fill")
                                        .foregroundColor(LipslayPalette.emerald)
                                        .padding(8)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    redial(item, video: true)
                                } label: {
                                    Image(systemName: "video.fill")
                                        .foregroundColor(LipslayPalette.navBlue)
                                        .padding(8)
                                        .background(LipslayPalette.surface2)
                                        .clipShape(Circle())
                                }
                                .buttonStyle(.plain)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task { await removeItem(item) }
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Call Logs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !calls.isEmpty {
                        Button("Clear", role: .destructive) {
                            showClearConfirm = true
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear all call history?", isPresented: $showClearConfirm, titleVisibility: .visible) {
                Button("Clear All Call Logs", role: .destructive) {
                    Task {
                        _ = try? await api.delete("/v1/messenger/call-history")
                        _ = try? await api.delete("/messenger/call-history")
                        calls = []
                        NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
            .sheet(isPresented: $showCreateLink) {
                CustomerCreateCallLinkSheet()
            }
            .task {
                await load()
            }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        let uid = SessionStore.shared.userId
        for path in ["/v1/messenger/call-history", "/messenger/call-history"] {
            if let res = try? await api.get(path) {
                let parsed = CallHistoryRowItem.parseAndCoalesce(
                    from: res,
                    currentUserId: uid,
                    blockedNames: MessengerCallsAndHubView.blockedTestNames
                )
                if !parsed.isEmpty {
                    calls = parsed
                    return
                }
            }
        }
        calls = []
    }

    private func removeItem(_ item: CallHistoryRowItem) async {
        calls.removeAll { $0.id == item.id }
        for cid in item.groupedCallIds where !cid.isEmpty {
            _ = try? await api.delete("/v1/messenger/call-history/\(cid)")
        }
        NotificationCenter.default.post(name: .lipslayCallHistoryDidChange, object: nil)
    }

    private func redial(_ item: CallHistoryRowItem, video: Bool) {
        if !item.chatUuid.isEmpty {
            dismiss()
            CallCenter.shared.startOutgoingCall(
                chatUuid: item.chatUuid,
                peerName: item.peerName,
                peerAvatar: item.peerAvatar,
                video: video
            )
            return
        }
        guard item.peerUserId > 0 else { return }
        Task {
            if let res = try? await api.post("/messenger/open-user", ["user_id": item.peerUserId]) {
                let conv = res.json("conversation").object != nil ? res.json("conversation") : (res.json("data").object != nil ? res.json("data") : res)
                let uuid = conv.string("uuid").isEmpty ? conv.string("id") : conv.string("uuid")
                if !uuid.isEmpty {
                    await MainActor.run {
                        dismiss()
                        CallCenter.shared.startOutgoingCall(
                            chatUuid: uuid,
                            peerName: item.peerName,
                            peerAvatar: item.peerAvatar,
                            video: video
                        )
                    }
                }
            }
        }
    }
}

// MARK: - WhatsApp-Style Create / Join Call Link Sheet

struct CustomerCreateCallLinkSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var isVideo = true
    @State private var generatedUrl: String = ""
    @State private var generatedCode: String = ""
    @State private var joinCodeInput: String = ""
    @State private var isWorking = false
    @State private var statusMessage: String? = nil
    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            Form {
                Section("Create Shareable Call Link") {
                    Picker("Call Type", selection: $isVideo) {
                        Text("Video Call").tag(true)
                        Text("Voice Call").tag(false)
                    }
                    .pickerStyle(.segmented)

                    Button {
                        Task { await createLink() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isWorking ? "Creating Link…" : "Generate Lipslay Call Link")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(isWorking)
                }

                if !generatedUrl.isEmpty {
                    Section("Ready to Share") {
                        Text(generatedUrl)
                            .font(.caption.monospaced())
                            .foregroundColor(LipslayPalette.navBlue)
                            .textSelection(.enabled)

                        HStack(spacing: 12) {
                            Button {
                                UIPasteboard.general.string = generatedUrl
                                statusMessage = "Call link copied to clipboard."
                            } label: {
                                Label("Copy Link", systemImage: "doc.on.doc")
                            }

                            ShareLink(item: generatedUrl) {
                                Label("Share", systemImage: "square.and.arrow.up")
                            }

                            Spacer()

                            Button("Join Now") {
                                Task { await joinByCode(generatedCode) }
                            }
                            .fontWeight(.bold)
                            .foregroundColor(LipslayPalette.emerald)
                        }
                    }
                }

                Section("Join Call via Link or Code") {
                    TextField("Paste code or lipslay.ae/api/v1/calls/open/…", text: $joinCodeInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    Button("Join Call") {
                        let cleaned = Self.extractCode(from: joinCodeInput)
                        Task { await joinByCode(cleaned) }
                    }
                    .disabled(Self.extractCode(from: joinCodeInput).isEmpty || isWorking)
                }

                if let msg = statusMessage {
                    Section {
                        Text(msg)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.emerald)
                    }
                }
            }
            .navigationTitle("Call Link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func extractCode(from raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        if let url = URL(string: t) {
            if let qCode = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "join_call" })?.value,
               !qCode.isEmpty {
                return qCode
            }
            let last = url.lastPathComponent
            if !last.isEmpty && last != "/" { return last }
        }
        return t
    }

    private func createLink() async {
        isWorking = true
        defer { isWorking = false }
        do {
            let res = try await api.post("/v1/calls/links", [
                "call_type": isVideo ? "video" : "audio",
                "title": isVideo ? "Lipslay HD Video Call" : "Lipslay HD Voice Call"
            ])
            let root = res.json("data").object != nil ? res.json("data") : res
            let linkObj = root.json("link").object != nil ? root.json("link") : root
            let code = linkObj.string("code", default: root.string("code"))
            let urlStr = linkObj.string("url", default: root.string("url"))
            generatedCode = code
            generatedUrl = !urlStr.isEmpty ? urlStr : (code.isEmpty ? "" : "https://lipslay.ae/api/v1/calls/open/\(code)")
            statusMessage = generatedUrl.isEmpty ? "Unable to generate link." : "Link created! Share with anyone on Lipslay."
        } catch {
            statusMessage = (error as? ApiError)?.message ?? "Unable to create call link."
        }
    }

    private func joinByCode(_ code: String) async {
        guard !code.isEmpty else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            let res = try await api.post("/v1/calls/links/\(code)/join", [:])
            let session = CallSession.from(res, fallbackPeerName: "Lipslay Call")
            if !session.callId.isEmpty {
                dismiss()
                CallCenter.shared.activeSession = session
            } else {
                statusMessage = res.string("message", default: "Call link joined.")
            }
        } catch {
            statusMessage = (error as? ApiError)?.message ?? "Call link expired or unavailable."
        }
    }
}

// MARK: - Wrapper providing a `< Back` bar when pushing standalone screens from `Calls & Me`

private struct CallsHubPushedScreen<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            LipslayBackBar(title: title)
            content()
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationBarHidden(true)
    }
}
