import SwiftUI

struct StaffRingingBookingOffer: Identifiable {
    let id: Int
    let payload: [String: Any]
}

struct StaffHomeView: View {
    @Environment(StaffAuthStore.self) private var auth
    @ObservedObject private var session = StaffSessionStore.shared
    @ObservedObject private var theme = StaffThemeManager.shared
    var onSwitchTab: ((Int) -> Void)? = nil
    @State private var isOnline = StaffSessionStore.shared.isOnline
    @State private var isLoading = true

    // Shift Clock-In / Clock-Out state (Strict API verification — never toggles on error!)
    @State private var isClockedIn = UserDefaults.standard.bool(forKey: "staff_clocked_in")
    @State private var shiftStartedAt = ""
    @State private var shiftWorkedToday = "0h 00m"
    @State private var isTogglingShift = false
    @State private var shiftErrorBanner: String? = nil
    @State private var onlineErrorBanner: String? = nil
    @State private var offerErrorBanner: String? = nil

    // Approval & App Version Banners
    @State private var isPendingApproval = false
    @State private var approvalBannerStatus = ""
    @State private var appUpdateVersion: String? = nil
    @State private var appUpdateMessage: String = ""
    @State private var appUpdateStoreURL: String = "https://apps.apple.com/app/id6828650664"

    // Weekly Calendar Glance state
    @State private var selectedDayOffset = 0

    // Dashboard metrics
    @State private var totalRevenue = "0.00"
    @State private var todayEarnings = "0.00"
    @State private var walletBalance = "0.00"
    @State private var completedJobsCount = 0
    @State private var pendingJobsCount = 0
    @State private var ratingText = "5.0"

    // Bookings, Ringing Offer & Chats
    @State private var todayJobs: [[String: Any]] = []
    @State private var pendingOffer: [String: Any]? = nil
    @State private var ringingBookingOffer: StaffRingingBookingOffer? = nil
    @State private var dismissedOfferIds: Set<Int> = []
    @State private var recentChats: [StaffChatConversationItem] = []

    // Live Queue Strip (`ProHubQueueStrip` Parity)
    @State private var queueWaitingStart = 0
    @State private var queueWaitingCustomer = 0
    @State private var queueCustomerRevised = 0

    // Recovery Email + 6-Digit OTP Card
    @State private var needsPersonalEmailFlag = false
    @State private var emailVerifiedFlag = false
    @State private var recoveryCardDismissed = false
    @State private var recoveryEmailDraft = ""
    @State private var recoveryOtpDraft = ""
    @State private var recoveryOtpSent = false
    @State private var isSendingRecoveryOtp = false
    @State private var isVerifyingRecoveryOtp = false
    @State private var recoveryCardMessage: String? = nil
    @State private var recoveryCardError: String? = nil
    @State private var recoveryVerifiedBanner: String? = nil

    // Sheets & Deep-Link Navigation
    @State private var showNotificationsSheet = false
    @State private var showAddBookingSheet = false
    @State private var unreadNotificationsCount = 0
    @State private var activeChatConversation: StaffChatConversationItem?
    @State private var deepLinkedOrderId: Int?

    private var shouldShowRecoveryEmailCard: Bool {
        guard !recoveryCardDismissed, !emailVerifiedFlag else { return false }
        let currentEmail = (auth.user?.email ?? session.email)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let isEmptyOrSynthetic = currentEmail.isEmpty
            || currentEmail.hasSuffix("@lipslay.ae")
            || currentEmail.hasSuffix(".local")
        return isEmptyOrSynthetic || needsPersonalEmailFlag
    }

    private var greetingText: String {
        let hour = Calendar.current.component(.hour, from: Date())
        if hour < 12 { return "Good Morning" }
        if hour < 17 { return "Good Afternoon" }
        return "Good Evening"
    }

    private var weekDays: [(offset: Int, dayShort: String, dateNum: String, dateISO: String, isToday: Bool)] {
        let cal = Calendar.current
        let today = Date()
        let dfShort = DateFormatter()
        dfShort.dateFormat = "EEE"
        let dfNum = DateFormatter()
        dfNum.dateFormat = "d"
        let dfISO = DateFormatter()
        dfISO.dateFormat = "yyyy-MM-dd"

        return (-1...5).map { offset in
            let d = cal.date(byAdding: .day, value: offset, to: today) ?? today
            return (
                offset: offset,
                dayShort: dfShort.string(from: d).uppercased(),
                dateNum: dfNum.string(from: d),
                dateISO: dfISO.string(from: d),
                isToday: offset == 0
            )
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    headerCard

                    if let onlineErr = onlineErrorBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.white)
                            Text(onlineErr)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                onlineErrorBanner = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(12)
                        .background(StaffPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    if let ver = appUpdateVersion {
                        appVersionUpdateBanner(version: ver)
                    }

                    if isPendingApproval {
                        pendingReviewComplianceBanner
                    }

                    if let verifiedMsg = recoveryVerifiedBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(.white)
                            Text(verifiedMsg)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                recoveryVerifiedBanner = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(12)
                        .background(StaffTheme.emerald)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    if shouldShowRecoveryEmailCard {
                        recoveryEmailOtpCard
                    }

                    if queueWaitingStart > 0 || queueWaitingCustomer > 0 || queueCustomerRevised > 0 {
                        StaffProHubQueueStrip(
                            waitingStart: queueWaitingStart,
                            waitingCustomer: queueWaitingCustomer,
                            customerRevised: queueCustomerRevised
                        ) {
                            onSwitchTab?(1)
                        }
                    }

                    if let shiftErr = shiftErrorBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.white)
                            Text(shiftErr)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                shiftErrorBanner = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(12)
                        .background(StaffPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }

                    shiftClockCard
                    powerPassAffiliateBanner
                    crmAndGrowBannerRow
                    weeklyCalendarGlance
                    if let offerErr = offerErrorBanner {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.white)
                            Text(offerErr)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                offerErrorBanner = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(12)
                        .background(StaffPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    if let offer = pendingOffer {
                        pendingOfferBanner(offer)
                    }
                    earningsHeroCard
                    quickActionBannerRow
                    todayScheduleSection
                    recentChatsSection
                    StaffSafeAdMobBannerView(placement: "staff_home_bottom")
                }
                .padding(16)
                .padding(.bottom, 28)
            }
            .background(StaffTheme.background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .refreshable {
                await loadDashboard()
            }
            .navigationDestination(item: $activeChatConversation) { conv in
                StaffChatThreadView(conversation: conv)
            }
            .navigationDestination(isPresented: Binding(
                get: { deepLinkedOrderId != nil },
                set: { if !$0 { deepLinkedOrderId = nil } }
            )) {
                if let oid = deepLinkedOrderId {
                    StaffJobCardView(orderId: oid)
                }
            }
            .sheet(isPresented: $showNotificationsSheet) {
                StaffNotificationsSheet(
                    onOpenOrder: { oid in
                        showNotificationsSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 280_000_000)
                            deepLinkedOrderId = oid
                        }
                    },
                    onOpenChat: { conv in
                        showNotificationsSheet = false
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 280_000_000)
                            activeChatConversation = conv
                        }
                    }
                )
                .environment(StaffAuthStore.shared)
            }
            .sheet(isPresented: $showAddBookingSheet) {
                StaffAddBookingSheet { _ in
                    Task { await loadDashboard() }
                }
            }
            .fullScreenCover(item: $ringingBookingOffer) { ringing in
                StaffIncomingBookingRingingSheet(
                    offer: ringing.payload,
                    orderId: ringing.id,
                    onAccept: {
                        StaffCallRingtonePlayer.shared.stop()
                        ringingBookingOffer = nil
                        Task { await respondToOffer(orderId: ringing.id, accept: true) }
                    },
                    onDecline: {
                        StaffCallRingtonePlayer.shared.stop()
                        ringingBookingOffer = nil
                        Task { await respondToOffer(orderId: ringing.id, accept: false) }
                    },
                    onDismissLater: {
                        StaffCallRingtonePlayer.shared.stop()
                        dismissedOfferIds.insert(ringing.id)
                        ringingBookingOffer = nil
                    }
                )
                .onDisappear {
                    StaffCallRingtonePlayer.shared.stop()
                }
            }
            .onChange(of: pendingOffer == nil) { _, isNil in
                if isNil {
                    StaffCallRingtonePlayer.shared.stop()
                }
            }
            .onChange(of: ringingBookingOffer == nil) { _, isNil in
                if isNil {
                    StaffCallRingtonePlayer.shared.stop()
                }
            }
            .onChange(of: session.isOnline) { _, newVal in
                if isOnline != newVal {
                    isOnline = newVal
                }
            }
            .task {
                isOnline = session.isOnline
                await loadDashboard()
                await checkSystemAppVersion()
            }
            .task(id: session.isLoggedIn) {
                guard session.isLoggedIn else { return }
                // 60s `POST /staff/presence/heartbeat`
                while !Task.isCancelled {
                    if StaffApiClient.isAppInForeground {
                        _ = try? await StaffAPIClient.shared.post("staff/presence/heartbeat", body: [
                            "user_id": auth.user?.id ?? StaffSessionStore.shared.userId,
                            "status": isOnline ? "online" : "away",
                            "is_online": isOnline,
                            "is_clocked_in": isClockedIn,
                            "lat": StaffLocationTracker.shared.lastLatitude,
                            "lng": StaffLocationTracker.shared.lastLongitude,
                            "app_version": StaffConfig.versionName
                        ])
                    }
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                }
            }
        }
    }

    private func appVersionUpdateBanner(version: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.app.fill")
                .font(.title3)
                .foregroundStyle(.black)
                .frame(width: 38, height: 38)
                .background(StaffTheme.gold)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 2) {
                Text("Lipslay Staff v\(version) Available")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)
                Text(appUpdateMessage.isEmpty ? "Update now for the latest UAE Salon & Spa Console features." : appUpdateMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(StaffTheme.textMuted)
                    .lineLimit(2)
            }
            Spacer()
            if let storeUrl = URL(string: appUpdateStoreURL) {
                Link("Update", destination: storeUrl)
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(StaffTheme.gold)
                    .clipShape(Capsule())
            }
        }
        .padding(12)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.55), lineWidth: 1))
    }

    private var pendingReviewComplianceBanner: some View {
        NavigationLink(destination: StaffKYCDocsView()) {
            HStack(spacing: 12) {
                Image(systemName: "person.badge.shield.checkmark.fill")
                    .font(.title3)
                    .foregroundStyle(StaffTheme.amber)
                    .frame(width: 40, height: 40)
                    .background(StaffTheme.amber.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Account \(approvalBannerStatus.isEmpty ? "Under Compliance Review" : approvalBannerStatus)")
                        .font(.caption.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Upload your Emirates ID & Salon Permit so our UAE team can activate live dispatches.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(StaffTheme.amber)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.amber)
            }
            .padding(12)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.amber.opacity(0.5), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var powerPassAffiliateBanner: some View {
        HStack(spacing: 10) {
            NavigationLink(destination: StaffRewardsAffiliateView()) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.title3)
                        .foregroundStyle(.black)
                        .frame(width: 38, height: 38)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Power Pass (200%) & 25% Affiliate")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("1x–10x Reward Pool • Milestones & QR")
                            .font(.system(size: 10))
                            .foregroundStyle(StaffTheme.gold)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
            }
            .buttonStyle(.plain)

            Button {
                showAddBookingSheet = true
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "calendar.badge.plus")
                        .font(.subheadline.weight(.bold))
                    Text("+ Walk-In")
                        .font(.system(size: 10, weight: .heavy))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(StaffTheme.rose)
                .clipShape(RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
        }
    }

    private var crmAndGrowBannerRow: some View {
        HStack(spacing: 10) {
            NavigationLink(destination: StaffCrmView()) {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.rectangle.stack.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.cyan)
                        .frame(width: 34, height: 34)
                        .background(Color.cyan.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Partner CRM")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Blind-Proxy Leads")
                            .font(.system(size: 9.5))
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                .padding(11)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            NavigationLink(destination: StaffGrowHubView()) {
                HStack(spacing: 8) {
                    Image(systemName: "rocket.fill")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.rose)
                        .frame(width: 34, height: 34)
                        .background(StaffTheme.rose.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Grow Suite")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Boost & Broadcast")
                            .font(.system(size: 9.5))
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                .padding(11)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 1. Executive Header Card
    private var headerCard: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                StaffAvatarView(url: auth.user?.avatar, name: auth.user?.name ?? "Staff", size: 44)
                Circle()
                    .fill(isOnline ? StaffTheme.emerald : Color.gray)
                    .frame(width: 13, height: 13)
                    .overlay(Circle().stroke(StaffTheme.background, lineWidth: 2))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("SALON & SPA EXECUTIVE")
                    .font(.system(size: 9.5, weight: .heavy))
                    .tracking(0.9)
                    .foregroundStyle(StaffTheme.gold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                Text("\(greetingText), \(auth.user?.name.components(separatedBy: " ").first ?? "Specialist")")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.62)
                Text(auth.user?.designation ?? "Beauty Specialist")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Spacer(minLength: 4)

            Button {
                theme.toggle()
            } label: {
                Image(systemName: theme.isDark ? "sun.max.fill" : "moon.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(StaffTheme.ink)
                    .frame(width: 32, height: 32)
                    .background(StaffTheme.surfaceElevated)
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Toggle Theme")

            Button {
                showNotificationsSheet = true
            } label: {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "bell.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(StaffTheme.ink)
                        .frame(width: 32, height: 32)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Circle())
                    if unreadNotificationsCount > 0 {
                        Text("\(min(99, unreadNotificationsCount))")
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(StaffTheme.rose)
                            .clipShape(Capsule())
                            .offset(x: 3, y: -3)
                    }
                }
            }

            Button {
                Task { await toggleOnlineStatus() }
            } label: {
                HStack(spacing: 5) {
                    Circle()
                        .fill(isOnline ? StaffTheme.emerald : Color.gray)
                        .frame(width: 8, height: 8)
                    Text(isOnline ? "ONLINE" : "OFFLINE")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 8)
                .background(isOnline ? StaffTheme.emerald.opacity(0.22) : StaffTheme.surfaceElevated)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(isOnline ? StaffTheme.emerald : StaffTheme.border, lineWidth: 1)
                )
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(16)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(StaffTheme.border, lineWidth: 1))
    }

    // MARK: - 2. Shift Clock-In / Clock-Out Card
    private var shiftClockCard: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14)
                    .fill((isClockedIn ? StaffTheme.emerald : StaffTheme.gold).opacity(0.16))
                    .frame(width: 48, height: 48)
                Image(systemName: isClockedIn ? "clock.badge.checkmark.fill" : "clock.fill")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(isClockedIn ? StaffTheme.emerald : StaffTheme.gold)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(isClockedIn ? "On Shift • Active" : "Shift Attendance")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                    if isClockedIn {
                        Text("LIVE")
                            .font(.system(size: 9, weight: .heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(StaffTheme.emerald)
                            .clipShape(Capsule())
                    }
                }
                Text(isClockedIn
                     ? (shiftStartedAt.isEmpty ? "Clocked in for today's salon schedule" : "Started at \(shiftStartedAt) • Worked: \(shiftWorkedToday)")
                     : "Clock in when starting your shift • Today: \(shiftWorkedToday)")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                Task { await toggleShiftClock() }
            } label: {
                HStack(spacing: 6) {
                    if isTogglingShift {
                        ProgressView().tint(.white).scaleEffect(0.8)
                    } else {
                        Image(systemName: isClockedIn ? "stop.circle.fill" : "play.circle.fill")
                            .font(.subheadline.weight(.bold))
                    }
                    Text(isClockedIn ? "Clock Out" : "Clock In")
                        .font(.caption.weight(.heavy))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(isClockedIn ? Color.red.opacity(0.85) : StaffTheme.emerald)
                .clipShape(Capsule())
            }
            .disabled(isTogglingShift)
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(isClockedIn ? StaffTheme.emerald.opacity(0.5) : StaffTheme.border, lineWidth: 1)
        )
    }

    // MARK: - 3. Weekly Calendar Glance Bar
    private var weeklyCalendarGlance: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("7-Day Schedule Glance", systemImage: "calendar")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.textMuted)
                Spacer()
                Text(selectedDayOffset == 0 ? "Today" : "Selected Day")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(StaffTheme.gold)
            }

            HStack(spacing: 8) {
                ForEach(weekDays, id: \.offset) { day in
                    let isSelected = selectedDayOffset == day.offset
                    let hasJobs = todayJobs.contains {
                        $0.string("date").contains(day.dateISO) || (day.isToday && !todayJobs.isEmpty)
                    }
                    Button {
                        withAnimation(.spring(response: 0.25)) {
                            selectedDayOffset = day.offset
                        }
                    } label: {
                        VStack(spacing: 6) {
                            Text(day.dayShort)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(isSelected ? .white : StaffTheme.textMuted)
                            Text(day.dateNum)
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(isSelected ? .white : StaffTheme.ink)
                            Circle()
                                .fill(hasJobs ? (isSelected ? .white : StaffTheme.gold) : Color.clear)
                                .frame(width: 5, height: 5)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            isSelected
                            ? LinearGradient(colors: [StaffTheme.rose, StaffTheme.roseSoft], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(colors: [StaffTheme.surfaceElevated, StaffTheme.surfaceElevated], startPoint: .top, endPoint: .bottom)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(day.isToday && !isSelected ? StaffTheme.gold.opacity(0.6) : StaffTheme.border, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
    }

    // MARK: - 4. Pending Offer Banner
    private func pendingOfferBanner(_ offer: [String: Any]) -> some View {
        let oid = offer.int("id") > 0 ? offer.int("id") : offer.int("order_id")
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("NEW BOOKING DISPATCH", systemImage: "bell.badge.fill")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(StaffTheme.gold)
                Spacer()
                Button {
                    ringingBookingOffer = StaffRingingBookingOffer(id: oid, payload: offer)
                } label: {
                    Text("Full View • #\(oid)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }

            Text(offer.string("service_name", fallback: "Salon Home Service"))
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)

            HStack(spacing: 14) {
                Label(StaffAddressBuilder.resolveCustomerName(offer), systemImage: "person.fill")
                Label(StaffAddressBuilder.buildFullCustomerAddress(offer), systemImage: "mappin.and.ellipse")
                    .lineLimit(1)
                Spacer()
                Text("AED \(offer.string("total", fallback: offer.string("price", fallback: "0")))")
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.gold)
            }
            .font(.caption)
            .foregroundStyle(.white.opacity(0.9))

            HStack(spacing: 12) {
                Button {
                    Task { await respondToOffer(orderId: oid, accept: false) }
                } label: {
                    Text("Decline")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }

                Button {
                    Task { await respondToOffer(orderId: oid, accept: true) }
                } label: {
                    Text("Accept Booking")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .padding(16)
        .background(
            LinearGradient(
                colors: [StaffTheme.rose.opacity(0.9), Color(red: 0.45, green: 0.05, blue: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - 5. Financial Snapshot Card
    private var earningsHeroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("TOTAL EARNINGS")
                        .font(.caption2.weight(.heavy))
                        .tracking(1)
                        .foregroundStyle(StaffTheme.gold)
                    Text("AED \(totalRevenue)")
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        .foregroundStyle(StaffTheme.ink)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("WALLET BALANCE")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.textMuted)
                    Text("AED \(walletBalance)")
                        .font(.headline.weight(.heavy))
                        .foregroundStyle(StaffTheme.emerald)
                }
            }

            Divider().background(StaffTheme.border)

            HStack(spacing: 8) {
                statPill(title: "Today", value: "AED \(todayEarnings)", icon: "sparkles", color: StaffTheme.gold)
                statPill(title: "Completed", value: "\(completedJobsCount)", icon: "checkmark.seal.fill", color: StaffTheme.emerald)
                statPill(title: "Active", value: "\(pendingJobsCount)", icon: "clock.fill", color: StaffTheme.rose)
                statPill(title: "Rating", value: "\(ratingText) ★", icon: "star.fill", color: StaffTheme.amber)
            }
        }
        .padding(18)
        .background(
            LinearGradient(
                colors: [StaffTheme.surfaceElevated, StaffTheme.surface],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func statPill(title: String, value: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(color)
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            Text(value)
                .font(.caption.weight(.heavy))
                .foregroundStyle(StaffTheme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(StaffTheme.background.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 6. Quick Action Links Row
    private var quickActionBannerRow: some View {
        HStack(spacing: 12) {
            NavigationLink(destination: StaffServicesManageView()) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles")
                        .symbolVariant(.fill)
                        .font(.headline)
                        .foregroundStyle(StaffTheme.rose)
                        .frame(width: 38, height: 38)
                        .background(StaffTheme.rose.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("My Services")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Prices & Swatches")
                            .font(.system(size: 10))
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.textMuted)
                }
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            NavigationLink(destination: StaffWalletManageView()) {
                HStack(spacing: 10) {
                    Image(systemName: "creditcard.fill")
                        .font(.headline)
                        .foregroundStyle(StaffTheme.emerald)
                        .frame(width: 38, height: 38)
                        .background(StaffTheme.emerald.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Wallet & Payout")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffTheme.ink)
                        Text("3DS & 24h Escrow")
                            .font(.system(size: 10))
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.textMuted)
                }
                .padding(12)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
        }
    }

    private var displayedScheduleJobs: [[String: Any]] {
        guard selectedDayOffset > 0,
              let selectedDay = weekDays.first(where: { $0.offset == selectedDayOffset }) else {
            if selectedDayOffset < 0,
               let pastDay = weekDays.first(where: { $0.offset == selectedDayOffset }) {
                let iso = pastDay.dateISO
                return todayJobs.filter { job in
                    let d1 = job.string("date")
                    let d2 = job.string("booking_date", fallback: job.string("scheduled_date"))
                    return d1.hasPrefix(iso) || d1.contains(iso) || d2.hasPrefix(iso) || d2.contains(iso)
                }
            }
            return todayJobs
        }
        let iso = selectedDay.dateISO
        return todayJobs.filter { job in
            let d1 = job.string("date")
            let d2 = job.string("booking_date", fallback: job.string("scheduled_date"))
            return d1.hasPrefix(iso) || d1.contains(iso) || d2.hasPrefix(iso) || d2.contains(iso)
        }
    }

    // MARK: - 7. Today's Schedule
    private var todayScheduleSection: some View {
        let jobs = displayedScheduleJobs
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(selectedDayOffset == 0 ? "Today's Schedule" : "Selected Day Schedule")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Text("\(jobs.count) Bookings")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(StaffTheme.rose)
                Button {
                    onSwitchTab?(1)
                } label: {
                    Text("See All")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
            }

            if jobs.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.checkmark")
                        .font(.title2)
                        .foregroundStyle(StaffTheme.textMuted)
                    Text(selectedDayOffset == 0 ? "No bookings scheduled right now" : "No bookings on selected date")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Stay online and clocked in to receive instant salon dispatches.")
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(24)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.border, lineWidth: 1))
            } else {
                ForEach(Array(jobs.prefix(6).enumerated()), id: \.offset) { _, job in
                    let orderId = job.int("id") > 0 ? job.int("id") : job.int("order_id")
                    let clientName = StaffAddressBuilder.resolveCustomerName(job)
                    let fullAddress = StaffAddressBuilder.buildFullCustomerAddress(job)
                    let serviceName = job.string("service_name", fallback: job.dictArray("services").first?.string("name") ?? "Beauty Appointment")

                    VStack(spacing: 10) {
                        NavigationLink(destination: StaffJobCardView(orderId: orderId, initialJob: job)) {
                            HStack(spacing: 12) {
                                VStack(spacing: 2) {
                                    Text(job.string("time_slot", fallback: job.string("booking_time", fallback: "Today")))
                                        .font(.caption.weight(.heavy))
                                        .foregroundStyle(StaffTheme.gold)
                                    Text("#\(orderId)")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                .frame(width: 68)
                                .padding(.vertical, 10)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(serviceName)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                        .lineLimit(1)
                                    Text("\(clientName) • \(fullAddress)")
                                        .font(.caption)
                                        .foregroundStyle(StaffTheme.textMuted)
                                        .lineLimit(2)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text(job.string("status", fallback: "Active").uppercased())
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(StaffTheme.emerald)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(StaffTheme.emerald.opacity(0.15))
                                        .clipShape(Capsule())
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                            }
                        }
                        .buttonStyle(.plain)

                        HStack(spacing: 10) {
                            Button {
                                Task {
                                    let conv = await StaffChatResolution.resolveOrderConversation(
                                        orderId: orderId,
                                        fallbackTitle: clientName,
                                        fallbackPhone: ""
                                    )
                                    activeChatConversation = conv
                                }
                            } label: {
                                Label("Chat with \(clientName.components(separatedBy: " ").first ?? "Client")", systemImage: "bubble.left.and.bubble.right.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffTheme.rose)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(StaffTheme.rose.opacity(0.16))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }

                            NavigationLink(destination: StaffJobCardView(orderId: orderId, initialJob: job)) {
                                Label("Open Job Card", systemImage: "doc.text.magnifyingglass")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffTheme.gold)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 7)
                                    .background(StaffTheme.gold.opacity(0.14))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                }
            }
        }
    }

    // MARK: - 8. Recent Client Chats
    private var recentChatsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("Recent Client & Team Chats")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                if !recentChats.isEmpty {
                    Text("\(recentChats.count) Active")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.gold)
                }
                Button {
                    onSwitchTab?(2)
                } label: {
                    Text("See All")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
            }

            if recentChats.isEmpty {
                Text("No unread client messages right now.")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
            } else {
                ForEach(recentChats.prefix(4)) { conv in
                    NavigationLink(
                        destination: StaffChatThreadView(conversation: conv)
                    ) {
                        HStack(spacing: 12) {
                            StaffAvatarView(
                                url: conv.avatar,
                                name: conv.title,
                                size: 42
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(conv.title)
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(StaffTheme.ink)
                                    Spacer()
                                    Text(conv.time)
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                }
                                Text(conv.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(conv.unread > 0 ? StaffTheme.ink : StaffTheme.textMuted)
                                    .lineLimit(1)
                            }
                            if conv.unread > 0 {
                                Text("\(conv.unread)")
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(StaffTheme.rose)
                                    .clipShape(Capsule())
                            } else {
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                        }
                        .padding(12)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - API Calls

    private func checkSystemAppVersion() async {
        if let res = try? await StaffAPIClient.shared.get("system/app-version", query: [
            "platform": "ios",
            "app": "staff",
            "version": StaffConfig.versionName,
            "build": "\(StaffConfig.versionCode)"
        ]) {
            let d = res.dict("data") ?? res
            let latestBuild = d.int("latest_build", fallback: d.int("version_code"))
            let latestVer = d.string("latest_version", fallback: d.string("version_name"))
            let needsUpdate = d.bool("update_available") || d.bool("force_update") || (latestBuild > StaffConfig.versionCode)
            if needsUpdate && !latestVer.isEmpty && latestVer != StaffConfig.versionName {
                appUpdateVersion = latestVer
                appUpdateMessage = d.string("message", fallback: d.string("release_notes"))
                let store = d.string("store_url", fallback: d.string("ios_url"))
                if store.lowercased().hasPrefix("http") {
                    appUpdateStoreURL = store
                }
            }
        }
    }

    private func loadDashboard() async {
        isLoading = true
        defer { isLoading = false }
        let uid = auth.user?.id ?? 0

        // 1. Shift Status
        if let shiftRes = try? await StaffAPIClient.shared.get("staff/shift/status"),
           !shiftRes.bool("pending_approval") {
            let d = shiftRes.dict("data") ?? shiftRes.dict("shift") ?? shiftRes
            let statusStr = (d["status"] as? String)?.lowercased() ?? ""
            isClockedIn = d.bool("is_clocked_in") || d.bool("clocked_in") || statusStr == "active"
            UserDefaults.standard.set(isClockedIn, forKey: "staff_clocked_in")
            shiftStartedAt = d.string("started_at_human", fallback: d.string("clock_in_time", fallback: d.string("started_at")))
            shiftWorkedToday = d.string("worked_today", fallback: d.string("duration", fallback: isClockedIn ? "Active" : "0h 00m"))
        }

        // 2. Staff Profile, Approval Status & Revenue
        if let res = try? await StaffAPIClient.shared.get("staff/profile", query: ["user_id": "\(uid)"]) {
            if res.bool("pending_approval") {
                isPendingApproval = true
                approvalBannerStatus = "Pending Compliance Review"
            } else {
                let data = res.dict("data") ?? res.dict("staff") ?? res
                let st = data.string("approval_status", fallback: data.string("status")).lowercased()
                isPendingApproval = (st == "pending" || st == "under_review")
                approvalBannerStatus = st.replacingOccurrences(of: "_", with: " ").capitalized

                let serverEmail = data.string("email", fallback: res.string("email"))
                if !serverEmail.isEmpty && serverEmail != StaffSessionStore.shared.email {
                    StaffSessionStore.shared.email = serverEmail
                    UserDefaults.standard.set(serverEmail, forKey: "staff_email")
                    auth.bumpRevision()
                }
                if data["needs_personal_email"] != nil || res["needs_personal_email"] != nil {
                    needsPersonalEmailFlag = data.bool("needs_personal_email", fallback: res.bool("needs_personal_email"))
                }
                if data["email_verified"] != nil || res["email_verified"] != nil {
                    emailVerifiedFlag = data.bool("email_verified", fallback: res.bool("email_verified"))
                }

                let qSource = data.dict("queue_summary") ?? res.dict("queue_summary") ?? data
                if qSource["waiting_start"] != nil || res["waiting_start"] != nil {
                    queueWaitingStart = qSource.int("waiting_start", fallback: res.int("waiting_start"))
                }
                if qSource["waiting_customer"] != nil || res["waiting_customer"] != nil {
                    queueWaitingCustomer = qSource.int("waiting_customer", fallback: res.int("waiting_customer"))
                }
                if qSource["customer_revised"] != nil || res["customer_revised"] != nil {
                    queueCustomerRevised = qSource.int("customer_revised", fallback: res.int("customer_revised"))
                }

                totalRevenue = data.string("total_revenue", fallback: data.string("earnings", fallback: totalRevenue))
                todayEarnings = data.string("today_earnings", fallback: todayEarnings)
                walletBalance = data.string("wallet_balance", fallback: data.string("balance", fallback: walletBalance))
                completedJobsCount = data.int("completed_orders", fallback: data.int("completed_jobs"))
                pendingJobsCount = data.int("active_orders", fallback: data.int("pending_jobs"))
                ratingText = data.string("rating", fallback: "5.0")
                if data["is_online"] != nil {
                    let srvOnline = data.bool("is_online")
                    isOnline = srvOnline
                    StaffSessionStore.shared.isOnline = srvOnline
                }
            }
        }

        if let queueRes = try? await StaffAPIClient.shared.get("jobs/summary") {
            let qd = queueRes.dict("data") ?? queueRes
            queueWaitingStart = qd.int("waiting_start", fallback: queueWaitingStart)
            queueWaitingCustomer = qd.int("waiting_customer", fallback: queueWaitingCustomer)
            queueCustomerRevised = qd.int("customer_revised", fallback: queueCustomerRevised)
        }

        if let appRes = try? await StaffAPIClient.shared.get("staff/approval-status") {
            let st = appRes.string("status", fallback: appRes.dict("data")?.string("status") ?? "").lowercased()
            if appRes.bool("pending_approval") || st == "pending" || st == "under_review" {
                isPendingApproval = true
                approvalBannerStatus = st.isEmpty ? "Under Compliance Review" : st.replacingOccurrences(of: "_", with: " ").capitalized
            } else if st == "approved" || st == "active" {
                isPendingApproval = false
            }
        }

        // 3. Today's Jobs & Ringing Dispatch Sheet
        if let jobsRes = try? await StaffAPIClient.shared.get("staff/orders", query: ["user_id": "\(uid)"]) {
            let list = jobsRes.dictArray("orders").isEmpty ? jobsRes.dictArray("data") : jobsRes.dictArray("orders")
            todayJobs = list
            pendingOffer = list.first {
                let st = $0.string("status").lowercased()
                return st == "pending_acceptance" || st == "offered" || st == "assigned"
            }
        }

        if let offer = pendingOffer {
            let oid = offer.int("id") > 0 ? offer.int("id") : offer.int("order_id")
            if oid > 0 && !dismissedOfferIds.contains(oid) && ringingBookingOffer?.id != oid {
                ringingBookingOffer = StaffRingingBookingOffer(id: oid, payload: offer)
                StaffCallRingtonePlayer.shared.startRinging(incoming: true)
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            }
        } else {
            StaffCallRingtonePlayer.shared.stop()
        }

        // 4. Recent Chats
        var loadedChats: [StaffChatConversationItem] = []
        if let chatRes = try? await StaffAPIClient.shared.get("v1/chat/conversations") {
            let list = chatRes.dictArray("data").isEmpty ? chatRes.dictArray("conversations") : chatRes.dictArray("data")
            loadedChats.append(contentsOf: list.map { StaffChatConversationItem.parse($0) })
        }
        if loadedChats.isEmpty, let msgRes = try? await StaffAPIClient.shared.get("messenger/inbox") {
            let list = msgRes.dictArray("conversations").isEmpty ? msgRes.dictArray("data") : msgRes.dictArray("conversations")
            loadedChats.append(contentsOf: list.map { StaffChatConversationItem.parse($0) })
        }
        recentChats = loadedChats.filter {
            !StaffModerationStore.isConversationBlocked(
                id: $0.id,
                uuid: $0.uuid,
                convId: $0.conversationId,
                peerUserId: $0.peerUserId
            )
        }

        StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: isOnline || isClockedIn)
        StaffLocationTracker.shared.syncActiveOrders(todayJobs)

        // 5. Notifications Count
        if let notifRes = try? await StaffAPIClient.shared.get("v1/notifications") {
            let list = notifRes.dictArray("data").isEmpty ? notifRes.dictArray("notifications") : notifRes.dictArray("data")
            unreadNotificationsCount = list.filter { !$0.bool("is_read") && $0.string("read_at").isEmpty }.count
        }
    }

    // MARK: - Recovery Email + 6-Digit OTP Card

    private var recoveryEmailOtpCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "envelope.badge.shield.half.filled")
                    .font(.title3)
                    .foregroundStyle(.black)
                    .frame(width: 36, height: 36)
                    .background(StaffTheme.gold)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add Recovery Email")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("Secure your specialist account & password recovery with a 6-digit OTP.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)
                }
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        recoveryCardDismissed = true
                    }
                    Task {
                        _ = try? await StaffAPIClient.shared.post("staff/email/skip-otp", body: [:])
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.textMuted)
                }
            }

            HStack(spacing: 8) {
                TextField("your.name@gmail.com", text: $recoveryEmailDraft)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.caption)
                    .padding(10)
                    .background(StaffTheme.surfaceElevated)
                    .foregroundStyle(StaffTheme.ink)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                Button {
                    Task { await sendRecoveryEmailOtp() }
                } label: {
                    if isSendingRecoveryOtp {
                        ProgressView().tint(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    } else {
                        Text(recoveryOtpSent ? "Resend" : "Send OTP")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(StaffTheme.gold)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }
                .disabled(isSendingRecoveryOtp)
            }

            if recoveryOtpSent {
                HStack(spacing: 8) {
                    TextField("6-Digit OTP", text: $recoveryOtpDraft)
                        .keyboardType(.numberPad)
                        .font(.caption.monospacedDigit().weight(.bold))
                        .padding(10)
                        .background(StaffTheme.surfaceElevated)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .onChange(of: recoveryOtpDraft) { _, val in
                            let digits = String(val.filter(\.isNumber).prefix(6))
                            if digits != val { recoveryOtpDraft = digits }
                        }

                    Button {
                        Task { await verifyRecoveryEmailOtp() }
                    } label: {
                        if isVerifyingRecoveryOtp {
                            ProgressView().tint(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 9)
                                .background(StaffTheme.emerald)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        } else {
                            Text("Verify Code")
                                .font(.caption.weight(.heavy))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(StaffTheme.emerald)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    .disabled(isVerifyingRecoveryOtp || recoveryOtpDraft.count < 4)
                }
            }

            if let info = recoveryCardMessage {
                Text(info)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StaffTheme.emerald)
            }
            if let err = recoveryCardError {
                Text(err)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(StaffPalette.danger)
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
    }

    private func sendRecoveryEmailOtp() async {
        recoveryCardError = nil
        recoveryCardMessage = nil
        let clean = recoveryEmailDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard clean.contains("@"), clean.contains("."), !clean.hasSuffix(".local"), !clean.hasSuffix("@lipslay.ae") else {
            recoveryCardError = "Please enter a valid personal recovery email address."
            return
        }
        isSendingRecoveryOtp = true
        defer { isSendingRecoveryOtp = false }

        do {
            _ = try await StaffAPIClient.shared.post("staff/email/update-and-send-otp", body: ["email": clean])
            recoveryOtpSent = true
            recoveryCardMessage = "6-digit verification code sent to \(clean)."
        } catch {
            recoveryCardError = (error as? StaffApiError)?.message ?? "Could not send verification code."
        }
    }

    private func verifyRecoveryEmailOtp() async {
        recoveryCardError = nil
        recoveryCardMessage = nil
        let cleanEmail = recoveryEmailDraft.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanOtp = recoveryOtpDraft.filter(\.isNumber)
        guard cleanOtp.count == 6 else {
            recoveryCardError = "Please enter the 6-digit verification code."
            return
        }
        isVerifyingRecoveryOtp = true
        defer { isVerifyingRecoveryOtp = false }

        do {
            _ = try await StaffAPIClient.shared.post("staff/email/verify-otp", body: [
                "email": cleanEmail,
                "code": cleanOtp,
                "otp": cleanOtp
            ])
            StaffSessionStore.shared.email = cleanEmail
            UserDefaults.standard.set(cleanEmail, forKey: "staff_email")
            auth.bumpRevision()
            needsPersonalEmailFlag = false
            emailVerifiedFlag = true
            recoveryCardDismissed = true
            recoveryVerifiedBanner = "Recovery email verified (\(cleanEmail))."
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            recoveryCardError = (error as? StaffApiError)?.message ?? "Invalid or expired verification code."
        }
    }

    private func toggleOnlineStatus() async {
        onlineErrorBanner = nil
        let previous = isOnline
        let next = !previous
        isOnline = next
        StaffSessionStore.shared.isOnline = next
        StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: next || isClockedIn)
        do {
            _ = try await StaffAPIClient.shared.post("staff/online", body: [
                "is_online": next,
                "online": next ? 1 : 0
            ])
        } catch {
            isOnline = previous
            StaffSessionStore.shared.isOnline = previous
            StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: previous || isClockedIn)
            onlineErrorBanner = (error as? StaffApiError)?.message
                ?? "Could not update online status. Please check your internet connection and try again."
        }
    }

    /// Strict Shift Clock Toggle: `isClockedIn` ONLY mutates when backend API succeeds!
    private func toggleShiftClock() async {
        shiftErrorBanner = nil
        isTogglingShift = true
        defer { isTogglingShift = false }

        let targetState = !isClockedIn
        let endpoint = isClockedIn ? "staff/shift/clock-out" : "staff/shift/clock-in"
        do {
            let res = try await StaffAPIClient.shared.post(endpoint, body: ["user_id": auth.user?.id ?? 0])
            let d = res.dict("data") ?? res.dict("shift") ?? res
            isClockedIn = targetState
            UserDefaults.standard.set(targetState, forKey: "staff_clocked_in")
            if targetState {
                shiftStartedAt = d.string("started_at_human", fallback: "Just now")
                StaffLocationTracker.shared.requestPermissionsIfNeeded()
            } else {
                shiftWorkedToday = d.string("worked_today", fallback: shiftWorkedToday)
            }
            StaffLocationTracker.shared.setDutyStatus(isOnlineOrOnShift: isOnline || isClockedIn)
        } catch {
            shiftErrorBanner = (error as? StaffApiError)?.message
                ?? "Could not update shift attendance. Please check your internet connection and try again."
        }
    }

    /// Responds to Incoming Booking Offer via `POST /orderStatusUpdate` + `/staff/orders/{id}/accept|reject`.
    private func respondToOffer(orderId: Int, accept: Bool) async {
        offerErrorBanner = nil
        let uid = auth.user?.id ?? StaffSessionStore.shared.userId
        let statusValue = accept ? "Accepted" : "Rejected"
        let action = accept ? "accept" : "reject"

        var anySucceeded = false
        var lastError: Error?

        do {
            _ = try await StaffAPIClient.shared.post("orderStatusUpdate", body: [
                "order_id": orderId,
                "user_id": uid,
                "status": statusValue
            ])
            anySucceeded = true
        } catch {
            lastError = error
        }

        do {
            _ = try await StaffAPIClient.shared.post("staff/orders/\(orderId)/\(action)", body: [
                "order_id": orderId,
                "user_id": uid
            ])
            anySucceeded = true
        } catch {
            lastError = error
        }

        if anySucceeded {
            StaffCallRingtonePlayer.shared.stop()
            dismissedOfferIds.insert(orderId)
            ringingBookingOffer = nil
            pendingOffer = nil
            await loadDashboard()
        } else {
            offerErrorBanner = (lastError as? StaffApiError)?.message
                ?? "Could not \(accept ? "accept" : "decline") booking #\(orderId). Please check your connection and try again."
        }
    }
}

// MARK: - Live Queue Strip (`ProHubQueueStrip` Parity)

struct StaffProHubQueueStrip: View {
    let waitingStart: Int
    let waitingCustomer: Int
    let customerRevised: Int
    let onTapJobs: () -> Void

    var body: some View {
        Button(action: onTapJobs) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("LIVE JOB QUEUE", systemImage: "bolt.horizontal.circle.fill")
                        .font(.system(size: 10, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    Text("Open Jobs")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.textMuted)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if waitingStart > 0 {
                            queuePill(title: "Waiting to Start", count: waitingStart, icon: "clock.badge.exclamationmark.fill", tint: StaffTheme.amber)
                        }
                        if waitingCustomer > 0 {
                            queuePill(title: "Waiting for Client", count: waitingCustomer, icon: "person.crop.circle.badge.clock", tint: Color.cyan)
                        }
                        if customerRevised > 0 {
                            queuePill(title: "Client Revised", count: customerRevised, icon: "arrow.triangle.2.circlepath.circle.fill", tint: StaffTheme.rose)
                        }
                    }
                }
            }
            .padding(12)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.35), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func queuePill(title: String, count: Int, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            Text("\(title) • \(count)")
                .font(.caption2.weight(.heavy))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(tint.opacity(0.15))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(tint.opacity(0.45), lineWidth: 1))
    }
}

// MARK: - Full-Screen Incoming Booking Ringing Sheet (`Accept` / `Decline` via `orderStatusUpdate`)

struct StaffIncomingBookingRingingSheet: View {
    let offer: [String: Any]
    let orderId: Int
    let onAccept: () -> Void
    let onDecline: () -> Void
    let onDismissLater: () -> Void

    @State private var pulseScale: CGFloat = 1.0

    var body: some View {
        let serviceName = offer.string("service_name", fallback: offer.dictArray("services").first?.string("name") ?? "Luxury Salon Home Appointment")
        let clientName = StaffAddressBuilder.resolveCustomerName(offer)
        let address = StaffAddressBuilder.buildFullCustomerAddress(offer)
        let dateSlot = "\(offer.string("date", fallback: "Today")) • \(offer.string("time_slot", fallback: offer.string("booking_time", fallback: "Immediate Slot")))"
        let totalAed = offer.string("total", fallback: offer.string("grand_total", fallback: offer.string("price", fallback: "0")))

        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x0B0F19), Color(hex: 0x31102F), Color(hex: 0x111827)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 20) {
                HStack {
                    Text("LIVE BOOKING DISPATCH")
                        .font(.caption.weight(.black))
                        .tracking(1.2)
                        .foregroundStyle(StaffTheme.gold)
                    Spacer()
                    Button("Minimize", action: onDismissLater)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.14))
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)

                Spacer()

                ZStack {
                    Circle()
                        .stroke(StaffTheme.gold.opacity(0.35), lineWidth: 2)
                        .frame(width: 118, height: 118)
                        .scaleEffect(pulseScale)
                    Circle()
                        .fill(StaffTheme.rose)
                        .frame(width: 88, height: 88)
                        .overlay(
                            Image(systemName: "sparkles")
                                .font(.system(size: 36, weight: .bold))
                                .foregroundStyle(.white)
                        )
                }
                .onAppear {
                    withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                        pulseScale = 1.22
                    }
                }

                Text("Order #\(orderId)")
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(StaffTheme.gold)

                Text(serviceName)
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                VStack(alignment: .leading, spacing: 10) {
                    Label(clientName, systemImage: "person.crop.circle.fill")
                        .foregroundStyle(StaffTheme.ink)
                    Label(dateSlot, systemImage: "calendar.badge.clock")
                        .foregroundStyle(StaffTheme.gold)
                    Label(address, systemImage: "mappin.and.ellipse")
                        .foregroundStyle(StaffTheme.textMuted)
                        .lineLimit(3)
                    Divider().background(StaffTheme.border)
                    HStack {
                        Text("Booking Payout")
                            .foregroundStyle(StaffTheme.textMuted)
                        Spacer()
                        Text("AED \(totalAed)")
                            .font(.title3.weight(.black))
                            .foregroundStyle(StaffTheme.emerald)
                    }
                }
                .font(.subheadline)
                .padding(18)
                .background(StaffTheme.surface.opacity(0.92))
                .clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))
                .padding(.horizontal, 20)

                Spacer()

                HStack(spacing: 16) {
                    Button(action: onDecline) {
                        HStack(spacing: 6) {
                            Image(systemName: "xmark.circle.fill")
                            Text("Decline")
                                .fontWeight(.heavy)
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(StaffPalette.danger)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }

                    Button(action: onAccept) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.seal.fill")
                            Text("Accept Booking")
                                .fontWeight(.heavy)
                        }
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(StaffTheme.gold)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 34)
            }
        }
    }
}

// MARK: - Upgraded Notification Center (`All | Bookings | Chats | Calls`, `Today`/`Yesterday`, `Mark All Read`, Deep Links)

struct StaffNotificationsSheet: View {
    @Environment(StaffAuthStore.self) private var auth
    @Environment(\.dismiss) private var dismiss

    var onOpenOrder: ((Int) -> Void)? = nil
    var onOpenChat: ((StaffChatConversationItem) -> Void)? = nil

    @State private var selectedTab: String = "All"
    @State private var notifications: [[String: Any]] = []
    @State private var isLoading = true

    private let tabs = ["All", "Bookings", "Chats", "Calls"]

    private func category(for item: [String: Any]) -> String {
        let type = item.string("type", fallback: item.string("category")).lowercased()
        let title = item.string("title").lowercased()
        if type.contains("call") || title.contains("call") {
            return "Calls"
        }
        if type.contains("chat") || type.contains("message") || title.contains("message") || !item.string("conversation_uuid").isEmpty {
            return "Chats"
        }
        if type.contains("order") || type.contains("booking") || type.contains("job") || item.int("order_id") > 0 || title.contains("booking") || title.contains("order") {
            return "Bookings"
        }
        return "Bookings"
    }

    private func dateBucket(for item: [String: Any]) -> String {
        let raw = item.string("created_at_human", fallback: item.string("created_at")).lowercased()
        if raw.contains("just now") || raw.contains("min") || raw.contains("hour") || raw.contains("sec") || raw.contains("today") {
            return "Today"
        }
        if raw.contains("yesterday") || raw.contains("1 day") {
            return "Yesterday"
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let todayISO = df.string(from: Date())
        let yestISO = df.string(from: Date().addingTimeInterval(-86_400))
        if raw.hasPrefix(todayISO) { return "Today" }
        if raw.hasPrefix(yestISO) { return "Yesterday" }
        return "Earlier"
    }

    private var filteredNotifications: [[String: Any]] {
        if selectedTab == "All" { return notifications }
        return notifications.filter { category(for: $0) == selectedTab }
    }

    private var bucketedSections: [(bucket: String, items: [[String: Any]])] {
        let order = ["Today", "Yesterday", "Earlier"]
        return order.compactMap { b in
            let matching = filteredNotifications.filter { dateBucket(for: $0) == b }
            return matching.isEmpty ? nil : (b, matching)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(tabs, id: \.self) { tab in
                        let active = selectedTab == tab
                        Button {
                            selectedTab = tab
                        } label: {
                            Text(tab)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(active ? .white : StaffTheme.textMuted)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(active ? StaffTheme.rose : StaffTheme.surface)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                if isLoading {
                    Spacer()
                    ProgressView().tint(StaffTheme.rose)
                    Spacer()
                } else if bucketedSections.isEmpty {
                    Spacer()
                    VStack(spacing: 12) {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 42))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No \(selectedTab.lowercased()) alerts")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("Booking dispatches, client chats, and call alerts appear here.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                    Spacer()
                } else {
                    List {
                        ForEach(bucketedSections, id: \.bucket) { section in
                            Section {
                                ForEach(Array(section.items.enumerated()), id: \.offset) { _, n in
                                    notificationRow(n)
                                }
                            } header: {
                                Text(section.bucket.uppercased())
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(StaffTheme.gold)
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle("Notification Center")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !notifications.isEmpty {
                        Menu {
                            Button {
                                markAllNotificationsRead()
                            } label: {
                                Label("Mark All Read", systemImage: "checkmark.circle.fill")
                            }
                            Button(role: .destructive) {
                                clearAllNotifications()
                            } label: {
                                Label("Clear All", systemImage: "trash.fill")
                            }
                        } label: {
                            Text("Manage")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.gold)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                await loadNotifications()
            }
        }
    }

    private func notificationRow(_ n: [String: Any]) -> some View {
        let isUnread = !n.bool("is_read") && n.string("read_at").isEmpty
        let cat = category(for: n)
        let iconName: String = {
            switch cat {
            case "Calls": return "phone.badge.waveform.fill"
            case "Chats": return "bubble.left.and.bubble.right.fill"
            default: return "calendar.badge.clock"
            }
        }()

        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.caption.weight(.bold))
                .foregroundStyle(isUnread ? StaffTheme.gold : StaffTheme.textMuted)
                .frame(width: 30, height: 30)
                .background(StaffTheme.surfaceElevated)
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(n.string("title", fallback: "Lipslay Alert"))
                        .font(.subheadline.weight(isUnread ? .heavy : .semibold))
                        .foregroundStyle(StaffTheme.ink)
                    if isUnread {
                        Circle().fill(StaffTheme.rose).frame(width: 7, height: 7)
                    }
                    Spacer()
                    Text(n.string("created_at_human", fallback: n.string("created_at")))
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.gold)
                }
                Text(n.string("message", fallback: n.string("body")))
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
            }

            Button(role: .destructive) {
                deleteSingleNotification(item: n)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.rose)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .listRowBackground(StaffTheme.surface)
        .contentShape(Rectangle())
        .onTapGesture {
            handleDeepLinkTap(item: n)
        }
    }

    private func loadNotifications() async {
        isLoading = true
        let uid = auth.user?.id ?? 0
        if let res = try? await StaffAPIClient.shared.get("v1/notifications") {
            notifications = res.dictArray("data").isEmpty ? res.dictArray("notifications") : res.dictArray("data")
        }
        if notifications.isEmpty, let res = try? await StaffAPIClient.shared.get("notification", query: ["user_id": "\(uid)", "update": "1"]) {
            notifications = res.dictArray("notifications").isEmpty ? res.dictArray("data") : res.dictArray("notifications")
        }
        isLoading = false
    }

    private func handleDeepLinkTap(item: [String: Any]) {
        markNotificationRead(item: item)
        let dataObj = item.dict("data") ?? item
        let orderId = dataObj.int("order_id", fallback: dataObj.int("booking_id", fallback: item.int("order_id")))
        let convUuid = dataObj.string("conversation_uuid", fallback: item.string("conversation_uuid"))
        let convId = dataObj.int("conversation_id", fallback: item.int("conversation_id"))

        if !convUuid.isEmpty || convId > 0 {
            let conv = StaffChatConversationItem(
                id: convId > 0 ? "conv_\(convId)" : "uuid_\(convUuid)",
                conversationId: convId,
                uuid: convUuid.isEmpty ? "\(convId)" : convUuid,
                title: dataObj.string("sender_name", fallback: item.string("title", fallback: "Chat")),
                subtitle: item.string("message"),
                avatar: dataObj.string("sender_avatar"),
                time: "Now",
                unread: 0,
                isGroup: false,
                isBroadcast: false,
                isOnline: false,
                peerPhone: "",
                peerRole: "customer",
                bookingId: orderId,
                isPinned: false,
                isMuted: false,
                customTag: ""
            )
            onOpenChat?(conv)
        } else if orderId > 0 {
            onOpenOrder?(orderId)
        }
    }

    private func markNotificationRead(item: [String: Any]) {
        let nid = item.int("id")
        if let idx = notifications.firstIndex(where: { $0.int("id") == nid && nid > 0 }) {
            notifications[idx]["is_read"] = true
        }
        guard nid > 0 else { return }
        Task {
            _ = try? await StaffAPIClient.shared.post("v1/notifications/mark-read", body: [
                "id": nid,
                "notification_id": nid
            ])
        }
    }

    private func markAllNotificationsRead() {
        for idx in notifications.indices {
            notifications[idx]["is_read"] = true
        }
        Task {
            _ = try? await StaffAPIClient.shared.post("v1/notifications/mark-read", body: [
                "all": true,
                "mark_all": true
            ])
        }
    }

    private func deleteSingleNotification(item: [String: Any]) {
        let nid = item.int("id")
        if nid > 0 {
            notifications.removeAll { $0.int("id") == nid }
        }
        guard nid > 0 else { return }
        Task {
            _ = try? await StaffAPIClient.shared.delete("v1/notifications/\(nid)")
            _ = try? await StaffAPIClient.shared.post("v1/notifications/\(nid)/delete", body: [:])
        }
    }

    private func clearAllNotifications() {
        notifications.removeAll()
        Task {
            _ = try? await StaffAPIClient.shared.delete("v1/notifications")
            _ = try? await StaffAPIClient.shared.post("v1/notifications/clear", body: [:])
        }
    }
}
