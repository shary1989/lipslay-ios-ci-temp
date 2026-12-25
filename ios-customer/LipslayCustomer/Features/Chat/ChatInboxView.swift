import SwiftUI
import Combine
import Contacts
import PhotosUI
import Photos
import AVKit
import CoreImage.CIFilterBuiltins

/// Messenger inbox (1:1 parity with Android `:core-chat` LOCK-126 V2 + LOCK-147 Pillars 1–8 + LOCK-148:
///  - Unauthenticated Messages Bento Hub (`⚡ Quick Login`, `💍 Hamsafar Marriage & Matrimony` hero card,
///    3-column Catalog Studio category cards, consolidated `Lipslay Official Agency ✔️` card with 3 offer pills,
///    and `⚡ 1-Tap Instant Chat & Login` bottom sheet calling `POST /v1/auth/quick-chat-register`)
///  - 1-Row-Per-Peer Deduplication (`peerId`, normalized 9-digit phone, canonical support key)
///  - Strict Foreground-Only Presence (`isOnline` defaults to `false`) + 24h Status Ring Expiry & Viewed Grey Ring (`#94A3B8`)
///  - `Mark all as read` in 3-Dot `⋮` menu (`POST /v1/chat/conversations/mark-all-read`)
///  - Cleaned `*BOOKING CONFIRMED*` -> `📅 Booking Confirmed` preview snippets & suppressed `✓✓` on unread/missed calls
///  - 50% OFF Broadcast & Promotion Studio (`AED 24.50`, `AED 74.50`, `AED 249.50`) + Custom Wallet Recharge (`AED 10 – 50,000`) + In-App Checkout
///  - Create Group Range Selector (`From` .. `To`) + Contacts Referral Link (`https://lipslay.ae/r/{code}`)).
struct ChatInboxView: View {
    private enum ActiveInboxSheet: String, Identifiable {
        case quickChat
        case hamsafar
        case newChat
        case newGroup
        case newBroadcast
        case callHistory
        case postStatus
        case fullLogin
        case starredMessages
        case aiConcierge
        case contactsPrivacy
        case vaultPin
        case vaultList
        case contactsDisclosure

        var id: String { rawValue }
    }

    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var vaultStore = CustomerChatVaultStore.shared
    @ObservedObject private var theme = ThemeManager.shared
    @State private var conversations: [LipslayJSON] = []
    @State private var stories: [LipslayJSON] = []
    @State private var viewedStatusIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "viewed_status_ids") ?? [])
    @State private var platformSpecialists: [LipslayJSON] = []
    @State private var deviceSearchMatches: [LipslayJSON] = []
    @State private var liveCategories: [GuestBentoCategory] = GuestBentoCategory.defaults
    @State private var isLoading = false
    @State private var error: String?
    @State private var searchQuery = ""
    @FocusState private var isSearchFocused: Bool
    @State private var searchMode = "Local" // "Local" or "Specialists"
    @State private var selectedFilter = "All"

    @State private var activeInboxSheet: ActiveInboxSheet? = nil
    @State private var hamsafarInitialTab = 0
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToThread = false
    @State private var archivedIds: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "archived_conv_ids") ?? [])
    @State private var lightboxTarget: CustomerLightboxItem?
    @State private var activeStoryBundle: CustomerStoryUserBundle?
    @State private var showLipslayPackagesCategory = false
    @State private var showContactsSettingsAlert = false
    @State private var hasCheckedAutoContactsPrompt = false
    @State private var activeSponsorItem: BentoSponsorShowcaseItem? = nil
    @State private var vaultPinMode: CustomerChatVaultPinSheet.Mode = .unlock

    // LOCK-126 V2 + LOCK-147 Pillar 8: 1-Tap Instant Chat & Auto-Login Bottom Sheet State
    @State private var selectedOfferCode = "massage_99"
    @State private var selectedOfferLabel = "Home Massage Starting AED 99 + AED 30 Welcome Bonus"
    @State private var quickName = ""
    @State private var quickPhone = ""
    @State private var quickEmail = ""
    @State private var quickLoading = false
    @State private var quickError: String?

    private let api = AppEnvironment.shared.api
    private let filters = ["All", "Unread", "Pinned", "Bookings", "Direct", "Groups", "Broadcasts", "Archived", "🚫 Blocked"]

    private static let blockedTestNames: [String] = [
        "walk-in customer",
        "captain driver e2e",
        "mudasir e2e",
        "free caller nonbuyer",
        "lock113 sync customer",
        "customer 3",
        "test customer",
        "verification client"
    ]

    private func isAllowedForCustomerViewer(_ c: LipslayJSON) -> Bool {
        let peer = c.json("peer")
        let provider = c.json("provider")
        let providerStaff = provider.json("staff")
        let pid = peer.int("id") != 0 ? peer.int("id") : (c.int("peer_id") != 0 ? c.int("peer_id") : providerStaff.int("id"))
        if session.userId > 0 && pid == session.userId && !isGroupThread(c) {
            return false
        }
        let rawName = (!peer.string("name").isEmpty ? peer.string("name")
            : (!providerStaff.string("name").isEmpty ? providerStaff.string("name")
            : (!c.string("peer_name").isEmpty ? c.string("peer_name")
            : (!c.string("name").isEmpty ? c.string("name") : c.string("title"))))).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.blockedTestNames.contains(where: { rawName.contains($0) }) {
            return false
        }
        let lastMsg = (c.json("last_message").string("message").isEmpty ? c.string("last_message", default: c.string("preview")) : c.json("last_message").string("message")).lowercased()
        if lastMsg.contains("📲 whatsapp cta click") {
            return false
        }
        if rawName.hasPrefix("website guest #") && (lastMsg.isEmpty || lastMsg.contains("tap to start") || lastMsg.contains("tap to open")) {
            return false
        }
        return true
    }

    // LOCK-147 Pillar 3 + LOCK-151..159: Strict 1-Row-Per-Peer Deduplication & Viewer Filtering
    private var cleanConversations: [LipslayJSON] {
        var seenIds = Set<String>()
        var seenPeers = Set<String>()
        var result: [LipslayJSON] = []
        for c in conversations where isAllowedForCustomerViewer(c) {
            let cid = !c.string("id").isEmpty ? "id_\(c.string("id"))" : "u_\(c.string("uuid"))"
            if !cid.isEmpty && seenIds.contains(cid) { continue }
            if !cid.isEmpty { seenIds.insert(cid) }

            let isGroup = isGroupThread(c)
            let isBooking = isBookingThread(c)
            if !isGroup && !isBooking {
                let peer = c.json("peer")
                let provider = c.json("provider")
                let providerStaff = provider.json("staff")
                let rawName = (!peer.string("name").isEmpty ? peer.string("name")
                    : (!providerStaff.string("name").isEmpty ? providerStaff.string("name")
                    : (!c.string("peer_name").isEmpty ? c.string("peer_name")
                    : (!c.string("name").isEmpty ? c.string("name") : c.string("title"))))).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

                var peerKeys: [String] = []
                if rawName.contains("sheraz aslam") || rawName.contains("lipslay support") || rawName == "google" {
                    peerKeys.append("support:sheraz_aslam")
                } else if rawName.contains("lipslay official agency") {
                    peerKeys.append("support:lipslay_agency")
                }
                let pid = peer.int("id") != 0 ? peer.int("id") : (c.int("peer_id") != 0 ? c.int("peer_id") : providerStaff.int("id"))
                if pid > 0 { peerKeys.append("uid:\(pid)") }
                let rawPhone = (!peer.string("phone").isEmpty ? peer.string("phone") : c.string("peer_phone")).filter { $0.isNumber }
                if rawPhone.count >= 9 { peerKeys.append("ph:\(rawPhone.suffix(9))") }
                if !rawName.isEmpty && peerKeys.isEmpty { peerKeys.append("name:\(rawName)") }

                if peerKeys.contains(where: { seenPeers.contains($0) }) {
                    continue
                }
                for k in peerKeys { seenPeers.insert(k) }
            }
            result.append(c)
        }
        return result
    }

    static func isInternalSystemTag(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let prefixes = [
            "grp_uuid:", "grp_id:", "pinned_by_", "deleted_by_", "muted_by_",
            "cleared_by_", "cleared_at_", "archived_by_", "ops_desk_", "ops_dispatch"
        ]
        return prefixes.contains(where: { lower.hasPrefix($0) })
    }

    static func isGhostOrTestStoryAccount(_ item: LipslayJSON) -> Bool {
        let u = item.json("user")
        let name = [item.string("user_name"), u.string("name"), item.string("author_name")]
            .first(where: { !$0.isEmpty })?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let email = u.string("email", default: item.string("email")).lowercased()
        let badTokens = ["qa test", "reviewer test", "customer app (", "website guest", "ls_"]
        if name == "qa" || name == "test" || badTokens.contains(where: { name.contains($0) }) { return true }
        if email.contains("@device.lipslay") || email.contains("@chat.lipslay") { return true }
        return false
    }

    static func isCrmBulkContactName(_ raw: String) -> Bool {
        let u = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return u.hasPrefix("LS_") || u.hasPrefix("LS DXB") || u.hasPrefix("LS SHJ") || u.hasPrefix("LS AUH") || u.hasPrefix("LS AJM")
    }

    static func parseStoryDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let dt = isoFrac.date(from: trimmed) { return dt }
        let isoBasic = ISO8601DateFormatter()
        isoBasic.formatOptions = [.withInternetDateTime]
        if let dt = isoBasic.date(from: trimmed) { return dt }
        let sql = DateFormatter()
        sql.locale = Locale(identifier: "en_US_POSIX")
        sql.timeZone = TimeZone(secondsFromGMT: 0)
        sql.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return sql.date(from: String(trimmed.prefix(19)))
    }

    static func isStoryWithin24Hours(_ story: LipslayJSON, now: Date = Date()) -> Bool {
        let expiresRaw = story.string("expires_at")
        if !expiresRaw.isEmpty, let exp = parseStoryDate(expiresRaw) {
            return now <= exp
        }
        let createdRaw = story.string("created_at")
        if !createdRaw.isEmpty, let dt = parseStoryDate(createdRaw) {
            return now.timeIntervalSince(dt) <= 86_400
        }
        return true
    }

    // LOCK-147 Pillar 2: Filter out status items older than 24 hours & group into multi-item user bundles
    private var activeStories24h: [LipslayJSON] {
        let now = Date()
        return stories.filter { s in
            if Self.isGhostOrTestStoryAccount(s) { return false }
            return Self.isStoryWithin24Hours(s, now: now)
        }
    }

    private var groupedStoryBundles: [CustomerStoryUserBundle] {
        let now = Date()
        var order: [String] = []
        var map: [String: [LipslayJSON]] = [:]

        for s in activeStories24h {
            let userObj = s.json("user")
            let uid = s.int("user_id", default: userObj.int("id", default: 0))
            let uname = [
                s.string("user_name"),
                userObj.string("name"),
                s.string("author_name")
            ].first(where: { !$0.isEmpty }) ?? "Status"
            let key = uid > 0 ? "uid_\(uid)" : "name_\(uname.lowercased())"

            // If this JSON already contains nested `stories` / `items`, expand and 24h-filter them
            let nested = !s.jsonArray("stories").isEmpty ? s.jsonArray("stories") : s.jsonArray("items")
            if !nested.isEmpty {
                let enriched = nested.compactMap { child -> LipslayJSON? in
                    guard Self.isStoryWithin24Hours(child, now: now) else { return nil }
                    var dict = child.object ?? [:]
                    if dict["user_name"] == nil { dict["user_name"] = uname }
                    if dict["user_id"] == nil && uid > 0 { dict["user_id"] = uid }
                    if dict["avatar"] == nil {
                        dict["avatar"] = s.string("avatar", default: userObj.string("avatar"))
                    }
                    return LipslayJSON(dict)
                }
                guard !enriched.isEmpty else { continue }
                if map[key] == nil { order.append(key); map[key] = [] }
                map[key]?.append(contentsOf: enriched)
            } else {
                if map[key] == nil { order.append(key); map[key] = [] }
                map[key]?.append(s)
            }
        }

        return order.compactMap { key in
            guard let items = map[key], let first = items.first else { return nil }
            let userObj = first.json("user")
            let uname = [
                first.string("user_name"),
                userObj.string("name"),
                first.string("author_name")
            ].first(where: { !$0.isEmpty }) ?? "Status"
            let avatar = [
                first.string("avatar"),
                userObj.string("avatar"),
                first.string("media_url")
            ].first(where: { !$0.isEmpty }) ?? ""
            let peerId = first.int("user_id", default: userObj.int("id", default: 0))
            let convUuid = first.string("conversation_uuid")
            return CustomerStoryUserBundle(
                id: key,
                userId: peerId,
                userName: uname,
                avatar: avatar,
                conversationUuid: convUuid,
                items: items
            )
        }
    }

    private var totalUnread: Int {
        cleanConversations.filter { !isArchivedThread($0) }.reduce(0) { $0 + $1.int("unread_count") + $1.int("unread") }
    }

    private func conversationKey(_ c: LipslayJSON) -> String {
        !c.string("id").isEmpty ? c.string("id") : c.string("uuid")
    }

    private func isBookingThread(_ c: LipslayJSON) -> Bool {
        c.int("booking_id") > 0 || c.int("order_id") > 0 || c.json("booking").raw != nil || c.string("type").lowercased() == "booking"
    }

    private func isGroupThread(_ c: LipslayJSON) -> Bool {
        c.bool("is_group") || c.string("type").lowercased() == "group"
    }

    private func isBroadcastThread(_ c: LipslayJSON) -> Bool {
        c.bool("is_broadcast") || c.string("type").lowercased() == "broadcast"
    }

    private func isPinnedThread(_ c: LipslayJSON) -> Bool {
        let cid = conversationKey(c)
        return c.bool("is_pinned") || c.bool("pinned") || UserDefaults.standard.bool(forKey: "cust_chat_pin_\(cid)")
    }

    private func isArchivedThread(_ c: LipslayJSON) -> Bool {
        let cid = conversationKey(c)
        return c.bool("is_archived") || archivedIds.contains(cid)
    }

    private func isBlockedThread(_ c: LipslayJSON) -> Bool {
        c.bool("is_blocked") || c.json("peer").bool("is_blocked")
    }

    private func isVaultedThread(_ c: LipslayJSON) -> Bool {
        vaultStore.isVaulted(conversationKey(c))
    }

    private var vaultedConversations: [LipslayJSON] {
        cleanConversations.filter { isVaultedThread($0) }
    }

    private func filterCount(_ filter: String) -> Int {
        let visiblePool = cleanConversations.filter { !isVaultedThread($0) }
        switch filter {
        case "All": return visiblePool.filter { !isArchivedThread($0) && !isBlockedThread($0) }.count
        case "Unread": return visiblePool.filter { !isArchivedThread($0) && ($0.int("unread_count") + $0.int("unread")) > 0 }.count
        case "Bookings": return visiblePool.filter { !isArchivedThread($0) && isBookingThread($0) }.count
        case "Direct": return visiblePool.filter { !isArchivedThread($0) && !isGroupThread($0) && !isBookingThread($0) && !isBroadcastThread($0) }.count
        case "Groups": return visiblePool.filter { !isArchivedThread($0) && isGroupThread($0) }.count
        case "Broadcasts": return visiblePool.filter { !isArchivedThread($0) && isBroadcastThread($0) }.count
        case "Pinned": return visiblePool.filter { isPinnedThread($0) }.count
        case "Archived": return visiblePool.filter { isArchivedThread($0) }.count
        case "🚫 Blocked": return visiblePool.filter { isBlockedThread($0) }.count
        default: return 0
        }
    }

    private var filteredConversations: [LipslayJSON] {
        let filtered = cleanConversations.filter { c in
            guard !isVaultedThread(c) else { return false }
            let peer = c.json("peer")
            let name = !peer.string("name").isEmpty ? peer.string("name") : (c.string("name").isEmpty ? c.string("title") : c.string("name"))
            let msg = c.json("last_message").string("message").isEmpty
                ? (c.string("last_message").isEmpty ? c.string("preview") : c.string("last_message"))
                : c.json("last_message").string("message")
            let matchesSearch = searchQuery.isEmpty ||
                name.localizedCaseInsensitiveContains(searchQuery) ||
                msg.localizedCaseInsensitiveContains(searchQuery)
            guard matchesSearch else { return false }

            switch selectedFilter {
            case "Unread":
                return !isArchivedThread(c) && (c.int("unread_count") + c.int("unread")) > 0
            case "Bookings":
                return !isArchivedThread(c) && isBookingThread(c)
            case "Direct":
                return !isArchivedThread(c) && !isGroupThread(c) && !isBookingThread(c) && !isBroadcastThread(c)
            case "Groups":
                return !isArchivedThread(c) && isGroupThread(c)
            case "Broadcasts":
                return !isArchivedThread(c) && isBroadcastThread(c)
            case "Pinned":
                return isPinnedThread(c)
            case "Archived":
                return isArchivedThread(c)
            case "🚫 Blocked":
                return isBlockedThread(c)
            default:
                return !isArchivedThread(c) && !isBlockedThread(c)
            }
        }
        return filtered.enumerated().sorted { lhs, rhs in
            let lPin = isPinnedThread(lhs.element)
            let rPin = isPinnedThread(rhs.element)
            if lPin != rPin { return lPin && !rPin }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                headerBar

                if !session.isLoggedIn {
                    guestBentoHub
                } else {
                    authenticatedInboxContent
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationBarHidden(true)
            .navigationDestination(isPresented: $navigateToThread) {
                if let conv = openedConversation {
                    ChatThreadView(conversation: conv)
                }
            }
            .navigationDestination(isPresented: $showLipslayPackagesCategory) {
                CategoryServicesView(
                    category: HomeCategory(
                        id: "7315",
                        name: "Lipslay Packages",
                        slug: "ladies-packages",
                        image: "https://lipslay.ae/images/home-cats/ladies-packages.webp",
                        icon: "",
                        serviceCount: 18,
                        staffCount: 4,
                        comingSoon: false,
                        available: true
                    )
                )
            }
            .sheet(item: $activeInboxSheet) { sheet in
                inboxSheetContent(for: sheet)
            }
            .sheet(item: $lightboxTarget) { item in
                CustomerMediaLightboxSheet(mediaUrl: item.url, title: item.title)
            }
            .fullScreenCover(item: $activeStoryBundle) { bundle in
                CustomerStatusViewerSheet(
                    bundle: bundle,
                    viewedIds: $viewedStatusIds,
                    onSeenStoryId: { storyId in
                        markStorySeen(storyId)
                    },
                    onMessagePeer: { convUuid, peerId, peerName in
                        activeStoryBundle = nil
                        if !convUuid.isEmpty {
                            openedConversation = LipslayJSON(["id": convUuid, "uuid": convUuid, "name": peerName, "title": peerName])
                            navigateToThread = true
                        } else if peerId > 0 {
                            Task { await openDirectChatWithUser(userId: peerId, fallbackName: peerName) }
                        }
                    }
                )
            }
            .sheet(item: $activeSponsorItem) { sponsor in
                BentoSponsorDetailSheet(sponsor: sponsor)
            }
            .alert("Contacts Access Needed", isPresented: $showContactsSettingsAlert) {
                Button("Open iOS Settings") {
                    CustomerContactAutoObserver.openAppSettings()
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for Lipslay.")
            }
            .onChange(of: totalUnread) { _, count in
                RealtimeChatClient.shared.unreadInboxCount = session.isLoggedIn ? count : 0
            }
            .onReceive(RealtimeChatClient.shared.inboxMessageSubject) { _ in
                guard session.isLoggedIn, ApiClient.isAppInForeground else { return }
                Task { await load(silent: true) }
            }
            .onReceive(RealtimeChatClient.shared.conversationEventSubject) { _ in
                guard session.isLoggedIn, ApiClient.isAppInForeground else { return }
                Task { await load(silent: true) }
            }
            .onReceive(DeepLinks.chat.$tick) { _ in
                if let link = DeepLinks.chat.consume() {
                    if !link.chatUuid.isEmpty {
                        openedConversation = LipslayJSON([
                            "id": link.chatUuid,
                            "uuid": link.chatUuid,
                            "name": "Direct Chat",
                            "title": "Direct Chat"
                        ])
                        navigateToThread = true
                    }
                    Task { await load(silent: false) }
                }
            }
            .task {
                if let link = DeepLinks.chat.consume(), !link.chatUuid.isEmpty {
                    openedConversation = LipslayJSON([
                        "id": link.chatUuid,
                        "uuid": link.chatUuid,
                        "name": "Direct Chat",
                        "title": "Direct Chat"
                    ])
                    navigateToThread = true
                }
                await loadGuestCatalogIfNeeded()
                guard session.isLoggedIn else { return }
                RealtimeChatClient.shared.ensureConnected()
                await load(silent: false)
                // Foreground-gated safety sync only (no 3.5s background polling; Soketi WS pushes instantly)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    if Task.isCancelled { break }
                    if session.isLoggedIn && ApiClient.isAppInForeground {
                        await load(silent: true)
                    }
                }
            }
            .task(id: session.isLoggedIn) {
                guard session.isLoggedIn else {
                    hasCheckedAutoContactsPrompt = false
                    return
                }
                guard !hasCheckedAutoContactsPrompt else { return }
                hasCheckedAutoContactsPrompt = true
                let status = CNContactStore.authorizationStatus(for: .contacts)
                guard status == .notDetermined,
                      !CustomerContactSyncService.hasAffirmativeConsent,
                      !CustomerContactAutoObserver.isSoftDisclosureSnoozed else {
                    return
                }
                try? await Task.sleep(nanoseconds: 1_800_000_000)
                guard !Task.isCancelled, session.isLoggedIn else { return }
                let latestStatus = CNContactStore.authorizationStatus(for: .contacts)
                if latestStatus == .notDetermined
                    && !CustomerContactSyncService.hasAffirmativeConsent
                    && !CustomerContactAutoObserver.isSoftDisclosureSnoozed
                    && activeInboxSheet == nil {
                    activeInboxSheet = .contactsDisclosure
                }
            }
        }
    }

    // MARK: - Top Header Bar (Guest `⚡ Quick Login` vs Authenticated Actions + `Mark all as read`)

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Messages")
                    .font(.system(size: 25, weight: .bold))
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .layoutPriority(1)
                if session.isLoggedIn {
                    Text(totalUnread > 0 ? "\(totalUnread) unread chat\(totalUnread == 1 ? "" : "s")" : "Lipslay Secure Messenger")
                        .font(.labelSmall)
                        .foregroundColor(totalUnread > 0 ? Color(hex: 0x059669) : LipslayPalette.mute)
                        .lineLimit(1)
                        .minimumScaleFactor(0.80)
                } else {
                    Text("Salon, Spa & Hamsafar")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            Spacer(minLength: 4)

            if !session.isLoggedIn {
                HStack(spacing: 6) {
                    Button {
                        theme.toggle()
                    } label: {
                        Image(systemName: theme.isDark ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(LipslayPalette.ink)
                            .frame(width: 32, height: 32)
                            .background(LipslayPalette.surface2)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Toggle Theme")

                    NavigationLink {
                        HomeView(isPushed: true)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .bold))
                            Text("Discover")
                                .font(.system(size: 12, weight: .bold))
                                .lineLimit(1)
                        }
                        .foregroundColor(LipslayPalette.coral)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .background(LipslayPalette.surface2)
                        .clipShape(Capsule())
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    Button {
                        activeInboxSheet = .fullLogin
                    } label: {
                        Text("⚡ Quick Login")
                            .font(.system(size: 12, weight: .bold))
                            .lineLimit(1)
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(Color(hex: 0xE11D48))
                            .clipShape(Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            } else {
                HStack(spacing: 5) {
                    Button {
                        theme.toggle()
                    } label: {
                        Image(systemName: theme.isDark ? "sun.max.fill" : "moon.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(LipslayPalette.ink)
                            .frame(width: 32, height: 32)
                            .background(LipslayPalette.surface2)
                            .clipShape(Circle())
                    }
                    .accessibilityLabel("Toggle Theme")

                    Button {
                        activeInboxSheet = .aiConcierge
                    } label: {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color(hex: 0x7C3AED))
                            .frame(width: 32, height: 32)
                            .background(LipslayPalette.surface2)
                            .clipShape(Circle())
                    }

                    NavigationLink {
                        HomeView(isPushed: true)
                    } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(LipslayPalette.coral)
                            .frame(width: 32, height: 32)
                            .background(LipslayPalette.surface2)
                            .clipShape(Circle())
                    }
                    Button {
                        activeInboxSheet = .callHistory
                    } label: {
                        Image(systemName: "phone.arrow.up.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(LipslayPalette.navBlue)
                            .frame(width: 32, height: 32)
                            .background(LipslayPalette.surface2)
                            .clipShape(Circle())
                    }

                    Button {
                        activeInboxSheet = .newChat
                    } label: {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 34, height: 34)
                            .background(LipslayPalette.coral)
                            .clipShape(Circle())
                    }

                // 3-Dot (`⋮`) Overflow Menu (LOCK-147 Pillar 3: Mark all as read)
                Menu {
                    Button {
                        Task { await markAllConversationsRead() }
                    } label: {
                        Label(totalUnread > 0 ? "Mark all as read (\(totalUnread))" : "Mark all as read", systemImage: "checkmark.circle.fill")
                    }
                    Button {
                        activeInboxSheet = .newGroup
                    } label: {
                        Label("New Group", systemImage: "person.3.fill")
                    }
                    Button {
                        activeInboxSheet = .newBroadcast
                    } label: {
                        Label("New Broadcast", systemImage: "megaphone.fill")
                    }
                    Button {
                        activeInboxSheet = .newChat
                    } label: {
                        Label("Contacts", systemImage: "person.crop.circle.badge.plus")
                    }
                    Button {
                        activeInboxSheet = .contactsPrivacy
                    } label: {
                        Label("Contacts & Privacy", systemImage: "hand.raised.fill")
                    }
                    Button {
                        hamsafarInitialTab = 0
                        activeInboxSheet = .hamsafar
                    } label: {
                        Label("💍 Hamsafar Matrimony", systemImage: "heart.circle.fill")
                    }
                    Button {
                        activeInboxSheet = .callHistory
                    } label: {
                        Label("Call Logs", systemImage: "phone.arrow.up.right")
                    }
                    Button {
                        activeInboxSheet = .starredMessages
                    } label: {
                        Label("⭐ Starred Messages", systemImage: "star.fill")
                    }
                    Button {
                        selectedFilter = (selectedFilter == "Pinned") ? "All" : "Pinned"
                    } label: {
                        Label("Pinned Chats", systemImage: "pin.fill")
                    }
                    Divider()
                    Button {
                        activeInboxSheet = .contactsPrivacy
                    } label: {
                        Label("Chat & Privacy Settings", systemImage: "lock.shield")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .rotationEffect(.degrees(90))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(LipslayPalette.ink)
                        .frame(width: 34, height: 34)
                        .background(LipslayPalette.surface2)
                        .clipShape(Circle())
                }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private func inboxSheetContent(for sheet: ActiveInboxSheet) -> some View {
        switch sheet {
        case .quickChat:
            quickChatLoginSheet
        case .hamsafar:
            HamsafarView(initialTab: hamsafarInitialTab)
        case .newChat:
            CustomerContactsAndNewChatSheet { conv in
                openedConversation = conv
                navigateToThread = true
            }
        case .newGroup:
            CustomerNewGroupSheet(isBroadcast: false) { conv in
                Task { await load(silent: true) }
                openedConversation = conv
                navigateToThread = true
            }
        case .newBroadcast:
            CustomerNewGroupSheet(isBroadcast: true) { conv in
                Task { await load(silent: true) }
                openedConversation = conv
                navigateToThread = true
            }
        case .callHistory:
            CustomerCallHistorySheetView()
        case .postStatus:
            CustomerPostStatusSheet {
                Task { await load(silent: false) }
            }
        case .fullLogin:
            LoginView(vm: AppEnvironment.shared.auth) {
                activeInboxSheet = nil
            }
        case .starredMessages:
            StarredMessagesView { convUuid, title in
                activeInboxSheet = nil
                openedConversation = LipslayJSON(["id": convUuid, "uuid": convUuid, "name": title, "title": title])
                navigateToThread = true
            }
        case .aiConcierge:
            LipslayAiConciergeSheet()
        case .contactsPrivacy:
            CustomerContactsPrivacySettingsSheet()
        case .vaultPin:
            CustomerChatVaultPinSheet(initialMode: vaultPinMode) {
                activeInboxSheet = .vaultList
            }
        case .vaultList:
            CustomerChatVaultSheet(
                vaultedConversations: vaultedConversations,
                onOpenConversation: { conv in
                    openedConversation = conv
                    navigateToThread = true
                },
                onRemoveFromVault: { conv in
                    vaultStore.removeFromVault(conversationKey(conv))
                },
                onChangePinTap: {
                    vaultPinMode = .changePin
                    activeInboxSheet = .vaultPin
                }
            )
        case .contactsDisclosure:
            CustomerContactsDisclosureSheet(
                headline: "Find Friends & Earn Rewards",
                subtitle: "To easily message, call, and invite friends, family, and verified specialists on Lipslay, allow access to your contacts.",
                bullets: [
                    "Message & call friends and verified specialists you know",
                    "Book for family in 1 tap",
                    "Invite friends with your personal link & earn AED rewards"
                ],
                onAllow: {
                    activeInboxSheet = nil
                    Task {
                        let status = CNContactStore.authorizationStatus(for: .contacts)
                        if status == .denied || status == .restricted {
                            showContactsSettingsAlert = true
                            return
                        }
                        let granted = await CustomerContactSyncService.requestAccessAfterConsent()
                        if granted {
                            _ = await CustomerContactSyncService.syncDeviceContactsIfPermitted()
                            await load(silent: false)
                        } else {
                            let updated = CNContactStore.authorizationStatus(for: .contacts)
                            if updated == .denied || updated == .restricted {
                                showContactsSettingsAlert = true
                            }
                        }
                    }
                },
                onSkip: {
                    CustomerContactSyncService.snoozeDisclosure72h()
                    activeInboxSheet = nil
                }
            )
        }
    }

    // MARK: - Unauthenticated Messages Bento Hub (`LOCK-126 V2` + `LOCK-147 Pillar 8` + `LOCK-148`)

    private var guestBentoHub: some View {
        ScrollView {
            VStack(spacing: 12) {
                // 1st TOP BANNER: Hamsafar Matrimony Hero Card
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("💍 Hamsafar Matrimony")
                            .font(.system(size: 16, weight: .heavy))
                            .foregroundColor(.white)
                        Spacer()
                        Text("100% VERIFIED")
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundColor(Color(hex: 0x0F172A))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color(hex: 0xF59E0B))
                            .clipShape(Capsule())
                    }
                    Text("100% Verified Worldwide Profiles • Serious Rishta & Matrimony Matchmaking")
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.92))

                    HStack(spacing: 8) {
                        Button {
                            hamsafarInitialTab = 0
                            activeInboxSheet = .hamsafar
                        } label: {
                            Text("👀 Browse Profiles")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(Color(hex: 0x0F172A))
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(Color(hex: 0xF59E0B))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        Button {
                            hamsafarInitialTab = 5
                            activeInboxSheet = .hamsafar
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "plus.circle.fill")
                                Text("Create Profile")
                            }
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(Color.white.opacity(0.18))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .padding(14)
                .background(
                    LinearGradient(
                        colors: [Color(hex: 0x881337), Color(hex: 0x4C0519)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                // 2nd SECTION: 3-Cards-Per-Row Home Salon & Spa Categories Grid -> Routes to Experts Tab
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("✨ Explore Home Salon & Spa Categories")
                            .font(.system(size: 13.5, weight: .heavy))
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        Button {
                            DeepLinks.experts.stash(ExpertsDeepLink(query: "", categorySlug: ""))
                        } label: {
                            Text("View All Experts →")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(Color(hex: 0xE11D48))
                        }
                    }

                    LazyVGrid(columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ], spacing: 8) {
                        ForEach(liveCategories) { cat in
                            Button {
                                let titleLower = cat.title.lowercased()
                                let slugTrimmed = cat.slug.trimmingCharacters(in: .whitespacesAndNewlines)
                                if slugTrimmed.caseInsensitiveCompare("ladies-packages") == .orderedSame
                                    || slugTrimmed.caseInsensitiveCompare("combo-deals") == .orderedSame
                                    || titleLower.contains("lipslay packages")
                                {
                                    showLipslayPackagesCategory = true
                                } else {
                                    let resolvedGender: String
                                    if titleLower.contains("women") || titleLower.contains("ladies") || titleLower.contains("bridal") {
                                        resolvedGender = "female"
                                    } else if titleLower.contains("men's") || titleLower.contains("men’s") || titleLower.contains("mens") || titleLower.contains("gents") || titleLower.contains("barber") {
                                        resolvedGender = "male"
                                    } else {
                                        resolvedGender = ""
                                    }
                                    DeepLinks.experts.stash(
                                        ExpertsDeepLink(
                                            query: slugTrimmed.isEmpty ? cat.title : "",
                                            categorySlug: slugTrimmed,
                                            forGender: resolvedGender
                                        )
                                    )
                                }
                            } label: {
                                ZStack(alignment: .bottomLeading) {
                                    LipslayAsyncImage(path: cat.imageUrl)
                                        .frame(height: 78)
                                        .frame(maxWidth: .infinity)
                                        .clipped()
                                    LinearGradient(
                                        colors: [.clear, Color.black.opacity(0.35), Color.black.opacity(0.84)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(cat.title)
                                            .font(.system(size: 11, weight: .heavy))
                                            .foregroundColor(.white)
                                            .lineLimit(2)
                                        Text(cat.subtitle)
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundColor(Color(hex: 0xFDE047))
                                            .lineLimit(1)
                                    }
                                    .padding(7)
                                }
                                .frame(height: 78)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // 3rd SECTION: 1 Consolidated Lipslay Official Agency Card with 3 Quick-Offer Pills (Zero Hardcoded Green Dots + Dark-Mode Adaptive)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        LipslayAsyncImage(path: "https://lipslay.ae/images/home-cats/agency-lipslay.webp")
                            .frame(width: 44, height: 44)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(LipslayPalette.border, lineWidth: 1))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text("Lipslay Official Agency")
                                    .font(.system(size: 14, weight: .heavy))
                                    .foregroundColor(LipslayPalette.ink)
                                    .lineLimit(1)
                                Image(systemName: "checkmark.seal.fill")
                                    .font(.system(size: 13))
                                    .foregroundColor(LipslayPalette.luxeGold)
                            }
                            Text("All 7 UAE Emirates · Verified Lipslay Salon & Spa Specialists")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(LipslayPalette.mute)
                                .lineLimit(1)
                        }
                        Spacer()
                    }

                    Text("Tap an offer below for 1-Tap Instant Chat & Home Booking:")
                        .font(.system(size: 11.5))
                        .foregroundColor(LipslayPalette.mute)

                    HStack(spacing: 6) {
                        guestOfferButton("💆‍♀️ AED 99 Massage", bg: Color(hex: 0xE11D48), fg: .white) {
                            selectedOfferCode = "massage_99"
                            selectedOfferLabel = "Home Massage Starting AED 99 + AED 30 Welcome Bonus"
                            activeInboxSheet = .quickChat
                        }
                        guestOfferButton(
                            "💅 AED 139 Combo",
                            bg: Color.adaptive(light: Color(hex: 0xFFF1F2), dark: Color(hex: 0x3B0A1E)),
                            fg: Color.adaptive(light: Color(hex: 0xE11D48), dark: Color(hex: 0xFDA4AF))
                        ) {
                            selectedOfferCode = "combo_139"
                            selectedOfferLabel = "5-in-1 Ladies Home Salon Mega Combo (AED 139)"
                            activeInboxSheet = .quickChat
                        }
                        guestOfferButton(
                            "💬 Live Chat / Book",
                            bg: Color.adaptive(light: Color(hex: 0xECFDF5), dark: Color(hex: 0x064E3B)),
                            fg: Color.adaptive(light: Color(hex: 0x047857), dark: Color(hex: 0x6EE7B7))
                        ) {
                            selectedOfferCode = "ask_staff"
                            selectedOfferLabel = "Direct Booking Chat with Lipslay Agency & Staff"
                            activeInboxSheet = .quickChat
                        }
                    }
                }
                .padding(12)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(LipslayPalette.border, lineWidth: 1)
                )

                // Quick Navigation Hub to Services, UAE Zones, Mall & Custom Tasks
                HStack(spacing: 8) {
                    NavigationLink {
                        HomeView(isPushed: true)
                    } label: {
                        Label("Explore All Services & UAE Zones", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(LipslayGradients.coralCta)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)

                    NavigationLink {
                        ShopView(isPushed: true)
                    } label: {
                        Label("Beauty Shop", systemImage: "bag.fill")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(LipslayPalette.ink)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .background(LipslayPalette.surface2)
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(LipslayPalette.border, lineWidth: 1))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }

                // Official Strategic Partners & Sponsors (populated only by live API data)
                if !BentoSponsorShowcaseItem.officialSponsors.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("🏆 Official Strategic Partners & Sponsors")
                                .font(.system(size: 13, weight: .heavy))
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            Text("All 7 UAE Emirates")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(LipslayPalette.coral)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(BentoSponsorShowcaseItem.officialSponsors) { sponsor in
                                    Button {
                                        activeSponsorItem = sponsor
                                    } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 6) {
                                                Circle()
                                                    .fill(LipslayGradients.luxeGold)
                                                    .frame(width: 28, height: 28)
                                                    .overlay(
                                                        Text(sponsor.initials)
                                                            .font(.system(size: 11, weight: .heavy))
                                                            .foregroundColor(.black)
                                                    )
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(sponsor.name)
                                                        .font(.system(size: 12, weight: .bold))
                                                        .foregroundColor(LipslayPalette.ink)
                                                        .lineLimit(1)
                                                    Text(sponsor.roleBadge)
                                                        .font(.system(size: 9.5, weight: .semibold))
                                                        .foregroundColor(LipslayPalette.luxeGold)
                                                        .lineLimit(1)
                                                }
                                            }
                                            Text(sponsor.tagline)
                                                .font(.system(size: 10.5))
                                                .foregroundColor(LipslayPalette.mute)
                                                .lineLimit(2)
                                        }
                                        .padding(10)
                                        .frame(width: 205, alignment: .leading)
                                        .background(LipslayPalette.surface2)
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(LipslayPalette.border, lineWidth: 1))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                // 4th SECTION: Compact Existing Member Sign-In Row
                HStack {
                    Text("Sign in with Email, Google, Apple or OTP")
                        .font(.system(size: 12))
                        .foregroundColor(LipslayPalette.mute)
                    Spacer()
                    Button {
                        activeInboxSheet = .fullLogin
                    } label: {
                        Text("Log In →")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(Color(hex: 0xE11D48))
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    private func guestOfferButton(_ title: String, bg: Color, fg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 1-Tap Instant Chat & Auto-Login Bottom Sheet (`POST /v1/auth/quick-chat-register`)

    private var quickChatLoginSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("⚡ 1-Tap Instant Chat & Login")
                    .font(.system(size: 18, weight: .heavy))
                    .foregroundColor(LipslayPalette.ink)
                Text("Email auto-picked in background • Complete full profile later")
                    .font(.system(size: 12))
                    .foregroundColor(LipslayPalette.mute)

                Text("🏷️ \(selectedOfferLabel)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Color.adaptive(light: Color(hex: 0xBE123C), dark: Color(hex: 0xFDA4AF)))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.adaptive(light: Color(hex: 0xFFF1F2), dark: Color(hex: 0x3B0A1E)))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                TextField("Your Name (e.g. Ayesha / Ali)", text: $quickName)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 8) {
                    Text("🇦🇪 +971")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(LipslayPalette.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    TextField("5X XXX XXXX (UAE Mobile Number)", text: $quickPhone)
                        .keyboardType(.phonePad)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                if let err = quickError {
                    Text(err)
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.danger)
                }

                Button {
                    Task { await submitQuickChatRegister() }
                } label: {
                    HStack {
                        if quickLoading {
                            ProgressView().tint(.white)
                        } else {
                            Text("🚀 Start Chat & Book Now (AED 99)")
                                .font(.system(size: 14, weight: .heavy))
                                .foregroundColor(.white)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Color(hex: 0xE11D48))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .disabled(quickLoading)

                Spacer()
            }
            .padding(20)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { activeInboxSheet = nil }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func submitQuickChatRegister() async {
        let digits = quickPhone.filter { $0.isNumber }
        guard digits.count >= 7 else {
            quickError = "Please enter your valid UAE mobile number."
            return
        }
        quickLoading = true
        quickError = nil
        let cleanTail = String(digits.suffix(9))
        let fullPhone = "+971\(cleanTail)"
        let autoEmail = quickEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "uae.\(cleanTail)@lipslay.ae"
            : quickEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = quickName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Guest \(cleanTail.suffix(4))"
            : quickName.trimmingCharacters(in: .whitespacesAndNewlines)

        do {
            let resp = try await api.post("/v1/auth/quick-chat-register", [
                "name": finalName,
                "phone": fullPhone,
                "email": autoEmail,
                "offer": selectedOfferCode
            ])
            let tok = resp.string("token").isEmpty ? resp.json("data").string("token") : resp.string("token")
            let userObj = resp.json("user").raw != nil ? resp.json("user") : resp.json("data").json("user")
            if !tok.isEmpty {
                session.save(
                    token: tok,
                    userId: userObj.int("id"),
                    name: userObj.string("name", default: finalName),
                    email: userObj.string("email", default: autoEmail),
                    phone: userObj.string("phone", default: fullPhone),
                    avatar: userObj.string("avatar"),
                    role: "Customer"
                )
                let convId = resp.int("conversation_id", default: resp.json("data").int("conversation_id"))
                activeInboxSheet = nil
                quickLoading = false
                await load(silent: false)
                if convId > 0 {
                    openedConversation = LipslayJSON([
                        "id": convId,
                        "uuid": "\(convId)",
                        "name": "Lipslay Official Agency",
                        "title": "Lipslay Official Agency"
                    ])
                    navigateToThread = true
                }
            } else {
                quickLoading = false
                quickError = resp.string("message", default: "Could not start instant chat. Please try again.")
            }
        } catch {
            quickLoading = false
            quickError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - Authenticated Inbox Content

    private var authenticatedInboxContent: some View {
        let collapseHeaderForSearch = isSearchFocused || !searchQuery.isEmpty
        return VStack(spacing: 0) {
            // Stories / 24h Status Carousel (collapsed when searching / IME open — v1.4.94 parity)
            if !collapseHeaderForSearch {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    Button {
                        activeInboxSheet = .postStatus
                    } label: {
                        VStack(spacing: 4) {
                            ZStack(alignment: .bottomTrailing) {
                                LipslayAsyncImage(path: session.avatar)
                                    .frame(width: 50, height: 50)
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(LipslayPalette.coral, lineWidth: 2))
                                Image(systemName: "plus.circle.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.coral)
                                    .background(Circle().fill(LipslayPalette.pageBg))
                            }
                            Text("My Status")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(LipslayPalette.ink)
                        }
                    }
                    .buttonStyle(.plain)

                    ForEach(groupedStoryBundles) { bundle in
                        let seenFlags = bundle.items.map { item -> Bool in
                            let sid = CustomerStoryUserBundle.storyIdentifier(for: item)
                            return item.bool("is_seen", default: item.bool("seen", default: false)) || viewedStatusIds.contains(sid)
                        }
                        let allViewed = !seenFlags.contains(false)
                        Button {
                            activeStoryBundle = bundle
                        } label: {
                            VStack(spacing: 4) {
                                ZStack {
                                    LipslayAsyncImage(path: bundle.avatar)
                                        .frame(width: 48, height: 48)
                                        .clipShape(Circle())
                                    StorySegmentedRing(seenFlags: seenFlags)
                                        .frame(width: 54, height: 54)
                                }
                                Text(bundle.userName)
                                    .font(.system(size: 10, weight: allViewed ? .regular : .semibold))
                                    .foregroundColor(allViewed ? LipslayPalette.mute : LipslayPalette.ink)
                                    .lineLimit(1)
                                    .frame(width: 58)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            }

            // AI Prompt Pill Bar ("Ask Lipslay AI or search services...")
            if !collapseHeaderForSearch {
            ChatInboxAiPromptBarView { prompt in
                LipslayAiConciergeSheet.stashInitialPrompt(prompt)
                activeInboxSheet = .aiConcierge
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            }

            // Compact 40pt Pill Search Bar + Local/Specialists Toggle (LOCK-141/142)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                    TextField(
                        searchMode == "Local" ? "Search chats, contacts, numbers…" : "Search Verified Beauty Specialists…",
                        text: $searchQuery
                    )
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                    .focused($isSearchFocused)
                    .onChange(of: searchQuery) { _, q in
                        if searchMode == "Specialists" && q.count >= 2 {
                            Task { await searchSpecialists(query: q) }
                        } else if searchMode == "Local" {
                            Task { await searchDeviceContactsAndMatch(query: q) }
                        }
                    }
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                            deviceSearchMatches = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(LipslayPalette.surface2)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))

                Button {
                    searchMode = (searchMode == "Local") ? "Specialists" : "Local"
                    if searchMode == "Specialists" && !searchQuery.isEmpty {
                        Task { await searchSpecialists(query: searchQuery) }
                    }
                } label: {
                    Text(searchMode == "Local" ? "All Pros" : "Inbox")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(searchMode == "Specialists" ? .white : LipslayPalette.coral)
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .background(searchMode == "Specialists" ? LipslayPalette.coral : LipslayPalette.surface2)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(LipslayPalette.coral.opacity(0.45), lineWidth: 1))
                }
            }
            .padding(.horizontal, 16)

            // Mutually Exclusive Filter Pills with Deduplicated Counts (LOCK-142 + LOCK-143)
            if !collapseHeaderForSearch {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(filters, id: \.self) { f in
                        let active = selectedFilter == f
                        let count = filterCount(f)
                        Button {
                            selectedFilter = f
                        } label: {
                            HStack(spacing: 4) {
                                Text(f)
                                    .font(.labelMedium)
                                if count > 0 {
                                    Text("\(count)")
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(active ? Color.white.opacity(0.22) : LipslayPalette.pageBg)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                            .foregroundColor(active ? .white : LipslayPalette.ink)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    // PIN-Locked Chat Vault Filter Chip
                    Button {
                        openChatVault()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: vaultStore.isUnlocked ? "lock.open.fill" : "lock.fill")
                                .font(.system(size: 10, weight: .bold))
                            Text("Chat Vault")
                                .font(.labelMedium)
                            if !vaultedConversations.isEmpty {
                                Text("\(vaultedConversations.count)")
                                    .font(.system(size: 10, weight: .bold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(LipslayPalette.pageBg)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(vaultStore.isUnlocked ? LipslayPalette.coral.opacity(0.16) : LipslayPalette.surface2)
                        .foregroundColor(vaultStore.isUnlocked ? LipslayPalette.coral : LipslayPalette.ink)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    // PIN-Locked Chat Vault Row
                    if selectedFilter == "All" && (searchMode != "Specialists" || searchQuery.isEmpty) {
                        Button {
                            openChatVault()
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(LipslayGradients.heroNavy)
                                        .frame(width: 46, height: 46)
                                    Image(systemName: vaultStore.isUnlocked ? "lock.open.fill" : "lock.shield.fill")
                                        .font(.system(size: 18, weight: .bold))
                                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Chat Vault")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundColor(LipslayPalette.ink)
                                    Text(vaultedConversations.isEmpty
                                         ? "PIN & \(BiometricService.shared.biometricLabel) protected hidden chats"
                                         : "\(vaultedConversations.count) hidden chat\(vaultedConversations.count == 1 ? "" : "s") • Tap to unlock")
                                        .font(.labelSmall)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                Spacer()
                                Text(vaultStore.isUnlocked ? "UNLOCKED" : "LOCKED")
                                    .font(.system(size: 9.5, weight: .heavy))
                                    .foregroundColor(vaultStore.isUnlocked ? LipslayPalette.emerald : LipslayPalette.coral)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background((vaultStore.isUnlocked ? LipslayPalette.emerald : LipslayPalette.coral).opacity(0.14))
                                    .clipShape(Capsule())
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 78)
                    }

                    // Pinned #1 Lipslay AI Concierge Row at the top of the All inbox list
                    if selectedFilter == "All" && (searchMode != "Specialists" || searchQuery.isEmpty) {
                        Button {
                            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                LipslayAiConciergeSheet.stashInitialPrompt(searchQuery)
                            }
                            activeInboxSheet = .aiConcierge
                        } label: {
                            PinnedAiConciergeInboxCard()
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 78)
                    }

                    if searchMode == "Local" && !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !deviceSearchMatches.isEmpty {
                        ForEach(Array(deviceSearchMatches.enumerated()), id: \.offset) { _, match in
                            deviceSearchMatchRow(match)
                            Divider().padding(.leading, 78)
                        }
                    }

                    if searchMode == "Specialists" && !searchQuery.isEmpty {
                        ForEach(Array(platformSpecialists.enumerated()), id: \.offset) { _, sp in
                            let uid = sp.int("id") != 0 ? sp.int("id") : sp.int("user_id")
                            let name = sp.string("name", default: "Beauty Specialist")
                            let role = sp.string("designation", default: sp.string("sub_title", default: "Verified Specialist"))
                            let img = sp.string("avatar").isEmpty ? sp.string("image") : sp.string("avatar")
                            Button {
                                Task { await openDirectChatWithUser(userId: uid, fallbackName: name) }
                            } label: {
                                HStack(spacing: 12) {
                                    LipslayAsyncImage(path: img)
                                        .frame(width: 50, height: 50)
                                        .clipShape(Circle())
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(name)
                                            .font(.system(size: 15.5, weight: .semibold))
                                            .foregroundColor(LipslayPalette.ink)
                                        Text(role)
                                            .font(.labelSmall)
                                            .foregroundColor(LipslayPalette.coral)
                                    }
                                    Spacer()
                                    Text("Chat")
                                        .font(.labelMedium)
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(LipslayPalette.coral)
                                        .clipShape(Capsule())
                                }
                                .padding(.horizontal, 16)
                                .frame(height: 68)
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 78)
                        }
                    } else if isLoading && cleanConversations.isEmpty {
                        ProgressView().padding(.top, 48)
                    } else if filteredConversations.isEmpty {
                        if selectedFilter != "All" {
                            LipslayEmptyState(
                                icon: "bubble.left.and.bubble.right",
                                title: "No conversations in \(selectedFilter)",
                                subtitle: error ?? "Start a chat with any beauty specialist or Lipslay concierge."
                            )
                            .padding(.top, 24)
                        }
                    } else {
                        ForEach(filteredConversations, id: \.stableInboxRowId) { c in
                            NavigationLink {
                                ChatThreadView(conversation: c)
                            } label: {
                                ConversationRow(
                                    item: c,
                                    isPinned: isPinnedThread(c),
                                    onAvatarTap: { avatarUrl, title in
                                        guard !avatarUrl.isEmpty else { return }
                                        lightboxTarget = CustomerLightboxItem(url: avatarUrl, title: title)
                                    }
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    toggleVaultConversation(c)
                                } label: {
                                    Label(isVaultedThread(c) ? "Remove from Vault" : "Move to Vault", systemImage: isVaultedThread(c) ? "lock.open" : "lock.shield")
                                }
                                Button {
                                    togglePinConversation(c)
                                } label: {
                                    Label(isPinnedThread(c) ? "Unpin Chat" : "Pin Chat", systemImage: "pin")
                                }
                                Button {
                                    toggleArchiveConversation(c)
                                } label: {
                                    Label(isArchivedThread(c) ? "📤 Unarchive Chat" : "📥 Archive Chat", systemImage: "archivebox")
                                }
                                Button(role: .destructive) {
                                    Task { await clearConversationMessages(c) }
                                } label: {
                                    Label("Clear Chat", systemImage: "eraser")
                                }
                                Button(role: .destructive) {
                                    Task { await deleteConversation(c) }
                                } label: {
                                    Label("Delete Chat", systemImage: "trash")
                                }
                            }
                            Divider().padding(.leading, 78)
                        }
                    }

                    // Discreet LOCK-164 Safe AdMob Banner at the bottom of ChatInboxView list
                    LipslaySafeAdMobBannerView(placement: "chat_inbox_bottom")
                        .padding(.top, 8)
                }
            }
            .refreshable { await load(silent: false) }
        }
    }

    private func openChatVault() {
        if vaultStore.isUnlocked {
            activeInboxSheet = .vaultList
        } else if !vaultStore.hasPinConfigured {
            vaultPinMode = .setup
            activeInboxSheet = .vaultPin
        } else {
            vaultPinMode = .unlock
            activeInboxSheet = .vaultPin
        }
    }

    private func toggleVaultConversation(_ c: LipslayJSON) {
        let cid = conversationKey(c)
        guard !cid.isEmpty else { return }
        if vaultStore.isVaulted(cid) {
            vaultStore.removeFromVault(cid)
        } else {
            vaultStore.moveToVault(cid)
        }
    }

    private func togglePinConversation(_ c: LipslayJSON) {
        let cid = conversationKey(c)
        let cuuid = c.string("uuid").isEmpty ? cid : c.string("uuid")
        guard !cid.isEmpty else { return }
        let nextPinned = !isPinnedThread(c)
        UserDefaults.standard.set(nextPinned, forKey: "cust_chat_pin_\(cid)")
        Task {
            if nextPinned {
                _ = try? await api.post("/messenger/conversations/\(cuuid)/pin", ["pin": true, "pinned": true])
            } else {
                _ = try? await api.delete("/messenger/conversations/\(cuuid)/pin")
            }
            await load(silent: true)
        }
    }

    private func toggleArchiveConversation(_ c: LipslayJSON) {
        let cid = conversationKey(c)
        let cuuid = c.string("uuid").isEmpty ? cid : c.string("uuid")
        guard !cid.isEmpty else { return }
        let nextArchived: Bool
        if archivedIds.contains(cid) {
            archivedIds.remove(cid)
            nextArchived = false
        } else {
            archivedIds.insert(cid)
            nextArchived = true
        }
        UserDefaults.standard.set(Array(archivedIds), forKey: "archived_conv_ids")
        Task {
            _ = try? await api.post("/messenger/conversations/\(cuuid)/archive", ["archived": nextArchived])
            _ = try? await api.post("/v1/chat/conversations/\(cid)/archive", ["archived": nextArchived])
        }
    }

    private func clearConversationMessages(_ c: LipslayJSON) async {
        let cid = conversationKey(c)
        guard !cid.isEmpty else { return }
        _ = try? await api.post("/v1/chat/conversations/\(cid)/clear", [:])
        _ = try? await api.delete("/v1/chat/conversations/\(cid)/messages")
        await load(silent: false)
    }

    private func deleteConversation(_ c: LipslayJSON) async {
        let cid = conversationKey(c)
        conversations.removeAll { conversationKey($0) == cid }
        guard !cid.isEmpty else { return }
        _ = try? await api.delete("/v1/chat/conversations/\(cid)")
    }

    private func markAllConversationsRead() async {
        _ = try? await api.post("/v1/chat/conversations/mark-all-read", [:])
        await load(silent: false)
    }

    private func loadGuestCatalogIfNeeded() async {
        var catObj = try? await api.get("/categories?city=dubai&only_with_staff=1&active_only=1", ttlSeconds: 120)
        if catObj == nil {
            catObj = try? await api.get("/v1/catalog", ttlSeconds: 120)
        }
        guard let catObj else { return }
        let arr = catObj.jsonArray("categories").isEmpty ? catObj.jsonArray("data") : catObj.jsonArray("categories")
        let beautyKeywords = ["salon", "spa", "beauty", "hair", "nail", "makeup", "facial", "bridal", "lash", "brow", "wax", "massage", "hammam", "moroccan", "grooming", "barber", "henna", "skincare", "pedicure", "manicure", "package", "packages", "combo", "combos", "bundle", "bundles"]
        let excludedKeywords = ["clean", "maid", "ac ", "plumb", "electric", "handyman", "repair", "car wash", "pest"]

        func priorityFor(_ slug: String, _ title: String) -> Int {
            let s = slug.lowercased()
            let t = title.lowercased()
            if s == "womens-salon" || s == "ladies-salon" { return 1 }
            if s == "womens-spa-massage" || s == "womens-spa" { return 2 }
            if s == "mens-salon-grooming" || s == "mens-salon" || s == "gents-salon" { return 3 }
            if s == "mens-spa-massage" || s == "mens-spa" { return 4 }
            if s == "ladies-packages" || s.contains("package") || t.contains("package") { return 5 }
            if s.hasPrefix("lipslay-") { return 6 }
            return 7
        }

        var candidates: [(priority: Int, index: Int, cat: GuestBentoCategory)] = []
        for (idx, item) in arr.enumerated() {
            let activeCount = item.int("active_provider_count", default: item.int("services_count", default: 1))
            if activeCount <= 0 { continue }
            let rawName = item.string("name", default: item.string("title")).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawName.isEmpty else { continue }
            let slug = item.string("slug", default: rawName.lowercased().replacingOccurrences(of: " ", with: "-"))
            if slug.caseInsensitiveCompare("services") == .orderedSame || rawName.caseInsensitiveCompare("Services") == .orderedSame { continue }
            if slug.localizedCaseInsensitiveContains("-cat-") { continue }
            let haystack = "\(slug) \(rawName)".lowercased()
            if excludedKeywords.contains(where: { haystack.contains($0) }) { continue }
            if !beautyKeywords.contains(where: { haystack.contains($0) }) { continue }

            let isPackages = slug.caseInsensitiveCompare("ladies-packages") == .orderedSame || item.int("id") == 7315
            let displayTitle = isPackages ? "Lipslay Packages" : rawName
            if candidates.contains(where: { $0.cat.slug.caseInsensitiveCompare(slug) == .orderedSame || $0.cat.title.caseInsensitiveCompare(displayTitle) == .orderedSame }) {
                continue
            }

            let svcCount = item.int("services_count")
            let sub: String = if isPackages && svcCount > 0 {
                "\(svcCount) Home Packages"
            } else if !item.string("price_label").isEmpty {
                item.string("price_label")
            } else {
                "\(activeCount) Active Experts"
            }

            let rawImg = [item.string("image_url"), item.string("cover_image"), item.string("image"), item.string("icon_url")]
                .first(where: { $0.hasPrefix("http") && !$0.contains("/images/categories/") && !$0.lowercased().hasSuffix("/default.png") }) ?? ""
            let resolvedImg = rawImg.isEmpty ? GuestBentoCategory.distinctImage(for: displayTitle) : rawImg

            candidates.append((
                priority: priorityFor(slug, displayTitle),
                index: idx,
                cat: GuestBentoCategory(title: displayTitle, subtitle: sub, imageUrl: resolvedImg, slug: slug)
            ))
        }

        let sorted = candidates
            .sorted { $0.priority != $1.priority ? $0.priority < $1.priority : $0.index < $1.index }
            .prefix(6)
            .map(\.cat)

        if sorted.count >= 3 {
            var finalList = Array(sorted)
            if finalList.count < 6 {
                for def in GuestBentoCategory.defaults where !finalList.contains(where: { $0.slug.caseInsensitiveCompare(def.slug) == .orderedSame }) {
                    finalList.append(def)
                    if finalList.count >= 6 { break }
                }
            }
            liveCategories = finalList
        }
    }

    private func load(silent: Bool) async {
        guard session.isLoggedIn else { return }
        if !silent && conversations.isEmpty { isLoading = true }
        defer { if !silent { isLoading = false } }
        var combined: [LipslayJSON] = []
        var skippedViaETag = false
        if let etagResult = try? await api.getWithETag("/v1/chat/conversations", etagKey: "customer_inbox_v2") {
            switch etagResult {
            case .notModified:
                skippedViaETag = true
            case .modified(let v1Obj):
                let v1List = v1Obj.jsonArray("data").isEmpty ? v1Obj.jsonArray("conversations") : v1Obj.jsonArray("data")
                combined.append(contentsOf: v1List)
            }
        }
        if silent && skippedViaETag && !conversations.isEmpty {
            error = nil
            return
        }
        if let msgObj = try? await api.get("/messenger/inbox") {
            let msgList = msgObj.jsonArray("conversations").isEmpty ? msgObj.jsonArray("data") : msgObj.jsonArray("conversations")
            for item in msgList {
                let itemId = item.string("id").isEmpty ? item.string("uuid") : item.string("id")
                let exists = combined.contains { c in
                    let cid = c.string("id").isEmpty ? c.string("uuid") : c.string("id")
                    return !itemId.isEmpty && cid == itemId
                }
                if !exists {
                    combined.append(item)
                }
            }
        }
        if !combined.isEmpty || conversations.isEmpty {
            conversations = combined
        }
        error = nil
        if !silent {
            var mergedStories: [LipslayJSON] = []
            var seenStoryKeys = Set<String>()

            if let stObj = try? await api.get("/stories", ttlSeconds: 30) {
                let list = !stObj.jsonArray("stories").isEmpty ? stObj.jsonArray("stories") : stObj.jsonArray("data")
                for item in list {
                    let k = CustomerStoryUserBundle.storyIdentifier(for: item)
                    if seenStoryKeys.insert(k).inserted {
                        mergedStories.append(item)
                    }
                }
            }
            if let msgSt = try? await api.get("/messenger/status", ttlSeconds: 30) {
                let list = !msgSt.jsonArray("statuses").isEmpty ? msgSt.jsonArray("statuses") : msgSt.jsonArray("data")
                for item in list {
                    let k = CustomerStoryUserBundle.storyIdentifier(for: item)
                    if seenStoryKeys.insert(k).inserted {
                        mergedStories.append(item)
                    }
                }
            }
            if !mergedStories.isEmpty || stories.isEmpty {
                stories = mergedStories
            }
        }
    }

    private func markStorySeen(_ storyId: String) {
        guard !storyId.isEmpty else { return }
        if viewedStatusIds.insert(storyId).inserted {
            UserDefaults.standard.set(Array(viewedStatusIds), forKey: "viewed_status_ids")
        }
        if Int(storyId) != nil {
            Task {
                _ = try? await api.post("/stories/\(storyId)/seen", [:])
            }
        }
    }

    private func searchSpecialists(query: String) async {
        if let res = try? await api.get("/messenger/search?q=\(query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query)") {
            platformSpecialists = res.jsonArray("users").isEmpty ? res.jsonArray("data") : res.jsonArray("users")
        }
    }

    @ViewBuilder
    private func deviceSearchMatchRow(_ match: LipslayJSON) -> some View {
        let uid = match.int("user_id", default: match.int("id"))
        let isReg = uid > 0 || match.bool("is_registered")
        let displayName = !match.string("saved_alias").isEmpty
            ? match.string("saved_alias")
            : match.string("name", default: match.string("phone"))
        let phone = match.string("phone")
        let avatar = match.string("avatar")

        HStack(spacing: 12) {
            LipslayAsyncImage(path: avatar)
                .frame(width: 48, height: 48)
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(1)
                Text(isReg ? "On Lipslay • Saved Contact" : (phone.isEmpty ? "Phonebook Contact" : phone))
                    .font(.labelSmall)
                    .foregroundColor(isReg ? LipslayPalette.emerald : LipslayPalette.mute)
                    .lineLimit(1)
            }
            Spacer()
            if isReg {
                Button {
                    Task { await openDirectChatWithUser(userId: uid, fallbackName: displayName) }
                } label: {
                    Text("Chat")
                        .font(.labelMedium)
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.coral)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            } else if !phone.isEmpty {
                Button {
                    let cleanPhone = phone.filter { $0.isNumber || $0 == "+" }
                    let uidSelf = SessionStore.shared.userId
                    let code = uidSelf > 0 ? "LIPS\(uidSelf)" : "LIPSLAYUAE"
                    let msg = "Join me on Lipslay! https://lipslay.ae/r/\(code)"
                    let enc = msg.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let url = URL(string: "sms:\(cleanPhone)?body=\(enc)") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Text("Invite")
                        .font(.labelMedium)
                        .foregroundColor(LipslayPalette.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.luxeGoldChampagne)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 66)
    }

    private func searchDeviceContactsAndMatch(query: String) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 2 else {
            deviceSearchMatches = []
            return
        }
        let digits = q.filter { $0.isNumber }
        var localHits: [[String: String]] = []
        if CustomerContactAutoObserver.isContactsPermissionGranted() {
            let deviceEntries = await CustomerContactAutoObserver.readContactsOffMainThread()
            for entry in deviceEntries {
                let nm = entry["name"] ?? ""
                let ph = entry["phone"] ?? ""
                let phDigits = ph.filter { $0.isNumber }
                if nm.localizedCaseInsensitiveContains(q) || (!digits.isEmpty && phDigits.contains(digits)) {
                    localHits.append(["name": nm, "phone": ph])
                    if localHits.count >= 20 { break }
                }
            }
        }
        if digits.count >= 7 && !localHits.contains(where: { ($0["phone"] ?? "").filter({ $0.isNumber }).hasSuffix(digits.suffix(7)) }) {
            localHits.append(["name": q, "phone": q])
        }
        guard !localHits.isEmpty else {
            deviceSearchMatches = []
            return
        }
        let phones = localHits.compactMap { $0["phone"] }.filter { !$0.isEmpty }
        if let res = try? await api.post("/v1/messenger/contacts/match", [
            "app_type": "customer",
            "phones": phones
        ]) {
            let serverMatches = !res.jsonArray("matches").isEmpty ? res.jsonArray("matches") : res.jsonArray("data")
            var byTail: [String: LipslayJSON] = [:]
            for m in serverMatches {
                let tail = String(m.string("phone", default: m.string("mobile")).filter { $0.isNumber }.suffix(9))
                if !tail.isEmpty { byTail[tail] = m }
            }
            var combined: [LipslayJSON] = []
            for hit in localHits {
                let p = hit["phone"] ?? ""
                let nm = hit["name"] ?? p
                let tail = String(p.filter { $0.isNumber }.suffix(9))
                if let matched = byTail[tail], matched.int("id", default: matched.int("user_id")) > 0 {
                    var dict = matched.object ?? [:]
                    dict["saved_alias"] = nm
                    dict["is_registered"] = true
                    combined.append(LipslayJSON(dict))
                } else {
                    combined.append(LipslayJSON(["name": nm, "phone": p, "is_registered": false]))
                }
            }
            deviceSearchMatches = combined
        }
    }

    private func openDirectChatWithUser(userId: Int, fallbackName: String) async {
        if let res = try? await api.post("/messenger/open-user", ["user_id": userId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : (res.json("data").raw != nil ? res.json("data") : res)
            openedConversation = conv
            navigateToThread = true
            return
        }
        if let res = try? await api.post("/messenger/open", ["staff_user_id": userId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : res
            openedConversation = conv
            navigateToThread = true
        }
    }
}

struct GuestBentoCategory: Identifiable {
    let id = UUID()
    let title: String
    let subtitle: String
    let imageUrl: String
    let slug: String

    static func distinctImage(for title: String) -> String {
        let lower = title.lowercased()
        if lower.contains("men") && lower.contains("massage") {
            return "https://lipslay.ae/images/home-cats/mens-spa.webp"
        }
        if lower.contains("men") || lower.contains("gent") {
            return "https://lipslay.ae/images/home-cats/gents-salon.webp"
        }
        if lower.contains("spa") || lower.contains("massage") {
            return "https://lipslay.ae/images/home-cats/womens-spa.webp"
        }
        if lower.contains("package") || lower.contains("combo") || lower.contains("bundle") {
            return "https://lipslay.ae/images/home-cats/ladies-packages.webp"
        }
        if lower.contains("bridal") || lower.contains("facial") {
            return "https://lipslay.ae/images/home-cats/bridal-makeup.webp"
        }
        return "https://lipslay.ae/images/home-cats/ladies-salon.webp"
    }

    static let defaults: [GuestBentoCategory] = [
        GuestBentoCategory(title: "Women's Salon", subtitle: "Home Salon & Beauty", imageUrl: "https://lipslay.ae/images/home-cats/ladies-salon.webp", slug: "ladies-salon"),
        GuestBentoCategory(title: "Women's Spa", subtitle: "Relaxing Home Spa", imageUrl: "https://lipslay.ae/images/home-cats/womens-spa.webp", slug: "womens-spa"),
        GuestBentoCategory(title: "Men's Grooming", subtitle: "Gents Hair & Grooming", imageUrl: "https://lipslay.ae/images/home-cats/gents-salon.webp", slug: "gents-salon"),
        GuestBentoCategory(title: "Men's Massage", subtitle: "Gents Spa & Massage", imageUrl: "https://lipslay.ae/images/home-cats/mens-spa.webp", slug: "mens-spa"),
        GuestBentoCategory(title: "Lipslay Packages", subtitle: "Curated Home Packages", imageUrl: "https://lipslay.ae/images/home-cats/ladies-packages.webp", slug: "ladies-packages"),
        GuestBentoCategory(title: "Ladies Spa & Therapeutic Massage", subtitle: "Verified Specialists", imageUrl: "https://lipslay.ae/images/home-cats/womens-spa.webp", slug: "lipslay-salon-ladies-spa-therapeutic-massage")
    ]
}

// MARK: - Patent-Safe WhatsApp-Inspired Flat 68pt Conversation Row (LOCK-141 + LOCK-147 Pillars 2 & 3)

struct ConversationRow: View {
    let item: LipslayJSON
    var isPinned: Bool = false
    var onAvatarTap: ((String, String) -> Void)? = nil
    @ObservedObject private var realtime = RealtimeChatClient.shared

    /// LOCK-147 Pillar 3: Clean markdown `*BOOKING CONFIRMED*` -> `📅 Booking Confirmed`, strip `*` and `((...))`.
    static func cleanPreviewSnippet(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "Tap to open chat" }
        text = text.replacingOccurrences(of: "*BOOKING CONFIRMED*", with: "📅 Booking Confirmed")
        text = text.replacingOccurrences(of: "*", with: "")
        text = text.replacingOccurrences(of: "\\(\\([^)]*\\)\\)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Tap to open chat" : text
    }

    var body: some View {
        let peer = item.json("peer")
        let provider = item.json("provider")
        let providerStaff = provider.json("staff")
        let lastMsgObj = item.json("last_message")
        let cid = !item.string("id").isEmpty ? item.string("id") : item.string("uuid")
        let bookingId = item.int("booking_id", default: item.int("order_id"))

        let rawName = !peer.string("name").isEmpty ? peer.string("name")
            : (!providerStaff.string("name").isEmpty ? providerStaff.string("name")
            : (!item.string("peer_name").isEmpty ? item.string("peer_name")
            : (!item.string("name").isEmpty ? item.string("name")
            : (!item.string("title").isEmpty ? item.string("title") : provider.string("name")))))
        let sanitizedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "google"
            ? "Lipslay Receptionist"
            : rawName
        let name = sanitizedName.isEmpty ? (bookingId > 0 ? "Service Expert" : "Lipslay User") : sanitizedName

        let avatar = !peer.string("avatar").isEmpty ? peer.string("avatar")
            : (!item.string("avatar").isEmpty ? item.string("avatar")
            : (!providerStaff.string("avatar").isEmpty ? providerStaff.string("avatar") : provider.string("avatar")))

        let savedDraft = (UserDefaults.standard.string(forKey: "draft_\(cid)") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDraft = !savedDraft.isEmpty

        let lastMsg: String = {
            if hasDraft {
                return "Draft: \(savedDraft)"
            }
            if lastMsgObj.raw != nil {
                let m = lastMsgObj.string("message").isEmpty ? lastMsgObj.string("body") : lastMsgObj.string("message")
                if !m.isEmpty { return Self.cleanPreviewSnippet(m) }
                let t = lastMsgObj.string("type").lowercased()
                if t == "image" || t == "photo" { return "📷 Photo" }
                if t == "audio" || t == "voice" { return "🎤 Voice message" }
                if t == "document" || t == "file" { return "📄 Document" }
            }
            let s = item.string("last_message").isEmpty ? item.string("preview") : item.string("last_message")
            return Self.cleanPreviewSnippet(s)
        }()

        let time: String = {
            let raw = !lastMsgObj.string("created_at_human").isEmpty ? lastMsgObj.string("created_at_human")
                : (!item.string("updated_at_human").isEmpty ? item.string("updated_at_human") : item.string("last_message_at", default: item.string("updated_at")))
            return raw.count > 16 ? String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ") : raw
        }()

        let unread = item.int("unread_count") + item.int("unread")
        let peerUid = peer.int("id") != 0 ? peer.int("id") : item.int("peer_id")
        let isOnline = realtime.isUserOnline(peerUid) || item.bool("is_online", default: peer.bool("is_online", default: false))
        let isGroup = item.bool("is_group") || item.string("type").lowercased() == "group"
        let roleBadge = item.string("role_badge")
        let roleLower = roleBadge.lowercased()
        let isPeerSpecialist = peer.bool("is_expert") || peer.bool("is_staff")
            || item.bool("is_expert") || item.bool("is_staff")
            || ["specialist", "expert", "staff"].contains(where: { roleLower.contains($0) })
        let uuidStr = item.string("uuid", default: item.string("conversation_uuid")).lowercased()
        let isConciergeSealed = roleBadge.caseInsensitiveCompare("Concierge") == .orderedSame
            || uuidStr.hasPrefix("wa_lead_")
            || (isGroup && item.bool("hide_member_contacts"))
        let isMissedCallSnippet = lastMsg.lowercased().contains("missed voice call") || lastMsg.lowercased().contains("missed video call") || lastMsg.lowercased().contains("missed call")
        let lastSenderId = lastMsgObj.int("sender_id") != 0 ? lastMsgObj.int("sender_id") : item.int("last_message_sender_id")
        let isLastOutgoing = lastMsgObj.bool("is_mine") || (SessionStore.shared.userId > 0 && lastSenderId == SessionStore.shared.userId)
        let lastStatus = lastMsgObj.string("status").lowercased()
        let isLastRead = lastMsgObj.bool("is_read") || lastMsgObj.bool("seen") || !lastMsgObj.string("read_at").isEmpty || lastStatus == "read" || lastStatus == "seen"
        let isLastDelivered = isLastRead || lastMsgObj.bool("is_delivered") || !lastMsgObj.string("delivered_at").isEmpty || lastStatus == "delivered"

        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                LipslayAsyncImage(path: avatar)
                    .frame(width: 50, height: 50)
                    .clipShape(Circle())
                    .onTapGesture {
                        onAvatarTap?(avatar, name)
                    }
                if isOnline {
                    Circle()
                        .fill(Color(hex: 0x10B981))
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(LipslayPalette.pageBg, lineWidth: 2))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(LipslayPalette.ink)
                        .lineLimit(1)

                    if bookingId > 0 {
                        Text("#\(bookingId)")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(LipslayPalette.coral)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(LipslayPalette.coral.opacity(0.14))
                            .clipShape(Capsule())
                    } else if isConciergeSealed {
                        Text("Concierge")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(LipslayPalette.atelierGoldAccent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(LipslayPalette.atelierGoldAccent.opacity(0.16))
                            .clipShape(Capsule())
                    } else if isGroup {
                        Text("Group")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(LipslayPalette.navBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(LipslayPalette.navBlue.opacity(0.14))
                            .clipShape(Capsule())
                    } else if isPeerSpecialist {
                        Text("Specialist")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(Color(hex: 0x10B981))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color(hex: 0x10B981).opacity(0.14))
                            .clipShape(Capsule())
                    } else if !roleBadge.isEmpty && !["customer", "member", "user", "friend"].contains(roleLower) {
                        Text(roleBadge)
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(Color(hex: 0x10B981))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color(hex: 0x10B981).opacity(0.14))
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 4)

                    if !time.isEmpty {
                        Text(time)
                            .font(.system(size: 11, weight: unread > 0 ? .bold : .regular))
                            .foregroundColor(unread > 0 ? Color(hex: 0x10B981) : LipslayPalette.subtle)
                    }
                }

                HStack(spacing: 5) {
                    if isLastOutgoing && !hasDraft && unread == 0 && !isMissedCallSnippet {
                        Text(isLastDelivered ? "✓✓" : "✓")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(isLastRead ? Color(hex: 0x0284C7) : LipslayPalette.subtle)
                    }

                    Text(lastMsg)
                        .font(.system(size: 13, weight: hasDraft ? .semibold : .regular))
                        .foregroundColor(
                            hasDraft
                            ? Color(hex: 0x059669)
                            : (isMissedCallSnippet ? LipslayPalette.danger : (unread > 0 ? LipslayPalette.ink : LipslayPalette.mute))
                        )
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundColor(LipslayPalette.subtle)
                    }

                    if unread > 0 {
                        Text("\(unread)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color(hex: 0x10B981))
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 68)
        .contentShape(Rectangle())
    }
}

// MARK: - Full-Screen Zoomable Media Lightbox (`MediaLightboxDialog` LOCK-153..159)

struct CustomerLightboxItem: Identifiable {
    let id = UUID()
    let url: String
    let title: String
}

struct CustomerMediaLightboxSheet: View {
    @Environment(\.dismiss) private var dismiss
    let mediaUrl: String
    let title: String
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero
    @State private var swipeDismissY: CGFloat = 0
    @State private var savedBanner: String?
    @State private var isSavingToPhotos = false
    @State private var videoPlayer: AVPlayer?

    private var resolvedUrlString: String {
        MediaURL.resolve(mediaUrl)
    }

    private var isVideoMedia: Bool {
        let lower = resolvedUrlString.lowercased()
        return lower.hasSuffix(".mp4") || lower.hasSuffix(".mov") || lower.contains(".mp4?") || lower.contains(".mov?")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black
                    .opacity(max(0.45, 1.0 - Double(abs(swipeDismissY)) / 420.0))
                    .ignoresSafeArea()

                if isVideoMedia, let player = videoPlayer {
                    VideoPlayer(player: player)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    LipslayAsyncImage(path: mediaUrl, contentMode: .fit)
                        .scaleEffect(scale)
                        .offset(x: panOffset.width, y: panOffset.height + swipeDismissY)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { val in
                                    let next = lastScale * val
                                    scale = min(max(next, 1.0), 5.0)
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    if scale <= 1.02 {
                                        withAnimation(.spring(response: 0.25)) {
                                            scale = 1.0
                                            lastScale = 1.0
                                            panOffset = .zero
                                            lastPanOffset = .zero
                                        }
                                    }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { drag in
                                    if scale > 1.02 {
                                        panOffset = CGSize(
                                            width: lastPanOffset.width + drag.translation.width,
                                            height: lastPanOffset.height + drag.translation.height
                                        )
                                    } else if drag.translation.height > 0 {
                                        swipeDismissY = drag.translation.height
                                    }
                                }
                                .onEnded { drag in
                                    if scale > 1.02 {
                                        lastPanOffset = panOffset
                                    } else {
                                        if drag.translation.height > 110 {
                                            dismiss()
                                        } else {
                                            withAnimation(.spring(response: 0.25)) {
                                                swipeDismissY = 0
                                            }
                                        }
                                    }
                                }
                        )
                        .onTapGesture(count: 2) {
                            withAnimation(.spring(response: 0.25)) {
                                if scale > 1.1 {
                                    scale = 1.0
                                    lastScale = 1.0
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                } else {
                                    scale = 2.8
                                    lastScale = 2.8
                                }
                            }
                        }
                }

                if let banner = savedBanner {
                    VStack {
                        Spacer()
                        Text(banner)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(hex: 0x059669))
                            .clipShape(Capsule())
                            .padding(.bottom, 32)
                    }
                }
            }
            .navigationTitle(title.isEmpty ? "Media Preview" : title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        videoPlayer?.pause()
                        dismiss()
                    }
                    .foregroundColor(.white)
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if !resolvedUrlString.isEmpty {
                        ShareLink(item: resolvedUrlString) {
                            Image(systemName: "square.and.arrow.up")
                                .foregroundColor(.white)
                        }
                    }
                    Button {
                        Task { await saveMediaToPhotoLibrary() }
                    } label: {
                        if isSavingToPhotos {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "arrow.down.to.line.circle.fill")
                                .foregroundColor(.white)
                        }
                    }
                    .disabled(isSavingToPhotos)
                }
            }
            .onAppear {
                if isVideoMedia, let url = MediaURL.resolveURL(mediaUrl) {
                    let av = AVPlayer(url: url)
                    videoPlayer = av
                    av.play()
                }
            }
            .onDisappear {
                videoPlayer?.pause()
                videoPlayer = nil
            }
        }
    }

    private func saveMediaToPhotoLibrary() async {
        guard let url = MediaURL.resolveURL(mediaUrl) else {
            savedBanner = "Unable to resolve media URL."
            return
        }
        isSavingToPhotos = true
        defer { isSavingToPhotos = false }

        let authStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard authStatus == .authorized || authStatus == .limited else {
            savedBanner = "Allow Photo Library access in Settings to save media."
            return
        }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            if isVideoMedia {
                let tmpURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("lipslay_save_\(UUID().uuidString).mp4")
                try data.write(to: tmpURL)
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tmpURL)
                }
                try? FileManager.default.removeItem(at: tmpURL)
                savedBanner = "✅ Video saved to Photos!"
            } else if let img = UIImage(data: data) {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAsset(from: img)
                }
                savedBanner = "✅ Photo saved to Photos!"
            } else {
                savedBanner = "Unsupported media format."
            }
        } catch {
            savedBanner = "Could not save media right now."
        }
    }
}

// MARK: - 24H Status Viewer with Hold-to-Pause & Message/Profile Actions + Post Status Sheet (`LOCK-152..157`)

struct CustomerStoryUserBundle: Identifiable {
    let id: String
    let userId: Int
    let userName: String
    let avatar: String
    let conversationUuid: String
    let items: [LipslayJSON]

    static func storyIdentifier(for item: LipslayJSON) -> String {
        let idStr = item.string("id")
        if !idStr.isEmpty { return idStr }
        let uuidStr = item.string("uuid")
        if !uuidStr.isEmpty { return uuidStr }
        let media = item.string("media_url")
        let txt = item.string("caption", default: item.string("text"))
        return "\(item.string("user_name"))_\(media)_\(txt)"
    }
}

struct StorySegmentedRing: View {
    let seenFlags: [Bool]

    var body: some View {
        let count = max(1, seenFlags.count)
        ZStack {
            if count == 1 {
                let isSeen = seenFlags.first ?? false
                Circle()
                    .stroke(
                        isSeen ? Color(hex: 0x94A3B8) : LipslayPalette.coral,
                        lineWidth: isSeen ? 1.6 : 2.3
                    )
            } else {
                let gapFraction = 0.035
                let slice = (1.0 / Double(count))
                ForEach(0..<count, id: \.self) { idx in
                    let isSeen = seenFlags[idx]
                    let start = Double(idx) * slice + (gapFraction / 2.0)
                    let end = Double(idx + 1) * slice - (gapFraction / 2.0)
                    Circle()
                        .trim(from: CGFloat(max(0, start)), to: CGFloat(min(1, end)))
                        .stroke(
                            isSeen ? Color(hex: 0x94A3B8) : LipslayPalette.coral,
                            style: StrokeStyle(lineWidth: isSeen ? 1.7 : 2.4, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                }
            }
        }
    }
}

struct CustomerStatusViewerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let bundle: CustomerStoryUserBundle
    @Binding var viewedIds: Set<String>
    let onSeenStoryId: (String) -> Void
    let onMessagePeer: (String, Int, String) -> Void

    @State private var currentIndex: Int = 0
    @State private var progress: Double = 0.0
    @State private var isPaused = false
    @State private var videoPlayer: AVPlayer?
    @State private var showViewersSheet = false
    @State private var viewersList: [LipslayJSON] = []
    private let timer = Timer.publish(every: 0.1, on: .main, in: .common).autoconnect()

    init(
        bundle: CustomerStoryUserBundle,
        viewedIds: Binding<Set<String>>,
        onSeenStoryId: @escaping (String) -> Void,
        onMessagePeer: @escaping (String, Int, String) -> Void
    ) {
        self.bundle = bundle
        self._viewedIds = viewedIds
        self.onSeenStoryId = onSeenStoryId
        self.onMessagePeer = onMessagePeer
    }

    init(story: LipslayJSON, onMessagePeer: @escaping (String, Int, String) -> Void) {
        let userObj = story.json("user")
        let single = CustomerStoryUserBundle(
            id: CustomerStoryUserBundle.storyIdentifier(for: story),
            userId: story.int("user_id", default: userObj.int("id", default: 0)),
            userName: story.string("user_name", default: "Lipslay Specialist"),
            avatar: story.string("avatar", default: story.string("media_url")),
            conversationUuid: story.string("conversation_uuid"),
            items: [story]
        )
        self.bundle = single
        self._viewedIds = .constant([])
        self.onSeenStoryId = { _ in }
        self.onMessagePeer = onMessagePeer
    }

    private var currentStory: LipslayJSON {
        guard bundle.items.indices.contains(currentIndex) else {
            return bundle.items.first ?? LipslayJSON([:])
        }
        return bundle.items[currentIndex]
    }

    var body: some View {
        let story = currentStory
        let userName = bundle.userName
        let caption = story.string("caption", default: story.string("text", default: ""))
        let rawMedia = story.string("media_url", default: story.string("file_url"))
        let resolvedMedia = MediaURL.resolve(rawMedia)
        let isVideo = resolvedMedia.lowercased().hasSuffix(".mp4") || resolvedMedia.lowercased().hasSuffix(".mov") || story.string("type").lowercased() == "video"
        let convUuid = !story.string("conversation_uuid").isEmpty ? story.string("conversation_uuid") : bundle.conversationUuid
        let peerId = story.int("user_id", default: story.json("user").int("id", default: bundle.userId))

        ZStack {
            Color(hex: 0x0F172A).ignoresSafeArea()

            if isVideo, let player = videoPlayer {
                VideoPlayer(player: player)
                    .disabled(true)
                    .ignoresSafeArea()
            } else if !resolvedMedia.isEmpty {
                LipslayAsyncImage(path: resolvedMedia, contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else {
                LinearGradient(
                    colors: [LipslayPalette.coral, Color(hex: 0x1E1B4B)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .ignoresSafeArea()
            }

            LinearGradient(
                colors: [Color.black.opacity(0.65), .clear, Color.black.opacity(0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // Left / Right tap zones for previous / next story item
            HStack(spacing: 0) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { stepStory(delta: -1) }
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { stepStory(delta: 1) }
            }
            .onLongPressGesture(minimumDuration: 0.18, pressing: { pressing in
                isPaused = pressing
                if pressing {
                    videoPlayer?.pause()
                } else {
                    videoPlayer?.play()
                }
            }, perform: {})

            VStack(spacing: 12) {
                // Multi-segment Story Progress Bars
                HStack(spacing: 4) {
                    ForEach(0..<max(1, bundle.items.count), id: \.self) { idx in
                        let val: Double = idx < currentIndex ? 1.0 : (idx == currentIndex ? min(progress, 1.0) : 0.0)
                        ProgressView(value: val, total: 1.0)
                            .tint(LipslayPalette.coral)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)

                HStack(spacing: 10) {
                    LipslayAsyncImage(path: bundle.avatar)
                        .frame(width: 38, height: 38)
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(userName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                        Text(isPaused ? "Paused (Hold)" : "Story \(currentIndex + 1) of \(bundle.items.count)")
                            .font(.system(size: 11))
                            .foregroundColor(.white.opacity(0.75))
                    }
                    Spacer()
                    if peerId > 0 && peerId == SessionStore.shared.userId {
                        Button {
                            isPaused = true
                            videoPlayer?.pause()
                            Task { await loadStoryViewers(story: story) }
                            showViewersSheet = true
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "eye.fill")
                                Text("\(uniqueViewsCount(for: story))")
                            }
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.white.opacity(0.2))
                            .clipShape(Capsule())
                        }
                        Button(role: .destructive) {
                            Task { await deleteCurrentStory(story: story) }
                        } label: {
                            Image(systemName: "trash.circle.fill")
                                .font(.title2)
                                .foregroundColor(LipslayPalette.danger)
                        }
                    }
                    Button {
                        videoPlayer?.pause()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 16)

                Spacer()

                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                HStack(spacing: 10) {
                    if !convUuid.isEmpty || peerId > 0 {
                        Button {
                            videoPlayer?.pause()
                            onMessagePeer(convUuid, peerId, userName)
                        } label: {
                            Label("💬 Message", systemImage: "bubble.left.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(LipslayPalette.coral)
                                .clipShape(Capsule())
                        }
                    }

                    Button {
                        videoPlayer?.pause()
                        dismiss()
                        DeepLinks.tabSelection.stash(1)
                    } label: {
                        Text("⚡ Book / View Profile")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.white.opacity(0.20))
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 28)
            }
        }
        .sheet(isPresented: $showViewersSheet, onDismiss: {
            isPaused = false
        }) {
            NavigationStack {
                List {
                    if viewersList.isEmpty {
                        Text("No viewers recorded for this 24h status yet.")
                            .foregroundColor(LipslayPalette.mute)
                    } else {
                        ForEach(Array(viewersList.enumerated()), id: \.offset) { _, viewer in
                            HStack(spacing: 10) {
                                LipslayAsyncImage(path: viewer.string("avatar"))
                                    .frame(width: 36, height: 36)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(viewer.string("name", default: "Lipslay Member"))
                                        .font(.bodyMedium.weight(.semibold))
                                    Text(viewer.string("viewed_at_human", default: viewer.string("seen_at", default: "Viewed")))
                                        .font(.caption2)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Status Viewers")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { showViewersSheet = false }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .onAppear {
            if let firstUnseen = bundle.items.firstIndex(where: { !viewedIds.contains(CustomerStoryUserBundle.storyIdentifier(for: $0)) }) {
                currentIndex = firstUnseen
            }
            activateCurrentStory()
        }
        .onDisappear {
            videoPlayer?.pause()
            videoPlayer = nil
        }
        .onReceive(timer) { _ in
            guard !isPaused else { return }
            progress += 0.018
            if progress >= 1.0 {
                stepStory(delta: 1)
            }
        }
    }

    private func stepStory(delta: Int) {
        let next = currentIndex + delta
        if next < 0 {
            progress = 0
            return
        }
        if next >= bundle.items.count {
            videoPlayer?.pause()
            dismiss()
            return
        }
        currentIndex = next
        progress = 0
        activateCurrentStory()
    }

    private func activateCurrentStory() {
        let story = currentStory
        let sid = CustomerStoryUserBundle.storyIdentifier(for: story)
        onSeenStoryId(sid)

        videoPlayer?.pause()
        videoPlayer = nil

        let rawMedia = MediaURL.resolve(story.string("media_url", default: story.string("file_url")))
        let isVid = rawMedia.lowercased().hasSuffix(".mp4") || rawMedia.lowercased().hasSuffix(".mov") || story.string("type").lowercased() == "video"
        if isVid, let url = MediaURL.resolveURL(rawMedia) {
            let p = AVPlayer(url: url)
            videoPlayer = p
            p.play()
        }
    }

    private func uniqueViewsCount(for story: LipslayJSON) -> Int {
        let source = viewersList.isEmpty ? story.jsonArray("viewers") : viewersList
        if !source.isEmpty {
            var unique = Set<String>()
            for v in source {
                let uid = v.int("user_id", default: v.int("viewer_id", default: v.int("id")))
                if uid > 0 {
                    unique.insert("u_\(uid)")
                } else {
                    let ph = v.string("phone").trimmingCharacters(in: .whitespacesAndNewlines)
                    let nm = v.string("name", default: v.json("user").string("name")).trimmingCharacters(in: .whitespacesAndNewlines)
                    let key = !ph.isEmpty ? "p_\(ph)" : (!nm.isEmpty ? "n_\(nm.lowercased())" : "")
                    if !key.isEmpty { unique.insert(key) }
                }
            }
            if !unique.isEmpty { return unique.count }
        }
        return max(0, story.int("views_count", default: story.int("viewers_count", default: 0)))
    }

    private func loadStoryViewers(story: LipslayJSON) async {
        let sid = story.string("id", default: story.string("uuid"))
        let inline = story.jsonArray("viewers")
        if !inline.isEmpty {
            viewersList = inline
        }
        guard !sid.isEmpty else { return }
        if let res = try? await AppEnvironment.shared.api.get("/stories/\(sid)/viewers") {
            let arr = !res.jsonArray("viewers").isEmpty ? res.jsonArray("viewers") : res.jsonArray("data")
            if !arr.isEmpty { viewersList = arr }
        }
    }

    private func deleteCurrentStory(story: LipslayJSON) async {
        let sid = story.string("id", default: story.string("uuid"))
        guard !sid.isEmpty else { return }
        _ = try? await AppEnvironment.shared.api.delete("/stories/\(sid)")
        _ = try? await AppEnvironment.shared.api.delete("/messenger/status/\(sid)")
        videoPlayer?.pause()
        dismiss()
    }
}

struct CustomerPostStatusSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPosted: () -> Void

    @State private var mode: Int = 0 // 0 = Photo/Video Story, 1 = Text Status
    @State private var caption = ""
    @State private var selectedBgHex = "#E11D48"
    @State private var privacyMode: String = "contacts" // contacts, contacts_except, only_share_with, public
    @State private var pickerItem: PhotosPickerItem?
    @State private var mediaData: Data?
    @State private var mediaMimeType: String = "image/jpeg"
    @State private var mediaFilename: String = "story.jpg"
    @State private var showCameraStudio = false
    @State private var isPosting = false
    @State private var errorMsg: String?

    private let api = AppEnvironment.shared.api
    private let bgSwatches: [(hex: String, color: Color)] = [
        ("#E11D48", Color(hex: 0xE11D48)),
        ("#2563EB", Color(hex: 0x2563EB)),
        ("#059669", Color(hex: 0x059669)),
        ("#7C3AED", Color(hex: 0x7C3AED)),
        ("#0F172A", Color(hex: 0x0F172A))
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Picker("Story Type", selection: $mode) {
                        Text("📸 Photo / Video Story").tag(0)
                        Text("✍️ Text Status").tag(1)
                    }
                    .pickerStyle(.segmented)

                    if mode == 0 {
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(hex: 0x1E293B), Color(hex: 0x4C0519)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(height: 190)

                            VStack(spacing: 10) {
                                Image(systemName: mediaData == nil ? "camera.aperture" : "checkmark.seal.fill")
                                    .font(.system(size: 36))
                                    .foregroundColor(mediaData == nil ? .white : LipslayPalette.emerald)
                                Text(mediaData == nil
                                     ? "Capture with 0.5x–3x Studio Camera or Pick Media"
                                     : "Story Media Ready (\(max(1, (mediaData?.count ?? 0) / 1024)) KB)")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)

                                HStack(spacing: 10) {
                                    Button {
                                        showCameraStudio = true
                                    } label: {
                                        Label("0.5x–3x Camera", systemImage: "camera.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(.white)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(LipslayPalette.coral)
                                            .clipShape(Capsule())
                                    }

                                    PhotosPicker(selection: $pickerItem, matching: .any(of: [.images, .videos])) {
                                        Label("Gallery", systemImage: "photo.on.rectangle")
                                            .font(.caption.weight(.bold))
                                            .foregroundColor(.black)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 9)
                                            .background(Color(hex: 0xFDE047))
                                            .clipShape(Capsule())
                                    }
                                    .onChange(of: pickerItem) { _, newItem in
                                        guard let newItem else { return }
                                        Task {
                                            if let data = try? await newItem.loadTransferable(type: Data.self) {
                                                let isVid = newItem.supportedContentTypes.contains(where: { $0.conforms(to: .movie) })
                                                mediaData = data
                                                mediaMimeType = isVid ? "video/mp4" : "image/jpeg"
                                                mediaFilename = isVid ? "story_\(Int(Date().timeIntervalSince1970)).mp4" : "story_\(Int(Date().timeIntervalSince1970)).jpg"
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        TextField("Add a story caption (optional)…", text: $caption)
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        TextEditor(text: $caption)
                            .frame(height: 120)
                            .padding(10)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        HStack(spacing: 10) {
                            Text("Backdrop")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(LipslayPalette.mute)
                            Spacer()
                            ForEach(bgSwatches, id: \.hex) { swatch in
                                Button {
                                    selectedBgHex = swatch.hex
                                } label: {
                                    Circle()
                                        .fill(swatch.color)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Circle().stroke(Color.white, lineWidth: selectedBgHex == swatch.hex ? 2.5 : 0)
                                        )
                                }
                            }
                        }
                    }

                    if let err = errorMsg {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.danger)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Who Can See This Status")
                            .font(.caption.weight(.bold))
                            .foregroundColor(LipslayPalette.mute)
                        Picker("Status Privacy", selection: $privacyMode) {
                            Text("My Contacts").tag("contacts")
                            Text("Contacts Except…").tag("contacts_except")
                            Text("Only Share With…").tag("only_share_with")
                            Text("Public").tag("public")
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        Task { await submitStory() }
                    } label: {
                        Text(isPosting ? "Publishing…" : "Publish 24h Story")
                            .font(.titleSmall)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(LipslayPalette.coral)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(isPosting || (mode == 0 && mediaData == nil) || (mode == 1 && caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Create 24h Story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .fullScreenCover(isPresented: $showCameraStudio) {
                LipslayCameraStudioView(initialMode: .photo, allowVideo: true) { captured in
                    mediaData = captured.data
                    mediaMimeType = captured.mimeType
                    let ext = captured.kind == .video ? "mp4" : "jpg"
                    mediaFilename = "story_\(Int(Date().timeIntervalSince1970)).\(ext)"
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func submitStory() async {
        isPosting = true
        errorMsg = nil
        defer { isPosting = false }

        if mode == 0, let data = mediaData {
            let mediaType = mediaMimeType.hasPrefix("video/") ? "video" : "image"
            do {
                _ = try await api.postMultipart(
                    "/stories",
                    fileData: data,
                    filename: mediaFilename,
                    fieldName: "file",
                    mimeType: mediaMimeType,
                    extras: [
                        "caption": caption,
                        "text": caption,
                        "type": mediaType,
                        "privacy_mode": privacyMode
                    ]
                )
                onPosted()
                dismiss()
            } catch {
                errorMsg = (error as? ApiError)?.message ?? error.localizedDescription
            }
        } else {
            do {
                _ = try await api.post("/messenger/status", [
                    "type": "text",
                    "caption": caption,
                    "text": caption,
                    "bg_color": selectedBgHex,
                    "privacy_mode": privacyMode
                ])
                onPosted()
                dismiss()
            } catch {
                errorMsg = (error as? ApiError)?.message ?? error.localizedDescription
            }
        }
    }
}

// MARK: - Global In-App Chat Notification Banner (`RootView` Overlay Compatible)

struct InAppChatNotificationBannerView: View {
    @ObservedObject private var session = SessionStore.shared
    @State private var activeBanner: BannerPayload?
    @State private var knownLastMessageIdByChat: [String: String] = [:]
    @State private var hasSeededInitialSnapshot = false

    private let api = AppEnvironment.shared.api

    struct BannerPayload: Identifiable, Equatable {
        let id = UUID()
        let chatUuid: String
        let senderName: String
        let senderAvatar: String
        let previewText: String
    }

    init() {}

    var body: some View {
        VStack {
            if let banner = activeBanner {
                HStack(spacing: 12) {
                    LipslayAsyncImage(path: banner.senderAvatar)
                        .frame(width: 40, height: 40)
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(banner.senderName)
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(banner.previewText)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.88))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        let chatId = banner.chatUuid
                        withAnimation(.spring(response: 0.25)) {
                            activeBanner = nil
                        }
                        DeepLinks.tabSelection.stash(0)
                        if !chatId.isEmpty {
                            DeepLinks.chat.stash(ChatDeepLink(chatUuid: chatId))
                        }
                    } label: {
                        Text("Reply")
                            .font(.caption.weight(.heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                }
                .padding(12)
                .background(Color(hex: 0x0F172A).opacity(0.95))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
                .onTapGesture {
                    let chatId = banner.chatUuid
                    withAnimation(.spring(response: 0.25)) {
                        activeBanner = nil
                    }
                    DeepLinks.tabSelection.stash(0)
                    if !chatId.isEmpty {
                        DeepLinks.chat.stash(ChatDeepLink(chatUuid: chatId))
                    }
                }
            }
            Spacer()
        }
        .allowsHitTesting(activeBanner != nil)
        .onReceive(RealtimeChatClient.shared.inboxMessageSubject) { payload in
            guard session.isLoggedIn, ApiClient.isAppInForeground else { return }
            let msgObj = payload.json("message").object != nil ? payload.json("message") : payload
            let senderId = msgObj.int("sender_id", default: payload.int("sender_id"))
            guard senderId == 0 || senderId != session.userId else { return }
            let chatUuid = payload.string("conversation_uuid", default: msgObj.string("conversation_uuid", default: msgObj.string("chat_uuid")))
            let senderName = msgObj.string("sender_name", default: payload.string("sender_name", default: "New Message"))
            let avatar = msgObj.string("sender_avatar", default: payload.string("sender_avatar"))
            let preview = msgObj.string("body", default: msgObj.string("message", default: "Sent you a message"))
            presentBanner(BannerPayload(chatUuid: chatUuid, senderName: senderName, senderAvatar: avatar, previewText: preview))
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("LipslayIncomingChatBanner"))) { note in
            guard let info = note.userInfo else { return }
            let chatUuid = (info["chatUuid"] as? String) ?? ""
            let sender = (info["senderName"] as? String) ?? "New Message"
            let avatar = (info["senderAvatar"] as? String) ?? ""
            let preview = (info["preview"] as? String) ?? "Sent you a message"
            presentBanner(BannerPayload(chatUuid: chatUuid, senderName: sender, senderAvatar: avatar, previewText: preview))
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                if Task.isCancelled { break }
                guard session.isLoggedIn, ApiClient.isAppInForeground else { continue }
                await pollForNewIncomingMessage()
            }
        }
    }

    private func pollForNewIncomingMessage() async {
        guard let root = try? await api.get("/v1/chat/conversations") else { return }
        let rows = root.jsonArray("data").isEmpty ? root.jsonArray("conversations") : root.jsonArray("data")
        guard !rows.isEmpty else { return }

        var candidateToPresent: BannerPayload?
        for c in rows {
            let cid = !c.string("uuid").isEmpty ? c.string("uuid") : c.string("id")
            guard !cid.isEmpty else { continue }
            let lastObj = c.json("last_message")
            let msgId = !lastObj.string("id").isEmpty ? lastObj.string("id") : c.string("updated_at")
            let unread = c.int("unread_count") + c.int("unread")

            if let prev = knownLastMessageIdByChat[cid], prev != msgId, unread > 0, hasSeededInitialSnapshot {
                let peer = c.json("peer")
                let name = !peer.string("name").isEmpty ? peer.string("name") : c.string("name", default: "Lipslay Chat")
                let avatar = !peer.string("avatar").isEmpty ? peer.string("avatar") : c.string("avatar")
                let preview = !lastObj.string("message").isEmpty ? lastObj.string("message") : c.string("preview", default: "Sent you a message")
                candidateToPresent = BannerPayload(
                    chatUuid: cid,
                    senderName: name,
                    senderAvatar: avatar,
                    previewText: preview
                )
            }
            knownLastMessageIdByChat[cid] = msgId
        }
        hasSeededInitialSnapshot = true
        if let candidateToPresent {
            presentBanner(candidateToPresent)
        }
    }

    private func presentBanner(_ payload: BannerPayload) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            activeBanner = payload
        }
        let id = payload.id
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if activeBanner?.id == id {
                withAnimation(.easeOut(duration: 0.25)) {
                    activeBanner = nil
                }
            }
        }
    }
}

// MARK: - Progressive Contacts Helper (LOCK-145 + LOCK-147 + LOCK-173: Off-main-thread contacts + 200-contact progressive batches)

enum CustomerContactSyncService {
    static let consentPolicyVersion = "v2_two_step_affirmative"

    static var hasAffirmativeConsent: Bool {
        CustomerContactAutoObserver.isContactsPermissionGranted()
            || UserDefaults.standard.string(forKey: "contacts_consent_policy_version") == consentPolicyVersion
    }

    static var isDisclosureSnoozed: Bool {
        CustomerContactAutoObserver.isSoftDisclosureSnoozed
    }

    static func recordAffirmativeConsent() {
        let ud = UserDefaults.standard
        ud.set(consentPolicyVersion, forKey: "contacts_consent_policy_version")
        ud.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")
    }

    static func snoozeDisclosure72h() {
        CustomerContactAutoObserver.recordSoftDisclosureDismiss()
    }

    static func requestAccessAfterConsent() async -> Bool {
        recordAffirmativeConsent()
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if CustomerContactAutoObserver.isContactsPermissionGranted(status) {
            await MainActor.run {
                CustomerContactAutoObserver.shared.contactsPrivacyEnabled = true
            }
            return true
        }
        if status == .notDetermined {
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            if granted || CustomerContactAutoObserver.isContactsPermissionGranted() {
                await MainActor.run {
                    CustomerContactAutoObserver.shared.contactsPrivacyEnabled = true
                }
                return true
            }
        }
        return false
    }

    static func readLocalDeviceContacts() async -> [LipslayJSON] {
        let privacyEnabled = await MainActor.run { CustomerContactAutoObserver.shared.contactsPrivacyEnabled }
        guard privacyEnabled else { return [] }
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            guard hasAffirmativeConsent else { return [] }
            let granted = (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
            if !granted && !CustomerContactAutoObserver.isContactsPermissionGranted() { return [] }
        } else if !CustomerContactAutoObserver.isContactsPermissionGranted(status) {
            return []
        }

        let raw = await CustomerContactAutoObserver.readContactsOffMainThread()
        return raw.map { entry in
            LipslayJSON([
                "name": entry["name"] ?? "",
                "phone": entry["phone"] ?? "",
                "is_registered": false
            ])
        }
    }

    @MainActor
    static func syncDeviceContactsIfPermitted() async -> [LipslayJSON] {
        guard CustomerContactAutoObserver.shared.contactsPrivacyEnabled else { return [] }
        let matched = await CustomerContactAutoObserver.shared.refreshContactsIfPermitted()
        if !matched.isEmpty {
            return matched
        }
        return await readLocalDeviceContacts()
    }
}

// MARK: - Redesigned Customer Contacts Sheet (LOCK-147 Pillar 5: Affiliate Referral Link + Immediate Local Contacts)

struct CustomerContactsAndNewChatSheet: View {
    private enum ActiveContactsSheet: String, Identifiable {
        case addContact
        case contactsDisclosure
        case contactsPrivacy
        case myQr

        var id: String { rawValue }
    }

    @Environment(\.dismiss) private var dismiss
    let onOpenConversation: (LipslayJSON) -> Void

    @State private var contacts: [LipslayJSON] = []
    @State private var publicDirectory: [LipslayJSON] = []
    @State private var selectedTab = "All" // "All", "Friends", "Public", "Invite"
    @State private var searchText = ""
    @State private var isLoading = true
    @State private var isRefreshing = false
    @State private var activeSheet: ActiveContactsSheet? = nil
    @State private var showContactsSettingsAlert = false
    @State private var addingFriendIds: Set<Int> = []
    @State private var renameTarget: (userId: Int, phone: String, currentName: String)? = nil
    @State private var renameInput: String = ""
    @State private var statusBanner: String? = nil

    private let api = AppEnvironment.shared.api
    private var affiliateCode: String {
        let uid = SessionStore.shared.userId
        return uid > 0 ? "LIPS\(uid)" : "LIPSLAYUAE"
    }
    private var inviteShareText: String {
        "Join me on Lipslay — UAE's #1 Beauty, Salon & Home Services Super-App! Claim AED 30 welcome bonus: https://lipslay.ae/r/\(affiliateCode)"
    }

    private var deduplicatedContacts: [LipslayJSON] {
        var map: [String: LipslayJSON] = [:]
        var noPhone: [LipslayJSON] = []
        for item in contacts {
            let rawPhone = item.string("phone", default: item.string("mobile")).filter { $0.isNumber }
            let key = rawPhone.count >= 9 ? String(rawPhone.suffix(9)) : rawPhone
            if key.isEmpty {
                noPhone.append(item)
                continue
            }
            let userObj = item.json("user")
            let contactObj = item.json("contact").object != nil ? item.json("contact") : item
            let isReg: Bool = contactObj.object?["is_on_lipslay"] != nil
                ? contactObj.bool("is_on_lipslay")
                : (userObj.object != nil ? true : (item.int("id") > 0 || item.int("user_id") > 0 || item.bool("is_registered", default: false)))
            if let existing = map[key] {
                let existingReg = existing.int("id") > 0 || existing.int("user_id") > 0 || existing.bool("is_registered", default: false)
                if isReg && !existingReg {
                    map[key] = item
                }
            } else {
                map[key] = item
            }
        }
        return Array(map.values) + noPhone
    }

    private var friendsList: [LipslayJSON] {
        deduplicatedContacts.filter { $0.int("id") > 0 || $0.int("user_id") > 0 || $0.bool("is_registered", default: false) }
    }

    private var inviteList: [LipslayJSON] {
        deduplicatedContacts.filter { $0.int("id") == 0 && $0.int("user_id") == 0 && !$0.bool("is_registered", default: false) }
    }

    private var activeList: [LipslayJSON] {
        let base: [LipslayJSON]
        switch selectedTab {
        case "Friends": base = friendsList
        case "Public": base = publicDirectory
        case "Invite": base = inviteList
        default: base = deduplicatedContacts
        }
        if searchText.isEmpty { return base }
        return base.filter { item in
            let isFriend = item.int("id") > 0 || item.int("user_id") > 0 || item.bool("is_registered", default: false)
            return item.string("name").localizedCaseInsensitiveContains(searchText)
                || item.string("saved_alias").localizedCaseInsensitiveContains(searchText)
                || (!isFriend && item.string("phone").localizedCaseInsensitiveContains(searchText))
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    Text("\(friendsList.count) Friends • \(deduplicatedContacts.count) contacts")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.mute)
                    Spacer()
                    Button {
                        activeSheet = .myQr
                    } label: {
                        Label("My QR", systemImage: "qrcode")
                            .font(.labelSmall.weight(.semibold))
                            .foregroundColor(LipslayPalette.coral)
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 8)

                    Button {
                        activeSheet = .contactsPrivacy
                    } label: {
                        Label("Contacts & Privacy", systemImage: "lock.shield")
                            .font(.labelSmall.weight(.semibold))
                            .foregroundColor(LipslayPalette.navBlue)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)

                if let banner = statusBanner, !banner.isEmpty {
                    Text(banner)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.emerald)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                        TextField("Search name or phone number…", text: $searchText)
                            .textInputAutocapitalization(.never)
                    }
                    .padding(10)
                    .background(LipslayPalette.surface2)
                    .clipShape(Capsule())

                    Button {
                        activeSheet = .addContact
                    } label: {
                        Label("Add", systemImage: "person.badge.plus")
                            .font(.labelMedium)
                            .foregroundColor(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "https://wa.me/?text=\(encoded)") {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("WhatsApp", systemImage: "message.fill")
                                .font(.labelSmall)
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(hex: 0x25D366))
                                .clipShape(Capsule())
                        }

                        Button {
                            let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "https://t.me/share/url?url=https://lipslay.ae/r/\(affiliateCode)&text=\(encoded)") {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("Telegram", systemImage: "paperplane.fill")
                                .font(.labelSmall)
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color(hex: 0x0088CC))
                                .clipShape(Capsule())
                        }

                        Button {
                            let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let url = URL(string: "sms:?body=\(encoded)") {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("SMS Invite", systemImage: "bubble.left.fill")
                                .font(.labelSmall)
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(LipslayPalette.emerald)
                                .clipShape(Capsule())
                        }

                        ShareLink(item: inviteShareText) {
                            Label("Share Link", systemImage: "square.and.arrow.up")
                                .font(.labelSmall)
                                .foregroundColor(LipslayPalette.ink)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(LipslayPalette.surface2)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                let authStatus = CNContactStore.authorizationStatus(for: .contacts)
                if authStatus == .denied || authStatus == .restricted {
                    HStack(spacing: 10) {
                        Image(systemName: "hand.raised.fill")
                            .foregroundColor(LipslayPalette.coral)
                        Text("Contacts access is turned off in iOS Settings.")
                            .font(.caption)
                            .foregroundColor(LipslayPalette.ink)
                        Spacer()
                        Button("Open iOS Settings") {
                            CustomerContactAutoObserver.openAppSettings()
                        }
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.coral)
                        .clipShape(Capsule())
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(LipslayPalette.coral.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                // 4 Filter Tabs: All | Friends | Public | Invite
                HStack(spacing: 6) {
                    tabButton("All", label: "All (\(deduplicatedContacts.count))")
                    tabButton("Friends", label: "Friends (\(friendsList.count))")
                    tabButton("Public", label: "Public (\(publicDirectory.count))")
                    tabButton("Invite", label: "Invite (\(inviteList.count))")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                if isLoading && deduplicatedContacts.isEmpty && publicDirectory.isEmpty {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if activeList.isEmpty {
                    Spacer()
                    LipslayEmptyState(icon: "person.2", title: "No contacts found", subtitle: "Tap + Add to message any phone number directly.")
                    Spacer()
                } else {
                    List {
                        ForEach(Array(activeList.enumerated()), id: \.offset) { _, person in
                            let uid = person.int("id") != 0 ? person.int("id") : person.int("user_id")
                            let displayName = !person.string("saved_alias").isEmpty
                                ? person.string("saved_alias")
                                : person.string("name", default: "Lipslay Specialist")
                            let role = person.string("role", default: person.string("designation", default: "Contact"))
                            let phone = person.string("phone", default: person.string("mobile"))
                            let avatar = person.string("avatar").isEmpty ? person.string("image") : person.string("avatar")
                            let isFriend = uid > 0 || person.bool("is_registered", default: false)
                            let isPublicTab = (selectedTab == "Public")
                            let alreadyFriend = friendsList.contains { ($0.int("id") != 0 ? $0.int("id") : $0.int("user_id")) == uid }

                            HStack(spacing: 10) {
                                LipslayAsyncImage(path: avatar)
                                    .frame(width: 44, height: 44)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(displayName)
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                        .lineLimit(1)
                                    // LOCK-140 Privacy: NEVER display raw phone numbers for strangers/public profiles
                                    if isFriend {
                                        Text("\(role.capitalized) • Verified on Lipslay")
                                            .font(.labelSmall)
                                            .foregroundColor(LipslayPalette.emerald)
                                            .lineLimit(1)
                                    } else {
                                        Text(phone.isEmpty ? role.capitalized : "\(role.capitalized) • \(phone)")
                                            .font(.labelSmall)
                                            .foregroundColor(LipslayPalette.mute)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                if isFriend {
                                    HStack(spacing: 6) {
                                        if isPublicTab && uid > 0 && !alreadyFriend {
                                            Button {
                                                Task { await addPublicProfileAsFriend(person: person, userId: uid, name: displayName) }
                                            } label: {
                                                Text(addingFriendIds.contains(uid) ? "…" : "+ Friend")
                                                    .font(.system(size: 11, weight: .bold))
                                                    .foregroundColor(LipslayPalette.emerald)
                                                    .padding(.horizontal, 9)
                                                    .padding(.vertical, 6)
                                                    .background(LipslayPalette.emerald.opacity(0.14))
                                                    .clipShape(Capsule())
                                            }
                                            .buttonStyle(.plain)
                                            .disabled(addingFriendIds.contains(uid))
                                        }

                                        Button {
                                            renameInput = displayName
                                            renameTarget = (userId: uid, phone: phone, currentName: displayName)
                                        } label: {
                                            Image(systemName: "pencil")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(LipslayPalette.navBlue)
                                                .frame(width: 28, height: 28)
                                                .background(LipslayPalette.surface2)
                                                .clipShape(Circle())
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            Task { await openCall(userId: uid, name: displayName, avatar: avatar, video: false) }
                                        } label: {
                                            Image(systemName: "phone.fill")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundColor(LipslayPalette.emerald)
                                                .frame(width: 30, height: 30)
                                                .background(LipslayPalette.surface2)
                                                .clipShape(Circle())
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            Task { await openChat(userId: uid, name: displayName, phone: "") }
                                        } label: {
                                            Label("Chat", systemImage: "bubble.left.fill")
                                                .font(.labelMedium)
                                                .foregroundColor(.white)
                                                .padding(.horizontal, 11)
                                                .padding(.vertical, 6)
                                                .background(LipslayPalette.coral)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                } else {
                                    Button {
                                        let encoded = inviteShareText.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                                        let cleanPhone = phone.filter { $0.isNumber || $0 == "+" }
                                        if let url = URL(string: "sms:\(cleanPhone)?body=\(encoded)") {
                                            UIApplication.shared.open(url)
                                        }
                                    } label: {
                                        Text("Invite")
                                            .font(.labelMedium)
                                            .foregroundColor(LipslayPalette.ink)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(LipslayPalette.luxeGoldChampagne)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Contacts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        let status = CNContactStore.authorizationStatus(for: .contacts)
                        if status == .notDetermined && !CustomerContactSyncService.hasAffirmativeConsent {
                            activeSheet = .contactsDisclosure
                        } else if status == .denied || status == .restricted {
                            showContactsSettingsAlert = true
                        } else {
                            Task { await refreshPhonebook() }
                        }
                    } label: {
                        Text(isRefreshing ? "Finding people you know..." : "Refresh")
                            .font(.labelMedium)
                            .foregroundColor(LipslayPalette.coral)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .sheet(item: $activeSheet) { sheet in
                switch sheet {
                case .contactsPrivacy:
                    CustomerContactsPrivacySettingsSheet()
                case .myQr:
                    CustomerMyQrCodeSheet()
                case .contactsDisclosure:
                    CustomerContactsDisclosureSheet(
                        headline: "Find Friends & Earn Rewards",
                        subtitle: "To easily message, call, and invite friends, family, and verified specialists on Lipslay, allow access to your contacts.",
                        bullets: [
                            "Message & call friends and verified specialists you know",
                            "Book for family in 1 tap",
                            "Invite friends with your personal link & earn AED rewards"
                        ],
                        onAllow: {
                            activeSheet = nil
                            Task {
                                let status = CNContactStore.authorizationStatus(for: .contacts)
                                if status == .denied || status == .restricted {
                                    showContactsSettingsAlert = true
                                    return
                                }
                                let granted = await CustomerContactSyncService.requestAccessAfterConsent()
                                if granted {
                                    let localContacts = await CustomerContactSyncService.readLocalDeviceContacts()
                                    if !localContacts.isEmpty {
                                        contacts.append(contentsOf: localContacts)
                                    }
                                    await refreshPhonebook()
                                } else {
                                    let updated = CNContactStore.authorizationStatus(for: .contacts)
                                    if updated == .denied || updated == .restricted {
                                        showContactsSettingsAlert = true
                                    }
                                }
                            }
                        },
                        onSkip: {
                            CustomerContactSyncService.snoozeDisclosure72h()
                            activeSheet = nil
                        }
                    )
                case .addContact:
                    CustomerAddContactSheet { conv in
                        dismiss()
                        onOpenConversation(conv)
                    }
                }
            }
            .alert("Contacts Access Needed", isPresented: $showContactsSettingsAlert) {
                Button("Open iOS Settings") {
                    CustomerContactAutoObserver.openAppSettings()
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for Lipslay.")
            }
            .alert(
                "Rename Saved Friend",
                isPresented: Binding(
                    get: { renameTarget != nil },
                    set: { if !$0 { renameTarget = nil } }
                )
            ) {
                TextField("Alias / Display Name", text: $renameInput)
                Button("Save") {
                    if let target = renameTarget {
                        let newName = renameInput.trimmingCharacters(in: .whitespacesAndNewlines)
                        renameTarget = nil
                        if !newName.isEmpty {
                            Task {
                                let parts = newName.split(separator: " ", maxSplits: 1).map(String.init)
                                _ = try? await api.post("/v1/chat/contacts", [
                                    "first_name": parts.first ?? newName,
                                    "last_name": parts.count > 1 ? parts[1] : "",
                                    "phone": target.phone,
                                    "contact_user_id": target.userId
                                ])
                                api.invalidateMemoryCache(prefix: "/v1/core-chat/contacts-circle")
                                statusBanner = "Renamed to \(newName)"
                                await loadContactsCircleAndDirectory()
                            }
                        }
                    }
                }
                Button("Cancel", role: .cancel) { renameTarget = nil }
            } message: {
                Text("Update how this friend appears in your Lipslay Contacts.")
            }
            .task {
                isLoading = true
                // LOCK-147 Pillar 5: Render cached local device contacts immediately (<50ms) when permitted
                let status = CNContactStore.authorizationStatus(for: .contacts)
                if CustomerContactAutoObserver.isContactsPermissionGranted(status) {
                    let memCached = await DeviceContactsMemoryCache.shared.cachedLipslayJSON()
                    if !memCached.isEmpty {
                        contacts = memCached
                    } else {
                        let localContacts = await CustomerContactSyncService.readLocalDeviceContacts()
                        if !localContacts.isEmpty {
                            contacts = localContacts
                        }
                    }
                } else if status == .notDetermined
                    && !CustomerContactSyncService.hasAffirmativeConsent
                    && !CustomerContactSyncService.isDisclosureSnoozed
                {
                    activeSheet = .contactsDisclosure
                }
                await loadContactsCircleAndDirectory()
                isLoading = false
            }
        }
    }

    private func tabButton(_ id: String, label: String) -> some View {
        let active = selectedTab == id
        return Button {
            selectedTab = id
        } label: {
            Text(label)
                .font(.system(size: 10.5, weight: .bold))
                .foregroundColor(active ? .white : LipslayPalette.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func refreshPhonebook() async {
        isRefreshing = true
        defer { isRefreshing = false }
        let matched = await CustomerContactSyncService.syncDeviceContactsIfPermitted()
        if !matched.isEmpty {
            contacts.append(contentsOf: matched)
        }
        await loadContactsCircleAndDirectory()
    }

    private func loadContactsCircleAndDirectory() async {
        var phoneEntries: [[String: String]] = []
        if CustomerContactAutoObserver.isContactsPermissionGranted()
            && CustomerContactAutoObserver.shared.contactsPrivacyEnabled {
            let deviceEntries = await DeviceContactsMemoryCache.shared.warmIfNeeded(force: false)
            for entry in deviceEntries.prefix(1500) {
                let nm = (entry["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let ph = (entry["phone"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !ph.isEmpty && !ChatInboxView.isCrmBulkContactName(nm) {
                    phoneEntries.append(["name": nm, "phone": ph])
                }
            }
        }

        let circlePayload = Array(phoneEntries.prefix(1500))
        let matchPhones = Array(phoneEntries.prefix(3000)).compactMap { $0["phone"] }

        // Execute contacts-circle and /v1/messenger/contacts/match concurrently with `async let`
        async let circleTask: LipslayJSON? = try? api.post("/v1/core-chat/contacts-circle", [
            "app_type": "customer",
            "contacts": circlePayload
        ])
        async let matchTask: [LipslayJSON] = {
            guard !matchPhones.isEmpty else { return [] }
            var matchedAccum: [LipslayJSON] = []
            let chunkSize = 1500
            for start in stride(from: 0, to: matchPhones.count, by: chunkSize) {
                let end = min(start + chunkSize, matchPhones.count)
                let chunk = Array(matchPhones[start..<end])
                if let matchRes = try? await api.post("/v1/messenger/contacts/match", [
                    "app_type": "customer",
                    "phones": chunk
                ]) {
                    let matchedRows = !matchRes.jsonArray("matches").isEmpty
                        ? matchRes.jsonArray("matches")
                        : matchRes.jsonArray("data")
                    if !matchedRows.isEmpty {
                        matchedAccum.append(contentsOf: matchedRows)
                    }
                }
            }
            return matchedAccum
        }()

        let (circleRes, matchedRows) = await (circleTask, matchTask)
        if let circleRes {
            let d = circleRes.json("data").object != nil ? circleRes.json("data") : circleRes
            let friends = !d.jsonArray("friends").isEmpty ? d.jsonArray("friends") : circleRes.jsonArray("friends")
            let invite = !d.jsonArray("invite").isEmpty ? d.jsonArray("invite") : circleRes.jsonArray("invite")
            let pub = !d.jsonArray("public_directory").isEmpty
                ? d.jsonArray("public_directory")
                : (!d.jsonArray("public_profiles").isEmpty ? d.jsonArray("public_profiles") : d.jsonArray("specialists"))
            if !friends.isEmpty { contacts.append(contentsOf: friends) }
            if !invite.isEmpty { contacts.append(contentsOf: invite) }
            if !pub.isEmpty { publicDirectory = pub }
        }
        if !matchedRows.isEmpty {
            contacts.append(contentsOf: matchedRows)
        }

        async let chatContactsTask: LipslayJSON? = try? api.get("/v1/chat/contacts")
        async let msgContactsTask: LipslayJSON? = try? api.get("/messenger/contacts")
        let (chatContactsRes, msgContactsRes) = await (chatContactsTask, msgContactsTask)
        if let res = chatContactsRes {
            let serverList = res.jsonArray("data").isEmpty ? res.jsonArray("contacts") : res.jsonArray("data")
            contacts.append(contentsOf: serverList)
        }
        if let res = msgContactsRes {
            let msgList = res.jsonArray("contacts").isEmpty ? res.jsonArray("data") : res.jsonArray("contacts")
            contacts.append(contentsOf: msgList)
        }
    }

    private func addPublicProfileAsFriend(person: LipslayJSON, userId: Int, name: String) async {
        guard userId > 0 else { return }
        addingFriendIds.insert(userId)
        defer { addingFriendIds.remove(userId) }
        let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
        let first = parts.first ?? name
        let last = parts.count > 1 ? parts[1] : ""
        do {
            _ = try await api.post("/v1/chat/contacts", [
                "first_name": first,
                "last_name": last,
                "phone": "",
                "contact_user_id": userId
            ])
            var dict = person.object ?? [:]
            dict["id"] = userId
            dict["user_id"] = userId
            dict["is_registered"] = true
            contacts.insert(LipslayJSON(dict), at: 0)
            statusBanner = "✓ \(name) added to Friends!"
        } catch {
            statusBanner = (error as? ApiError)?.message ?? "Unable to add friend right now."
        }
    }

    private func openCall(userId: Int, name: String, avatar: String, video: Bool) async {
        guard userId > 0 else { return }
        if let res = try? await api.post("/messenger/open-user", ["user_id": userId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : (res.json("data").raw != nil ? res.json("data") : res)
            let cuuid = conv.string("uuid").isEmpty ? conv.string("id") : conv.string("uuid")
            if !cuuid.isEmpty {
                await MainActor.run {
                    dismiss()
                    CallCenter.shared.startOutgoingCall(chatUuid: cuuid, peerName: name, peerAvatar: avatar, video: video)
                }
            }
        }
    }

    private func openChat(userId: Int, name: String, phone: String) async {
        if userId > 0, let res = try? await api.post("/messenger/open-user", ["user_id": userId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : (res.json("data").raw != nil ? res.json("data") : res)
            dismiss()
            onOpenConversation(conv)
            return
        }
        if !phone.isEmpty, let res = try? await api.post("/messenger/contacts/check-single", ["identifier": phone, "phone": phone]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : res
            dismiss()
            onOpenConversation(conv)
            return
        }
        dismiss()
        onOpenConversation(LipslayJSON(["id": userId, "uuid": "\(userId)", "name": name, "title": name]))
    }
}

struct CustomerMyQrCodeSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var session = SessionStore.shared
    private let context = CIContext()

    private var qrUrlString: String {
        let uid = session.userId
        if uid > 0 {
            return "https://lipslay.ae/chat/LIPS\(uid)"
        }
        return "https://lipslay.ae"
    }
    @State private var copiedQrLink = false

    private var qrImage: UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(qrUrlString.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                Text(session.name.isEmpty ? "Lipslay Member" : session.name)
                    .font(.headlineSmall)
                    .foregroundColor(LipslayPalette.ink)
                Text("Scan this QR code to open a direct Lipslay chat")
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)

                if let uiImg = qrImage {
                    Image(uiImage: uiImg)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 210, height: 210)
                        .padding(16)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                        .shadow(color: .black.opacity(0.1), radius: 10, y: 4)
                }

                Text(qrUrlString)
                    .font(.caption.monospaced())
                    .foregroundColor(LipslayPalette.navBlue)

                HStack(spacing: 12) {
                    Button {
                        UIPasteboard.general.string = qrUrlString
                        withAnimation(.easeInOut(duration: 0.2)) { copiedQrLink = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            withAnimation(.easeOut(duration: 0.2)) { copiedQrLink = false }
                        }
                    } label: {
                        Label(copiedQrLink ? "Copied!" : "Copy Link", systemImage: copiedQrLink ? "checkmark" : "doc.on.doc")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                            .background(LipslayPalette.surface2)
                            .clipShape(Capsule())
                    }
                    ShareLink(item: qrUrlString) {
                        Label("Share My Chat Link", systemImage: "square.and.arrow.up")
                            .font(.titleSmall)
                            .foregroundColor(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(LipslayPalette.coral)
                            .clipShape(Capsule())
                    }
                }
                Spacer()
            }
            .padding(24)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("My Lipslay QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct CustomerContactsDisclosureSheet: View {
    let headline: String
    let subtitle: String
    let bullets: [String]
    let onAllow: () -> Void
    let onSkip: () -> Void

    @State private var showPrivacySettings = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Spacer()
                ZStack {
                    Circle()
                        .fill(LipslayPalette.coral.opacity(0.14))
                        .frame(width: 72, height: 72)
                    Image(systemName: "person.crop.circle.badge.plus")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundColor(LipslayPalette.coral)
                }

                Text(headline)
                    .font(.headlineSmall)
                    .foregroundColor(LipslayPalette.ink)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.mute)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(bullets, id: \.self) { bullet in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 14))
                                .foregroundColor(LipslayPalette.emerald)
                            Text(bullet)
                                .font(.caption)
                                .foregroundColor(LipslayPalette.ink)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                Text("With your permission, Lipslay securely encrypts and uploads your contact names and phone numbers over HTTPS to lipslay.ae — including when browsing as a guest — strictly to match people you know and verified specialists on Lipslay, enable in-app messaging/calling, and power referral invites you choose to send. Contacts are never sold or shown publicly. Tapping \"Not Now\" keeps the app fully usable without uploading contacts, and you can turn off access or delete uploaded contacts anytime in Contacts & Privacy.")
                    .font(.caption2)
                    .foregroundColor(LipslayPalette.mute)
                    .multilineTextAlignment(.center)

                LipslayPrimaryButton(title: "Continue & Allow Contacts") {
                    onAllow()
                }

                Button("Not Now") {
                    onSkip()
                }
                .font(.labelLarge)
                .foregroundColor(LipslayPalette.mute)

                Button {
                    showPrivacySettings = true
                } label: {
                    Label("Contacts & Privacy", systemImage: "lock.shield")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(LipslayPalette.navBlue)
                }
                Spacer()
            }
            .padding(24)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showPrivacySettings) {
                CustomerContactsPrivacySettingsSheet()
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - + Add Contact Sheet with Country Code Picker & Live Lipslay Directory Check (LOCK-145)

struct CustomerAddContactSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSavedAndOpenChat: (LipslayJSON) -> Void

    @State private var fullName = ""
    @State private var countryCode = "+971"
    @State private var phoneDigits = ""
    @State private var matchedUser: LipslayJSON?
    @State private var isSelfAccount = false
    @State private var privacyBlockedMessage: String? = nil
    @State private var isChecking = false
    @State private var isSaving = false
    @State private var saveError: String? = nil
    @State private var lookupTask: Task<Void, Never>? = nil

    private let api = AppEnvironment.shared.api
    private let countryCodes = ["+971", "+966", "+92", "+91", "+44", "+1"]

    var body: some View {
        NavigationStack {
            Form {
                Section("New Contact Details") {
                    TextField("Full Name", text: $fullName)
                    HStack {
                        Picker("Country", selection: $countryCode) {
                            ForEach(countryCodes, id: \.self) { c in
                                Text(c).tag(c)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 85)

                        TextField("Mobile Number (e.g. 501234567)", text: $phoneDigits)
                            .keyboardType(.phonePad)
                            .onChange(of: phoneDigits) { _, val in
                                scheduleDirectoryCheck(for: val)
                            }
                    }

                    Button {
                        pasteFromClipboard()
                    } label: {
                        Label("Paste Number", systemImage: "doc.on.clipboard")
                            .font(.labelMedium)
                            .foregroundColor(LipslayPalette.navBlue)
                    }
                }

                if isChecking {
                    Section {
                        HStack(spacing: 8) {
                            ProgressView().scaleEffect(0.85)
                            Text("Checking Lipslay directory…")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                } else if isSelfAccount {
                    Section {
                        Label("This belongs to your own Lipslay account.", systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.navBlue)
                    }
                } else if let blocked = privacyBlockedMessage, !blocked.isEmpty {
                    Section {
                        Label(blocked, systemImage: "lock.shield.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.coral)
                    }
                } else if let match = matchedUser {
                    Section("Lipslay Directory Match") {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.seal.fill").foregroundColor(LipslayPalette.emerald)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(match.string("name", default: fullName))
                                    .font(.titleSmall)
                                Text("Registered on Lipslay • Ready for Instant Chat")
                                    .font(.labelSmall)
                                    .foregroundColor(LipslayPalette.emerald)
                            }
                        }
                    }
                }

                if let err = saveError, !err.isEmpty {
                    Section {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.danger)
                    }
                }

                Section {
                    Button {
                        Task { await saveAndStartChat() }
                    } label: {
                        HStack {
                            Spacer()
                            Text(isSaving ? "Saving & Opening Chat…" : "Save & Start Chat")
                                .fontWeight(.bold)
                            Spacer()
                        }
                    }
                    .disabled(phoneDigits.trimmingCharacters(in: .whitespaces).count < 6 || isSaving || isSelfAccount)
                }
            }
            .navigationTitle("Add Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .onDisappear {
                lookupTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func pasteFromClipboard() {
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return
        }
        var digits = raw.filter { $0.isNumber || $0 == "+" }
        if digits.hasPrefix("00") {
            digits = "+" + String(digits.dropFirst(2))
        }
        if digits.hasPrefix("+") {
            if let matchedCode = countryCodes.first(where: { digits.hasPrefix($0) }) {
                countryCode = matchedCode
                phoneDigits = String(digits.dropFirst(matchedCode.count)).filter { $0.isNumber }
            } else {
                phoneDigits = digits.filter { $0.isNumber }
            }
        } else if digits.hasPrefix("05") {
            countryCode = "+971"
            phoneDigits = String(digits.dropFirst()).filter { $0.isNumber }
        } else {
            phoneDigits = digits.filter { $0.isNumber }
        }
        scheduleDirectoryCheck(for: phoneDigits, immediate: true)
    }

    private func scheduleDirectoryCheck(for value: String, immediate: Bool = false) {
        lookupTask?.cancel()
        let cleanDigits = value.filter { $0.isNumber }
        guard cleanDigits.count >= 7 else {
            matchedUser = nil
            isSelfAccount = false
            privacyBlockedMessage = nil
            return
        }
        lookupTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            guard !Task.isCancelled else { return }
            await checkDirectory()
        }
    }

    private func checkDirectory() async {
        let cleanDigits = phoneDigits.filter { $0.isNumber }
        guard cleanDigits.count >= 7 else { return }
        let fullPhone = "\(countryCode)\(cleanDigits)"
        isChecking = true
        defer { isChecking = false }
        if let res = try? await api.post("/v1/messenger/contacts/check-single", [
            "phone": fullPhone,
            "q": fullPhone,
            "identifier": fullPhone
        ]) {
            let root = res.json("data").object != nil ? res.json("data") : res
            isSelfAccount = root.bool("is_self", default: res.bool("is_self"))
            if root.bool("privacy_blocked", default: res.bool("privacy_blocked")) {
                privacyBlockedMessage = root.string("message", default: "This account can only be messaged through Lipslay booking support.")
                matchedUser = nil
                return
            }
            privacyBlockedMessage = nil
            let registered = root.bool("registered", default: res.bool("registered"))
            let userObj = root.json("user").object != nil ? root.json("user") : res.json("user")
            let contactObj = root.json("contact").object != nil ? root.json("contact") : res.json("contact")
            let hasExplicitOnLipslay = contactObj.object?["is_on_lipslay"] != nil
            let isOnLipslay = hasExplicitOnLipslay
                ? contactObj.bool("is_on_lipslay")
                : (userObj.object != nil ? userObj.int("id") > 0 : registered)
            if isOnLipslay && !isSelfAccount {
                matchedUser = userObj
                let dirName = userObj.string("name")
                if fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !dirName.isEmpty {
                    fullName = dirName
                }
            } else {
                matchedUser = nil
            }
        }
    }

    private func saveAndStartChat() async {
        isSaving = true
        saveError = nil
        defer { isSaving = false }
        let cleanDigits = phoneDigits.filter { $0.isNumber }
        let fullPhone = "\(countryCode)\(cleanDigits)"
        let trimmedName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = trimmedName.isEmpty ? (matchedUser?.string("name").isEmpty == false ? matchedUser!.string("name") : fullPhone) : trimmedName
        let nameParts = displayName.split(separator: " ", maxSplits: 1).map(String.init)
        let firstName = nameParts.first ?? displayName
        let lastName = nameParts.count > 1 ? nameParts[1] : ""

        do {
            let saveRes = try await api.post("/v1/chat/contacts", [
                "first_name": firstName,
                "last_name": lastName,
                "phone": fullPhone
            ])
            let saveData = saveRes.json("data").object != nil ? saveRes.json("data") : saveRes
            let conv = saveData.json("conversation").object != nil ? saveData.json("conversation") : saveRes.json("conversation")
            let convUuid = !saveData.string("conversation_uuid").isEmpty
                ? saveData.string("conversation_uuid")
                : (!conv.string("uuid").isEmpty ? conv.string("uuid") : saveRes.string("conversation_uuid"))
            if conv.object != nil {
                onSavedAndOpenChat(conv)
                return
            }
            if !convUuid.isEmpty {
                onSavedAndOpenChat(LipslayJSON(["id": convUuid, "uuid": convUuid, "name": displayName, "title": displayName]))
                return
            }
        } catch let apiErr as ApiError {
            if apiErr.code == 403 {
                saveError = apiErr.message
                return
            }
        } catch {
            // Fall through to direct open fallback
        }

        let uid = matchedUser?.int("id") ?? matchedUser?.int("user_id") ?? 0
        if uid > 0, let res = try? await api.post("/messenger/open-user", ["user_id": uid]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : res
            onSavedAndOpenChat(conv)
            return
        }
        onSavedAndOpenChat(LipslayJSON(["name": displayName, "phone": fullPhone]))
    }
}

// MARK: - Create Group + 50% OFF Broadcast & Promotion Studio Sheet (LOCK-147 Pillars 1 & 5)

struct BroadcastBoostPlan: Identifiable {
    let id: String
    let title: String
    let credits: Int
    let originalAed: String
    let discountedAed: String
    let badge: String

    static let allPlans: [BroadcastBoostPlan] = [
        BroadcastBoostPlan(
            id: "boost_1k",
            title: "Starter Broadcast Boost (1,000 Credits)",
            credits: 1000,
            originalAed: "AED 49",
            discountedAed: "24.50",
            badge: "STARTER · 🔥 50% OFF LIMITED OFFER"
        ),
        BroadcastBoostPlan(
            id: "boost_5k",
            title: "Growth Promo Campaign (5,000 Credits)",
            credits: 5000,
            originalAed: "AED 149",
            discountedAed: "74.50",
            badge: "MOST POPULAR · 🔥 50% OFF LIMITED OFFER"
        ),
        BroadcastBoostPlan(
            id: "boost_25k",
            title: "Royal Enterprise Mega Blast (25,000 Credits)",
            credits: 25000,
            originalAed: "AED 499",
            discountedAed: "249.50",
            badge: "ENTERPRISE VIP · 🔥 50% OFF LIMITED OFFER"
        )
    ]
}

struct CustomerNewGroupSheet: View {
    @Environment(\.dismiss) private var dismiss
    var isBroadcast: Bool = false
    let onCreated: (LipslayJSON) -> Void

    @State private var name = ""
    @State private var memberSearch = ""
    @State private var roleFilter = "All"
    @State private var rangeFrom = "1"
    @State private var rangeTo = "50"
    @State private var contacts: [LipslayJSON] = []
    @State private var selectedIds: Set<Int> = []
    @State private var isSaving = false

    // LOCK-147 Pillar 1: Wallet Recharge + 50% OFF Broadcast Packages + In-App Checkout
    @State private var walletBalanceAed: String = "0.00"
    @State private var rechargeAmount = "100"
    @State private var rechargeMethod = "card"
    @State private var isRecharging = false
    @State private var statusBanner: String?
    @State private var checkoutPlan: BroadcastBoostPlan?
    @State private var checkoutMethod = "wallet"
    @State private var isPurchasingPlan = false
    @State private var showRealTopUpSheet = false
    @State private var errorBanner: String?

    private let api = AppEnvironment.shared.api

    private var filteredContacts: [LipslayJSON] {
        contacts.filter { c in
            let cName = c.string("name", default: "Lipslay User")
            let cPhone = c.string("phone", default: c.string("mobile"))
            let cRole = c.string("role", default: "Customer")
            let matchesQuery = memberSearch.isEmpty ||
                cName.localizedCaseInsensitiveContains(memberSearch) ||
                cPhone.localizedCaseInsensitiveContains(memberSearch)
            let matchesRole = roleFilter == "All" || cRole.localizedCaseInsensitiveContains(roleFilter)
            return matchesQuery && matchesRole
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let banner = statusBanner {
                        Text(banner)
                            .font(.labelMedium)
                            .foregroundColor(LipslayPalette.emerald)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LipslayPalette.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let err = errorBanner {
                        Text(err)
                            .font(.labelMedium)
                            .foregroundColor(LipslayPalette.danger)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LipslayPalette.danger.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if isBroadcast {
                        broadcastStudioSection
                    }

                    TextField(isBroadcast ? "Broadcast Campaign Name" : "Group Name", text: $name)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    // Search Bar + Range Selector (LOCK-147 Pillar 5)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                        TextField("Search members by name or phone…", text: $memberSearch)
                            .textInputAutocapitalization(.never)
                    }
                    .padding(10)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Button("Select All") {
                                for c in filteredContacts {
                                    let uid = c.int("id") != 0 ? c.int("id") : c.int("user_id")
                                    if uid > 0 { selectedIds.insert(uid) }
                                }
                            }
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(LipslayPalette.navBlue).foregroundColor(.white).clipShape(Capsule())

                            Button("Clear") { selectedIds.removeAll() }
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(LipslayPalette.surface2).foregroundColor(LipslayPalette.ink).clipShape(Capsule())

                            ForEach(["All", "Staff", "Customer", "Driver"], id: \.self) { rf in
                                Button(rf) { roleFilter = rf }
                                    .font(.system(size: 11, weight: .bold))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(roleFilter == rf ? LipslayPalette.coral : LipslayPalette.surface2)
                                    .foregroundColor(roleFilter == rf ? .white : LipslayPalette.ink)
                                    .clipShape(Capsule())
                            }
                        }
                    }

                    HStack(spacing: 6) {
                        Text("Range:")
                            .font(.labelSmall)
                            .foregroundColor(LipslayPalette.mute)
                        TextField("From", text: $rangeFrom)
                            .keyboardType(.numberPad)
                            .frame(width: 52)
                            .padding(6)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Text("to")
                            .font(.labelSmall)
                            .foregroundColor(LipslayPalette.mute)
                        TextField("To", text: $rangeTo)
                            .keyboardType(.numberPad)
                            .frame(width: 52)
                            .padding(6)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Button {
                            let f = max(1, Int(rangeFrom) ?? 1)
                            let t = max(f, Int(rangeTo) ?? 50)
                            for (idx, c) in filteredContacts.enumerated() {
                                let pos = idx + 1
                                if pos >= f && pos <= t {
                                    let uid = c.int("id") != 0 ? c.int("id") : c.int("user_id")
                                    if uid > 0 { selectedIds.insert(uid) }
                                }
                            }
                        } label: {
                            Text("🔢 Select Range")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(Color(hex: 0x059669))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        Spacer()
                    }

                    LazyVStack(spacing: 6) {
                        ForEach(Array(filteredContacts.enumerated()), id: \.offset) { _, c in
                            let uid = c.int("id") != 0 ? c.int("id") : c.int("user_id")
                            let cName = c.string("name", default: "Lipslay User")
                            let selected = selectedIds.contains(uid)
                            Button {
                                if selected { selectedIds.remove(uid) } else if uid > 0 { selectedIds.insert(uid) }
                            } label: {
                                HStack {
                                    LipslayAsyncImage(path: c.string("avatar"))
                                        .frame(width: 36, height: 36)
                                        .clipShape(Circle())
                                    Text(cName).foregroundColor(LipslayPalette.ink)
                                    Spacer()
                                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(selected ? LipslayPalette.coral : LipslayPalette.subtle)
                                }
                                .padding(8)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    LipslayPrimaryButton(title: "Create \(isBroadcast ? "Broadcast" : "Group") (\(selectedIds.count))", busy: isSaving) {
                        Task {
                            isSaving = true
                            let path = isBroadcast ? "/messenger/broadcasts" : "/messenger/groups"
                            let ids = Array(selectedIds)
                            var payload: [String: Any] = ["name": name]
                            if isBroadcast {
                                payload["recipient_ids"] = ids
                                payload["member_ids"] = ids
                            } else {
                                payload["member_ids"] = ids
                            }
                            if let res = try? await api.post(path, payload) {
                                let conv = res.json("conversation").raw != nil
                                    ? res.json("conversation")
                                    : (res.json("broadcast").raw != nil ? res.json("broadcast") : res)
                                isSaving = false
                                dismiss()
                                onCreated(conv)
                            } else {
                                isSaving = false
                            }
                        }
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(isBroadcast ? "Broadcast & Promotion Studio" : "Create Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
            .sheet(item: $checkoutPlan) { plan in
                broadcastPlanCheckoutSheet(plan: plan)
            }
            .sheet(isPresented: $showRealTopUpSheet, onDismiss: {
                Task { await refreshStudioWalletBalance() }
            }) {
                TopUpSheet(initialAmount: Double(rechargeAmount) ?? 100)
            }
            .task {
                if let res = try? await api.get("/v1/chat/contacts") {
                    contacts = res.jsonArray("data").isEmpty ? res.jsonArray("contacts") : res.jsonArray("data")
                }
                await refreshStudioWalletBalance()
            }
        }
    }

    private func refreshStudioWalletBalance() async {
        if let w = try? await api.get("/account/wallet") {
            let bal = WalletBalance.fromBalanceObject(w)
            walletBalanceAed = Money.format(bal.balance)
        } else if let balObj = try? await api.get("/wallet/balance") {
            let bal = WalletBalance.fromBalanceObject(balObj)
            walletBalanceAed = Money.format(bal.balance)
        }
    }

    // MARK: - 50% OFF Broadcast Packages + Custom Wallet Recharge (AED 10 – 50,000)

    private var broadcastStudioSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("📢 Broadcast & Promotion Studio")
                    .font(.titleSmall)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text("Wallet: AED \(walletBalanceAed)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Color(hex: 0x047857))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color(hex: 0xECFDF5))
                    .clipShape(Capsule())
            }

            // Custom Wallet Recharge Box (AED 10 – 50,000)
            VStack(alignment: .leading, spacing: 8) {
                Text("💳 Instant Wallet Recharge (AED 10 – 50,000)")
                    .font(.labelLarge)
                    .foregroundColor(LipslayPalette.ink)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(["25", "50", "100", "250", "500"], id: \.self) { preset in
                            Button("AED \(preset)") { rechargeAmount = preset }
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(rechargeAmount == preset ? LipslayPalette.navBlue : LipslayPalette.pageBg)
                                .foregroundColor(rechargeAmount == preset ? .white : LipslayPalette.ink)
                                .clipShape(Capsule())
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Custom AED (10 - 50000)", text: $rechargeAmount)
                        .keyboardType(.decimalPad)
                        .padding(10)
                        .background(LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 8))

                    Button {
                        Task { await performWalletTopUp() }
                    } label: {
                        Text(isRecharging ? "Adding…" : "+ Top Up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(Color(hex: 0x059669))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .disabled(isRecharging)
                }
            }
            .padding(12)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            if AppConfig.APPLE_SDK_ENABLED {
                // 3 Broadcast Boost Packages (50% OFF Limited Offer)
                ForEach(BroadcastBoostPlan.allPlans) { plan in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(plan.badge)
                            .font(.system(size: 9.5, weight: .heavy))
                            .foregroundColor(Color(hex: 0xE11D48))
                        HStack {
                            Text(plan.title)
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            Text(plan.originalAed)
                                .font(.labelSmall)
                                .strikethrough()
                                .foregroundColor(LipslayPalette.mute)
                            Text("AED \(plan.discountedAed)")
                                .font(.system(size: 14, weight: .heavy))
                                .foregroundColor(Color(hex: 0x059669))
                        }
                        Button {
                            checkoutPlan = plan
                        } label: {
                            Text("Activate 50% OFF Package — AED \(plan.discountedAed)")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(Color(hex: 0xE11D48))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            } else {
                Text("Select recipients below to create your broadcast list.")
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
            }
        }
    }

    private func performWalletTopUp() async {
        statusBanner = nil
        errorBanner = nil
        let amt = Double(rechargeAmount) ?? 0
        guard amt >= 10 && amt <= 50000 else {
            errorBanner = "Please enter an amount between AED 10 and AED 50,000."
            return
        }
        showRealTopUpSheet = true
    }

    private func broadcastPlanCheckoutSheet(plan: BroadcastBoostPlan) -> some View {
        UniversalCheckoutSheet(
            title: plan.title,
            subtitle: "\(plan.credits) Broadcast Credits • 50% OFF Promotional Package",
            totalAmount: Double(plan.discountedAed) ?? 24.50,
            purpose: "broadcast_\(plan.id)",
            allowWalletDirect: true,
            onSuccess: { completion in
                Task {
                    isPurchasingPlan = true
                    statusBanner = nil
                    errorBanner = nil
                    let effectiveMethod = completion.backendPaymentMethod // "wallet" or "stripe"
                    var reqBody: [String: Any] = [
                        "plan_id": plan.id,
                        "credits": plan.credits,
                        "amount": Double(plan.discountedAed) ?? 24.50,
                        "payment_method": effectiveMethod
                    ]
                    if let pi = completion.paymentIntentId, !pi.isEmpty {
                        reqBody["payment_intent_id"] = pi
                    }
                    if let sid = completion.sessionId, !sid.isEmpty {
                        reqBody["session_id"] = sid
                    }
                    do {
                        do {
                            _ = try await api.post("/v1/broadcast/purchase", reqBody)
                        } catch {
                            _ = try await api.post("/messenger/broadcasts/buy-plan", reqBody)
                        }
                        await refreshStudioWalletBalance()
                        isPurchasingPlan = false
                        checkoutPlan = nil
                        statusBanner = "🎉 \(plan.title) activated!"
                    } catch {
                        isPurchasingPlan = false
                        checkoutPlan = nil
                        errorBanner = (error as? ApiError)?.message ?? "Unable to activate broadcast package."
                    }
                }
            },
            onCancel: {
                checkoutPlan = nil
            }
        )
    }
}

extension LipslayJSON {
    var stableInboxRowId: String {
        let idStr = string("id")
        let uuidStr = string("uuid")
        if !idStr.isEmpty && !uuidStr.isEmpty { return "\(idStr)_\(uuidStr)" }
        if !uuidStr.isEmpty { return uuidStr }
        if !idStr.isEmpty { return idStr }
        let peerId = json("peer").int("id", default: int("peer_id"))
        if peerId > 0 { return "peer_\(peerId)" }
        return "\(string("name"))_\(string("title"))"
    }
}

// MARK: - 3-Sponsor Official Showcase Models & Detail Modal (`HomeView` + `ChatInboxView` Bento)

struct BentoSponsorShowcaseItem: Identifiable {
    let id: String
    let name: String
    let initials: String
    let roleBadge: String
    let tagline: String
    let fullBio: String
    let highlights: [String]

    static let officialSponsors: [BentoSponsorShowcaseItem] = []
}

struct BentoSponsorDetailSheet: View {
    let sponsor: BentoSponsorShowcaseItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Circle()
                        .fill(LipslayGradients.luxeGold)
                        .frame(width: 78, height: 78)
                        .overlay(
                            Text(sponsor.initials)
                                .font(.system(size: 26, weight: .heavy))
                                .foregroundColor(.black)
                        )
                        .padding(.top, 8)

                    VStack(spacing: 6) {
                        Text(sponsor.name)
                            .font(.headlineSmall)
                            .foregroundColor(LipslayPalette.ink)
                        Text(sponsor.roleBadge.uppercased())
                            .font(.caption.weight(.heavy))
                            .foregroundColor(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(LipslayPalette.luxeGoldChampagne)
                            .clipShape(Capsule())
                    }

                    Text(sponsor.fullBio)
                        .font(.bodyMedium)
                        .foregroundColor(LipslayPalette.body)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Key Contributions")
                            .font(.titleSmall)
                            .foregroundColor(LipslayPalette.ink)
                        ForEach(sponsor.highlights, id: \.self) { point in
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundColor(LipslayPalette.emerald)
                                Text(point)
                                    .font(.bodySmall)
                                    .foregroundColor(LipslayPalette.ink)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Official Sponsor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Starred Messages Screen (`StarredMessagesScreen.kt` Parity)

enum CustomerStarredStore {
    private static let key = "lipslay_customer_starred_messages_v1"

    struct Entry: Codable, Identifiable, Equatable {
        let id: String // messageUuid
        let conversationUuid: String
        let senderName: String
        let body: String
        let createdAt: String
    }

    static func all() -> [Entry] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([Entry].self, from: data) else {
            return []
        }
        return list
    }

    static func isStarred(_ messageId: String) -> Bool {
        guard !messageId.isEmpty else { return false }
        return all().contains(where: { $0.id == messageId })
    }

    @discardableResult
    static func toggle(_ entry: Entry) -> Bool {
        var current = all()
        if let idx = current.firstIndex(where: { $0.id == entry.id }) {
            current.remove(at: idx)
            save(current)
            return false
        } else {
            current.insert(entry, at: 0)
            save(current)
            return true
        }
    }

    static func remove(_ messageId: String) {
        let filtered = all().filter { $0.id != messageId }
        save(filtered)
    }

    private static func save(_ list: [Entry]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

struct StarredMessagesView: View {
    let onOpenThread: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var items: [CustomerStarredStore.Entry] = CustomerStarredStore.all()
    @State private var isLoading = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty && !isLoading {
                    LipslayEmptyState(
                        icon: "star.slash",
                        title: "No starred messages yet",
                        subtitle: "Long-press any message in a chat thread and tap Star Message to bookmark important booking details or addresses."
                    )
                } else {
                    List {
                        ForEach(items) { item in
                            Button {
                                guard !item.conversationUuid.isEmpty else { return }
                                onOpenThread(item.conversationUuid, item.senderName)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Image(systemName: "star.fill")
                                            .font(.caption)
                                            .foregroundColor(LipslayPalette.starGold)
                                        Text(item.senderName)
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(LipslayPalette.ink)
                                        Spacer()
                                        Text(item.createdAt)
                                            .font(.caption2)
                                            .foregroundColor(LipslayPalette.mute)
                                    }
                                    Text(item.body)
                                        .font(.bodySmall)
                                        .foregroundColor(LipslayPalette.body)
                                        .lineLimit(3)
                                }
                                .padding(.vertical, 4)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    CustomerStarredStore.remove(item.id)
                                    items = CustomerStarredStore.all()
                                    if !item.conversationUuid.isEmpty {
                                        Task {
                                            _ = try? await api.post("/messenger/conversations/\(item.conversationUuid)/messages/\(item.id)/star", ["starred": false])
                                        }
                                    }
                                } label: {
                                    Label("Unstar", systemImage: "star.slash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Starred Messages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                if let res = try? await api.get("/messenger/starred") {
                    let arr = !res.jsonArray("messages").isEmpty ? res.jsonArray("messages") : res.jsonArray("data")
                    var merged = CustomerStarredStore.all()
                    for m in arr {
                        let mid = m.string("uuid").isEmpty ? m.string("id") : m.string("uuid")
                        guard !mid.isEmpty, !merged.contains(where: { $0.id == mid }) else { continue }
                        merged.append(
                            CustomerStarredStore.Entry(
                                id: mid,
                                conversationUuid: m.string("conversation_uuid", default: m.string("chat_uuid")),
                                senderName: m.string("sender_name", default: m.json("sender").string("name", default: "Lipslay Chat")),
                                body: m.string("body", default: m.string("message")),
                                createdAt: m.string("created_at_human", default: m.string("created_at"))
                            )
                        )
                    }
                    items = merged
                }
                isLoading = false
            }
        }
    }
}

// MARK: - AI Concierge Inbox Prompt Pill Bar & Pinned #1 Card

struct ChatInboxAiPromptBarView: View {
    let onSubmitPrompt: (String) -> Void
    @State private var promptText: String = ""

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(
                    LinearGradient(
                        colors: [Color(hex: 0x7C3AED), LipslayPalette.coral],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            TextField("Ask Lipslay AI or search services...", text: $promptText)
                .font(.system(size: 13.5))
                .textFieldStyle(.plain)
                .submitLabel(.send)
                .onSubmit {
                    let clean = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                    promptText = ""
                    onSubmitPrompt(clean)
                }

            Button {
                let clean = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                promptText = ""
                onSubmitPrompt(clean)
            } label: {
                Text("✨ Ask")
                    .font(.system(size: 11.5, weight: .heavy))
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(
                        LinearGradient(
                            colors: [Color(hex: 0x7C3AED), LipslayPalette.coral],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .frame(height: 42)
        .background(LipslayPalette.surface2)
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(Color(hex: 0x7C3AED).opacity(0.32), lineWidth: 1)
        )
    }
}

struct PinnedAiConciergeInboxCard: View {
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x7C3AED), LipslayPalette.coral],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 50, height: 50)
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundColor(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text("✨ Lipslay AI Concierge")
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(LipslayPalette.ink)
                        .lineLimit(1)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color(hex: 0x2563EB))
                    Spacer()
                    HStack(spacing: 3) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundColor(Color(hex: 0x7C3AED))
                        Text("#1 AI")
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(Color(hex: 0x7C3AED))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color(hex: 0x7C3AED).opacity(0.12))
                    .clipShape(Capsule())
                }

                Text("Tap for Salon, Nails, Spa & Services near you")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(LipslayPalette.mute)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 70)
        .background(Color(hex: 0x7C3AED).opacity(0.04))
    }
}
