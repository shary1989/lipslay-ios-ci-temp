import SwiftUI
import PhotosUI
import Contacts
import CoreImage.CIFilterBuiltins
import SafariServices

/// "Me" profile screen (`ProfileScreen.kt` + `AccountScreens.kt` parity):
///  - Avatar upload + `+ Story` 24h status uploader button (`CustomerPostStatusSheet`)
///  - Creator 4-stat bar with tappable `Followers` & `Following` modal sheets
///  - 3-Tab Media Grid (`🎬 My Reels | 📸 Photos | 🔖 Saved`)
///  - `EditProfileAccountView` using `PATCH /account/me` (with `PUT` fallback)
struct ProfileView: View {
    var embeddedInNavigationStack: Bool = false

    @ObservedObject private var session = SessionStore.shared
    @ObservedObject private var biometric = BiometricService.shared
    @ObservedObject private var theme = ThemeManager.shared
    @ObservedObject private var contactObserver = CustomerContactAutoObserver.shared

    @State private var walletBalance: String = ""
    @State private var postsCount: Int = 0
    @State private var followersCount: Int = 0
    @State private var followingCount: Int = 0
    @State private var likesCount: Int = 0
    @State private var affiliateCode: String = ""
    @State private var cloudSpaceUsedBytes: Int64? = nil
    @State private var cloudSpaceQuotaBytes: Int64? = nil

    // 3-Tab Profile Media Grid State (`0 = 🎬 My Reels`, `1 = 📸 Photos`, `2 = 🔖 Saved`)
    @State private var mediaGridTab: Int = 0
    @State private var myReelPosts: [CreatorMediaPost] = []
    @State private var myPhotoPosts: [CreatorMediaPost] = []
    @State private var mySavedPosts: [CreatorMediaPost] = []
    @State private var previewMediaItem: SocialMediaPreviewItem?

    // Tappable Followers / Following Sheet State
    @State private var followModalKind: String?
    @State private var followModalUsers: [SocialFollowUserItem] = []

    @State private var avatarPickerItem: PhotosPickerItem?
    @State private var isUploadingAvatar = false
    @State private var showStoryUploader = false
    @State private var showQrSheet = false
    @State private var showBadgeStore = false
    @State private var showMultiVendorBag = false
    @State private var showHamsafar = false
    @State private var showRewardsHub = false
    @State private var showShop = false
    @State private var showPostTask = false
    @State private var showChangePasswordSheet = false
    @State private var showContactsPrivacySheet = false
    @State private var showAddAccountLoginSheet = false
    @State private var switchingSavedAccountId: Int? = nil
    @State private var profileStatusMessage: String?

    // Chat Notification Toggle State (logged-in only)
    @State private var chatNotifyEnabled: Bool = true
    @State private var isUpdatingChatNotify: Bool = false
    @State private var chatNotifyError: String?

    // Help & Legal Section State (guests + logged-in)
    @State private var legalPages: [LegalPageItem] = Self.fallbackLegalPages
    @State private var isLoadingLegal: Bool = false
    @State private var activeLegalTarget: LegalSafariTarget?

    private static let fallbackLegalPages: [LegalPageItem] = [
        LegalPageItem(label: "Terms & Conditions", path: "/termsCondition"),
        LegalPageItem(label: "Privacy Policy", path: "/privacyPolicy"),
        LegalPageItem(label: "FAQ", path: "/siteFAQs"),
        LegalPageItem(label: "Contact Us", path: "/contactUs"),
        LegalPageItem(label: "About Us", path: "/aboutUs")
    ]

    private let api = AppEnvironment.shared.api
    private let gridCols = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    private var activeGridItems: [CreatorMediaPost] {
        switch mediaGridTab {
        case 0: return myReelPosts
        case 1: return myPhotoPosts
        default: return mySavedPosts
        }
    }

    var body: some View {
        if embeddedInNavigationStack {
            rootContent
        } else {
            NavigationStack {
                rootContent
            }
        }
    }

    private var rootContent: some View {
        ScrollView {
                VStack(spacing: 16) {
                    // Header Profile Summary Card + Avatar Upload + `+ Story` Uploader
                    HStack(spacing: 14) {
                        PhotosPicker(selection: $avatarPickerItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                let cleanAvatar = session.avatar.trimmingCharacters(in: .whitespacesAndNewlines)
                                let hasCustomAvatar = !cleanAvatar.isEmpty
                                    && !cleanAvatar.lowercased().contains("default.png")
                                    && !cleanAvatar.lowercased().contains("logo.svg")
                                if hasCustomAvatar {
                                    LipslayAsyncImage(path: cleanAvatar)
                                        .frame(width: 68, height: 68)
                                        .clipShape(Circle())
                                        .overlay(Circle().stroke(LipslayPalette.luxeGold, lineWidth: 1.5))
                                } else {
                                    ZStack {
                                        Circle()
                                            .fill(
                                                LinearGradient(
                                                    colors: [Color(red: 0.88, green: 0.11, blue: 0.28), Color(red: 0.58, green: 0.20, blue: 0.92)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                            )
                                            .frame(width: 68, height: 68)
                                        Text(String((session.name.isEmpty ? "LV" : session.name).prefix(2)).uppercased())
                                            .font(.headlineSmall)
                                            .foregroundColor(.white)
                                    }
                                    .overlay(Circle().stroke(LipslayPalette.luxeGold, lineWidth: 1.5))
                                }

                                if session.isLoggedIn {
                                    ZStack {
                                        Circle().fill(LipslayPalette.coral).frame(width: 22, height: 22)
                                        if isUploadingAvatar {
                                            ProgressView().scaleEffect(0.6).tint(.white)
                                        } else {
                                            Image(systemName: "camera.fill")
                                                .font(.system(size: 10, weight: .bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                            }
                        }
                        .disabled(!session.isLoggedIn)
                        .onChange(of: avatarPickerItem) { _, item in
                            guard let item else { return }
                            Task { await uploadNewAvatar(item) }
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.name.isEmpty ? "Lipslay VIP Guest" : session.name)
                                .font(.headlineSmall)
                                .foregroundColor(LipslayPalette.ink)
                            if !session.email.isEmpty {
                                Text(session.email).font(.bodySmall).foregroundColor(LipslayPalette.mute)
                            }
                            if !session.phone.isEmpty {
                                Text("📞 \(session.phone)").font(.bodySmall).foregroundColor(LipslayPalette.mute)
                            }
                            Text("📍 \(session.selectedCityDisplayName), UAE")
                                .font(.labelMedium)
                                .foregroundColor(LipslayPalette.coral)
                        }
                        Spacer()
                        if session.isLoggedIn {
                            VStack(spacing: 8) {
                                Button {
                                    showStoryUploader = true
                                } label: {
                                    HStack(spacing: 3) {
                                        Image(systemName: "plus.circle.fill")
                                        Text("Story")
                                    }
                                    .font(.caption2.weight(.heavy))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(LipslayPalette.coral)
                                    .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                NavigationLink {
                                    EditProfileAccountView()
                                } label: {
                                    Image(systemName: "pencil.circle.fill")
                                        .font(.title3)
                                        .foregroundColor(LipslayPalette.navBlue)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)

                    // Creator 4-Stat Bar (with Tappable Followers & Following Modals!)
                    if session.isLoggedIn {
                        HStack(spacing: 0) {
                            creatorStatCell("\(postsCount)", "Posts")

                            Button {
                                Task { await openFollowModal(kind: "followers") }
                            } label: {
                                creatorStatCell("\(followersCount)", "Followers")
                            }
                            .buttonStyle(.plain)

                            Button {
                                Task { await openFollowModal(kind: "following") }
                            } label: {
                                creatorStatCell("\(followingCount)", "Following")
                            }
                            .buttonStyle(.plain)

                            creatorStatCell("\(likesCount)", "Likes")

                            NavigationLink {
                                UserSocialProfileView(userId: session.userId, initialName: session.name)
                            } label: {
                                Text("Social")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .padding(.horizontal, 20)

                        // 3-Tab Media Grid (`🎬 My Reels | 📸 Photos | 🔖 Saved`)
                        VStack(spacing: 10) {
                            HStack(spacing: 0) {
                                profileGridTabBtn(0, "🎬 My Reels")
                                profileGridTabBtn(1, "📸 Photos")
                                profileGridTabBtn(2, "🔖 Saved")
                            }
                            .padding(4)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                            if activeGridItems.isEmpty {
                                Text(
                                    mediaGridTab == 0
                                        ? "No reels published yet — tap Reels tab to create your first video."
                                        : (mediaGridTab == 1 ? "No photo posts yet — tap + Story above to share." : "No saved looks or reels yet.")
                                )
                                .font(.caption)
                                .foregroundStyle(LipslayPalette.mute)
                                .padding(.vertical, 12)
                            } else {
                                LazyVGrid(columns: gridCols, spacing: 4) {
                                    ForEach(activeGridItems.prefix(9)) { post in
                                        let isVid = post.mediaType.lowercased() == "video" || post.mediaUrl.lowercased().hasSuffix(".mp4")
                                        Button {
                                            let url = post.mediaUrl.isEmpty ? post.thumbUrl : post.mediaUrl
                                            guard !url.isEmpty else { return }
                                            previewMediaItem = SocialMediaPreviewItem(
                                                url: url,
                                                title: post.caption.isEmpty ? "My Media" : post.caption,
                                                isVideo: isVid
                                            )
                                        } label: {
                                            ZStack(alignment: .bottomLeading) {
                                                LipslayAsyncImage(path: post.thumbUrl.isEmpty ? post.mediaUrl : post.thumbUrl)
                                                    .frame(height: 118)
                                                    .frame(maxWidth: .infinity)
                                                    .clipped()
                                                HStack(spacing: 3) {
                                                    Image(systemName: isVid ? "play.fill" : "heart.fill")
                                                        .font(.system(size: 9))
                                                    Text("\(max(post.viewCount, post.likeCount))")
                                                        .font(.system(size: 10, weight: .bold))
                                                }
                                                .foregroundColor(.white)
                                                .padding(5)
                                            }
                                            .background(LipslayPalette.surface2)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                    }

                    // 1 GB Personal Cloud Space Card (`LOCK-220` — strictly real API bytes, zero fake values)
                    if session.isLoggedIn,
                       let usedBytes = cloudSpaceUsedBytes,
                       let quotaBytes = cloudSpaceQuotaBytes,
                       quotaBytes > 0 {
                        let usedStr = ByteCountFormatter.string(fromByteCount: max(0, usedBytes), countStyle: .file)
                        let quotaStr = ByteCountFormatter.string(fromByteCount: quotaBytes, countStyle: .file)
                        let ratio = min(1.0, max(0.0, Double(usedBytes) / Double(quotaBytes)))
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Image(systemName: "icloud.fill")
                                    .font(.system(size: 18, weight: .semibold))
                                    .foregroundColor(LipslayPalette.navBlue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Personal Cloud Space")
                                        .font(.titleSmall)
                                        .foregroundColor(LipslayPalette.ink)
                                    Text("Chat media, voice notes & encrypted Vault storage")
                                        .font(.caption2)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                Spacer()
                                Text("\(usedStr) / \(quotaStr)")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(ratio > 0.85 ? LipslayPalette.danger : LipslayPalette.emerald)
                            }
                            ProgressView(value: ratio)
                                .tint(ratio > 0.85 ? LipslayPalette.danger : LipslayPalette.emerald)
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .padding(.horizontal, 20)
                    }

                    // Multi-Account Switcher Card (`LOCK-202` — Keychain-backed, non-driver guarded)
                    if session.isLoggedIn || !session.switchableAccounts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Label("Accounts on This iPhone", systemImage: "person.2.circle.fill")
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.ink)
                                Spacer()
                                Button {
                                    AppEnvironment.shared.auth.prepareForAddingAnotherAccount()
                                    showAddAccountLoginSheet = true
                                } label: {
                                    Label("Add Account", systemImage: "plus.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(LipslayPalette.coral)
                                }
                                .buttonStyle(.plain)
                            }

                            ForEach(session.switchableAccounts) { acct in
                                let isCurrent = session.isLoggedIn && acct.userId == session.userId
                                HStack(spacing: 10) {
                                    ZStack {
                                        Circle()
                                            .fill((isCurrent ? LipslayPalette.emerald : LipslayPalette.coral).opacity(0.14))
                                            .frame(width: 36, height: 36)
                                        Text(String((acct.name.isEmpty ? "L" : acct.name).prefix(1)).uppercased())
                                            .font(.system(size: 14, weight: .heavy))
                                            .foregroundColor(isCurrent ? LipslayPalette.emerald : LipslayPalette.coral)
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(acct.name)
                                            .font(.bodySmall.weight(.bold))
                                            .foregroundColor(LipslayPalette.ink)
                                            .lineLimit(1)
                                        Text(acct.displaySubtitle)
                                            .font(.caption2)
                                            .foregroundColor(LipslayPalette.mute)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if isCurrent {
                                        Text("ACTIVE")
                                            .font(.system(size: 9.5, weight: .heavy))
                                            .foregroundColor(LipslayPalette.emerald)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(LipslayPalette.emerald.opacity(0.14))
                                            .clipShape(Capsule())
                                    } else {
                                        Button {
                                            Task { await switchProfileAccount(acct) }
                                        } label: {
                                            if switchingSavedAccountId == acct.userId {
                                                ProgressView().scaleEffect(0.75)
                                            } else {
                                                Text("Switch")
                                                    .font(.caption.weight(.bold))
                                                    .foregroundColor(.white)
                                                    .padding(.horizontal, 11)
                                                    .padding(.vertical, 5)
                                                    .background(LipslayPalette.coral)
                                                    .clipShape(Capsule())
                                            }
                                        }
                                        .buttonStyle(.plain)
                                        .disabled(switchingSavedAccountId != nil)

                                        Button {
                                            session.removeSavedAccount(userId: acct.userId)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption)
                                                .foregroundColor(LipslayPalette.mute)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Remove saved account \(acct.name)")
                                    }
                                }
                                .padding(8)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .padding(.horizontal, 20)
                    }

                    // Affiliate Share & QR Card
                    if session.isLoggedIn {
                        HStack(spacing: 12) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.title2)
                                .foregroundStyle(LipslayPalette.atelierGoldAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Invite & Earn 25% Partner Rewards")
                                    .font(.titleSmall)
                                    .foregroundStyle(LipslayPalette.ink)
                                Text(affiliateCode.isEmpty ? "Share your personal UAE invite QR & link" : "Referral Code: \(affiliateCode)")
                                    .font(.caption)
                                    .foregroundStyle(LipslayPalette.mute)
                            }
                            Spacer()
                            Button {
                                showQrSheet = true
                            } label: {
                                Text("QR Code")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(LipslayPalette.luxeGoldChampagne)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .padding(.horizontal, 20)
                    }

                    // Super-App Growth & Commerce Menu
                    VStack(spacing: 0) {
                        Button { showHamsafar = true } label: {
                            MenuRow(icon: "heart.circle.fill", title: "💍 Hamsafar Matrimony", trailing: "100% VERIFIED", color: Color(hex: 0xBE123C))
                        }.buttonStyle(.plain)

                        Button { showRewardsHub = true } label: {
                            MenuRow(icon: "bolt.shield.fill", title: "Power Pass (2X) & Partner Hub", trailing: "EARN 25%", color: LipslayPalette.atelierGoldAccent)
                        }.buttonStyle(.plain)

                        if session.isLoggedIn {
                            NavigationLink { WalletView() } label: {
                                MenuRow(icon: "wallet.pass.fill", title: "Lipslay Wallet", trailing: walletBalance, color: LipslayPalette.navBlue)
                            }.buttonStyle(.plain)
                        }

                        NavigationLink { BookingsView() } label: {
                            MenuRow(icon: "calendar", title: "My Home Bookings", trailing: "", color: LipslayPalette.navBlue)
                        }.buttonStyle(.plain)

                        Button { showShop = true } label: {
                            MenuRow(icon: "bag.fill", title: "Beauty Mall & Orders", trailing: "FREE SHIP", color: LipslayPalette.coral)
                        }.buttonStyle(.plain)

                        Button {
                            showMultiVendorBag = true
                        } label: {
                            MenuRow(icon: "cart.fill", title: "Multi-Boutique Shopping Bag", trailing: "CHECKOUT", color: LipslayPalette.coral)
                        }.buttonStyle(.plain)

                        Button { showPostTask = true } label: {
                            MenuRow(icon: "wand.and.stars", title: "Custom Tasks & Specialist Bids", trailing: "BIDS", color: LipslayPalette.rose)
                        }.buttonStyle(.plain)

                        NavigationLink { GlobalSmartRfqHubView() } label: {
                            MenuRow(icon: "doc.text.magnifyingglass", title: "Smart Quote Requests (RFQ)", trailing: "AI QUOTE", color: LipslayPalette.navBlue)
                        }.buttonStyle(.plain)

                        if session.isLoggedIn {
                            NavigationLink { LinkedDevicesView() } label: {
                                MenuRow(icon: "laptopcomputer.and.iphone", title: "Linked Devices (Web QR)", trailing: "WEB", color: LipslayPalette.emerald)
                            }.buttonStyle(.plain)
                        }

                        ShareLink(
                            item: URL(string: "https://lipslay.ae/call/ls-\(max(1, session.userId))-\(Int(Date().timeIntervalSince1970) % 100000)")!,
                            subject: Text("Join my Lipslay Call"),
                            message: Text("Tap to join my secure Lipslay audio/video call:")
                        ) {
                            MenuRow(icon: "link.badge.plus", title: "Create Shareable Call Link", trailing: "SHARE", color: LipslayPalette.coral)
                        }.buttonStyle(.plain)

                        Button {
                            AppAutoGuidePrefs.reset()
                            NotificationCenter.default.post(name: .lipslayShowAppAutoGuide, object: nil)
                        } label: {
                            MenuRow(icon: "questionmark.circle.fill", title: "App Auto-Guide (EN / اردو / العربية)", trailing: "GUIDE", color: LipslayPalette.atelierGoldAccent)
                        }.buttonStyle(.plain)
                    }
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)

                    // Subscriptions, Saved, Partner Join & Security Menu
                    VStack(spacing: 0) {
                        NavigationLink { SavedItemsView() } label: {
                            MenuRow(icon: "bookmark.circle.fill", title: "Saved Experts & Portfolio Looks", trailing: "", color: LipslayPalette.coral)
                        }.buttonStyle(.plain)

                        NavigationLink { SavedAddressesView() } label: {
                            MenuRow(icon: "mappin.and.ellipse", title: "Saved UAE Addresses", trailing: "GPS", color: LipslayPalette.navBlue)
                        }.buttonStyle(.plain)

                        NavigationLink { SubscriptionHubView() } label: {
                            MenuRow(icon: "creditcard.and.123", title: "Subscriptions & Billing Hub", trailing: "PLANS", color: LipslayPalette.navBlue)
                        }.buttonStyle(.plain)

                        NavigationLink { LipslayVipPaywallSheetView() } label: {
                            MenuRow(icon: "crown.fill", title: "VIP Loyalty & Sanctuary Status", trailing: "VIP", color: LipslayPalette.atelierGoldAccent)
                        }.buttonStyle(.plain)

                        Button {
                            showBadgeStore = true
                        } label: {
                            MenuRow(icon: "rosette", title: "Verified Profession Badge Store", trailing: "BADGES", color: LipslayPalette.emerald)
                        }.buttonStyle(.plain)

                        NavigationLink { ExpertJoinView() } label: {
                            MenuRow(icon: "briefcase.fill", title: "Become an Expert / Salon Partner", trailing: "APPLY", color: LipslayPalette.emerald)
                        }.buttonStyle(.plain)

                        NavigationLink { CustomerAgenciesDirectoryView() } label: {
                            MenuRow(icon: "building.2.fill", title: "Verified Salons & Agencies", trailing: "UAE", color: LipslayPalette.navBlue)
                        }.buttonStyle(.plain)

                        NavigationLink { CustomerComplaintsView() } label: {
                            MenuRow(icon: "exclamationmark.bubble.fill", title: "My Complaints & Support", trailing: "HELP", color: LipslayPalette.coral)
                        }.buttonStyle(.plain)

                        Button {
                            showContactsPrivacySheet = true
                        } label: {
                            MenuRow(
                                icon: "person.2.badge.gearshape.fill",
                                title: "Contacts & Privacy",
                                trailing: contactsPrivacyBadgeText,
                                color: LipslayPalette.emerald
                            )
                        }.buttonStyle(.plain)

                        if session.isLoggedIn {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 14) {
                                    Image(systemName: "bell.badge.fill")
                                        .font(.system(size: 18))
                                        .foregroundColor(LipslayPalette.coral)
                                        .frame(width: 26)
                                    Text("Chat Notifications")
                                        .font(.bodyLarge)
                                        .foregroundColor(LipslayPalette.ink)
                                    Spacer()
                                    if isUpdatingChatNotify {
                                        ProgressView()
                                            .scaleEffect(0.8)
                                            .padding(.trailing, 4)
                                    }
                                    Toggle("", isOn: Binding(
                                        get: { chatNotifyEnabled },
                                        set: { newValue in
                                            Task { await updateChatNotify(to: newValue) }
                                        }
                                    ))
                                    .labelsHidden()
                                    .tint(LipslayPalette.coral)
                                    .disabled(isUpdatingChatNotify)
                                }
                                if let err = chatNotifyError, !err.isEmpty {
                                    Text(err)
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.danger)
                                        .padding(.leading, 40)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            Divider().padding(.leading, 56)

                            Button {
                                showChangePasswordSheet = true
                            } label: {
                                MenuRow(icon: "lock.rotation", title: "Change Password", trailing: "", color: LipslayPalette.navBlue)
                            }.buttonStyle(.plain)
                        }

                        if session.isLoggedIn && biometric.canAuthenticate {
                            HStack(spacing: 14) {
                                Image(systemName: biometric.biometricIcon)
                                    .font(.system(size: 18))
                                    .foregroundColor(LipslayPalette.navBlue)
                                    .frame(width: 26)
                                Text("\(biometric.biometricLabel) & Security Lock")
                                    .font(.bodyLarge)
                                    .foregroundColor(LipslayPalette.ink)
                                Spacer()
                                Toggle("", isOn: $biometric.isBiometricEnabled)
                                    .labelsHidden()
                                    .tint(LipslayPalette.coral)
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            Divider().padding(.leading, 56)
                        }

                        if session.isLoggedIn {
                            NavigationLink { DeleteAccountComplianceView() } label: {
                                MenuRow(icon: "person.crop.circle.badge.minus", title: "Privacy & Delete Account", trailing: "", color: LipslayPalette.danger)
                            }.buttonStyle(.plain)
                        }
                    }
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)

                    // Appearance Mode (System / Light / Dark — visible to guests too)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: theme.isDark ? "moon.stars.fill" : "sun.max.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(LipslayPalette.coral)
                            Text("Appearance")
                                .font(.labelLarge)
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                        }
                        Picker("Appearance", selection: $theme.mode) {
                            Text("System").tag(LipslayThemeMode.system)
                            Text("Light").tag(LipslayThemeMode.light)
                            Text("Dark").tag(LipslayThemeMode.dark)
                        }
                        .pickerStyle(.segmented)
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)

                    // Help & Legal Section (visible to guests too)
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text("Help & Legal")
                                .font(.labelLarge)
                                .foregroundColor(LipslayPalette.mute)
                            Spacer()
                            if isLoadingLegal {
                                ProgressView()
                                    .scaleEffect(0.75)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 14)
                        .padding(.bottom, 6)

                        ForEach(Array(legalPages.enumerated()), id: \.element.id) { idx, page in
                            Button {
                                openLegalPage(page.path)
                            } label: {
                                HStack(spacing: 14) {
                                    Image(systemName: legalIcon(for: page.path, label: page.label))
                                        .font(.system(size: 18))
                                        .foregroundColor(LipslayPalette.navBlue)
                                        .frame(width: 26)
                                    Text(page.label)
                                        .font(.bodyLarge)
                                        .foregroundColor(LipslayPalette.ink)
                                    Spacer()
                                    Image(systemName: "arrow.up.right.square")
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.subtle)
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 13)
                            }
                            .buttonStyle(.plain)

                            if idx < legalPages.count - 1 {
                                Divider().padding(.leading, 56)
                            }
                        }
                    }
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    .padding(.horizontal, 20)

                    if let statusMsg = profileStatusMessage, !statusMsg.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(LipslayPalette.emerald)
                            Text(statusMsg)
                                .font(.bodySmall.weight(.semibold))
                                .foregroundColor(LipslayPalette.ink)
                            Spacer()
                            Button {
                                profileStatusMessage = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.caption)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                        .padding(12)
                        .background(LipslayPalette.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .padding(.horizontal, 20)
                    }

                    if session.isLoggedIn {
                        Button(action: logout) {
                            Text("Sign out")
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.danger)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .padding(.horizontal, 20)
                    } else {
                        LipslayPrimaryButton(title: "Sign In / Create Account", icon: "person.badge.key.fill") {
                            DeepLinks.loginGate.stash(true)
                        }
                        .padding(.horizontal, 20)
                    }

                    Text("Lipslay Customer iOS v\(AppConfig.versionName) (\(AppConfig.versionCode))")
                        .font(.labelSmall)
                        .foregroundColor(LipslayPalette.subtle)
                        .padding(.top, 4)
                }
                .padding(.bottom, 24)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .sheet(isPresented: $showStoryUploader) {
                CustomerPostStatusSheet {
                    Task { await loadBalanceAndCreatorStats() }
                }
            }
            .sheet(isPresented: Binding(get: { followModalKind != nil }, set: { if !$0 { followModalKind = nil } })) {
                NavigationStack {
                    List(followModalUsers) { u in
                        NavigationLink {
                            UserSocialProfileView(userId: u.id, initialName: u.name)
                        } label: {
                            HStack(spacing: 12) {
                                LipslayAsyncImage(path: u.avatar)
                                    .frame(width: 42, height: 42)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(u.name).font(.bodyMedium.weight(.semibold))
                                    if !u.handle.isEmpty {
                                        Text("@\(u.handle)").font(.caption).foregroundStyle(LipslayPalette.mute)
                                    }
                                }
                            }
                        }
                    }
                    .navigationTitle((followModalKind ?? "followers").capitalized)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { followModalKind = nil }
                        }
                    }
                }
            }
            .fullScreenCover(item: $previewMediaItem) { item in
                SocialMediaPreviewSheet(item: item)
            }
            .sheet(isPresented: $showBadgeStore) {
                BadgeStoreSheetView()
            }
            .sheet(isPresented: $showMultiVendorBag) {
                MultiVendorCartView()
            }
            .sheet(isPresented: $showQrSheet) {
                CustomerAffiliateQrSheet(code: affiliateCode, userId: session.userId)
            }
            .sheet(isPresented: $showHamsafar) {
                HamsafarView()
            }
            .sheet(isPresented: $showRewardsHub) {
                RewardsHubView()
            }
            .sheet(isPresented: $showShop) {
                ShopView()
            }
            .sheet(isPresented: $showPostTask) {
                PostTaskView()
            }
            .sheet(isPresented: $showChangePasswordSheet) {
                ChangePasswordSheet { message in
                    profileStatusMessage = message
                }
            }
            .sheet(isPresented: $showContactsPrivacySheet) {
                CustomerContactsPrivacySettingsSheet()
            }
            .sheet(isPresented: $showAddAccountLoginSheet) {
                LoginView(vm: AppEnvironment.shared.auth) {
                    showAddAccountLoginSheet = false
                    Task { await loadBalanceAndCreatorStats() }
                }
            }
            .sheet(item: $activeLegalTarget) { target in
                LegalSafariSheet(url: target.url)
                    .ignoresSafeArea()
            }
            .onChange(of: session.userId) { _, _ in
                Task { await loadBalanceAndCreatorStats() }
            }
            .task {
                async let legalTask: Void = loadLegalPages()
                async let profileTask: Void = loadBalanceAndCreatorStats()
                _ = await (legalTask, profileTask)
            }
            .navigationBarHidden(true)
    }

    private func profileGridTabBtn(_ idx: Int, _ label: String) -> some View {
        let active = mediaGridTab == idx
        return Button {
            mediaGridTab = idx
        } label: {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(active ? .white : LipslayPalette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(active ? LipslayPalette.coral : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
        }
        .buttonStyle(.plain)
    }

    private func creatorStatCell(_ val: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(val).font(.titleSmall).foregroundStyle(LipslayPalette.ink)
            Text(label).font(.caption2).foregroundStyle(LipslayPalette.mute)
        }
        .frame(maxWidth: .infinity)
    }

    private func openFollowModal(kind: String) async {
        followModalKind = kind
        let res = try? await api.get("/v1/chat/social-profile/\(session.userId)/\(kind)")
        let arr = res?.jsonArray("users").isEmpty == false ? (res?.jsonArray("users") ?? []) : (res?.jsonArray("data") ?? [])
        followModalUsers = arr.enumerated().map { idx, u in
            SocialFollowUserItem(
                id: u.int("id", default: idx + 1),
                name: u.string("name", default: "Lipslay Member"),
                handle: u.string("handle"),
                avatar: u.string("avatar", default: u.string("photo")),
                roleBadge: u.string("role_badge")
            )
        }
    }

    private var contactsPrivacyBadgeText: String {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if CustomerContactAutoObserver.isContactsPermissionGranted(status) {
            return contactObserver.contactsPrivacyEnabled ? "CONNECTED" : "PAUSED"
        }
        return "MANAGE"
    }

    @MainActor
    private func switchProfileAccount(_ acct: SavedAccountProfile) async {
        switchingSavedAccountId = acct.userId
        let ok = await session.switchToSavedAccount(acct, api: api)
        switchingSavedAccountId = nil
        if ok {
            profileStatusMessage = "Switched to \(session.name)"
            await loadBalanceAndCreatorStats()
        } else {
            AppEnvironment.shared.auth.prepareForAddingAnotherAccount()
            showAddAccountLoginSheet = true
        }
    }

    private func loadCloudSpaceUsage() async {
        guard session.isLoggedIn else {
            cloudSpaceUsedBytes = nil
            cloudSpaceQuotaBytes = nil
            return
        }
        for path in ["/v1/cloud-space", "/v1/messenger/cloud-space"] {
            if let res = try? await api.get(path) {
                let d = res.json("data").object != nil ? res.json("data") : res
                var parsedUsed: Int64?
                var parsedQuota: Int64?

                if d.value("used_bytes").raw != nil {
                    parsedUsed = Int64(d.double("used_bytes"))
                } else if d.value("storage_used_bytes").raw != nil {
                    parsedUsed = Int64(d.double("storage_used_bytes"))
                } else if d.value("used_mb").raw != nil {
                    parsedUsed = Int64(d.double("used_mb") * 1_048_576.0)
                }

                if d.value("quota_bytes").raw != nil {
                    parsedQuota = Int64(d.double("quota_bytes"))
                } else if d.value("limit_bytes").raw != nil {
                    parsedQuota = Int64(d.double("limit_bytes"))
                } else if d.value("max_bytes").raw != nil {
                    parsedQuota = Int64(d.double("max_bytes"))
                } else if d.value("quota_mb").raw != nil {
                    parsedQuota = Int64(d.double("quota_mb") * 1_048_576.0)
                }

                if let u = parsedUsed, let q = parsedQuota, q > 0 {
                    cloudSpaceUsedBytes = max(0, u)
                    cloudSpaceQuotaBytes = q
                    return
                }
            }
        }
    }

    private func loadBalanceAndCreatorStats() async {
        guard session.isLoggedIn else {
            cloudSpaceUsedBytes = nil
            cloudSpaceQuotaBytes = nil
            return
        }
        async let cloudTask: Void = loadCloudSpaceUsage()
        _ = await cloudTask
        if let obj = try? await api.get("/account/wallet") {
            let data = obj.json("data").object != nil ? obj.json("data") : obj
            let balance = WalletBalance.fromBalanceObject(data)
            let resolved = balance.balance > 0 ? balance.balance : data.double("cash_wallet_balance", default: balance.balance)
            walletBalance = "AED \(Money.format(resolved))"
        } else if let obj = try? await api.get("/wallet/balance") {
            let balance = WalletBalance.fromBalanceObject(obj)
            walletBalance = "AED \(Money.format(balance.balance))"
        }
        if let sum = try? await api.get("/account/me-summary") {
            let userObj = sum.json("user")
            let code = userObj.string("referral_code", default: sum.string("affiliate_code"))
            if !code.isEmpty { affiliateCode = code }
            if userObj.value("chat_notify").raw != nil {
                chatNotifyEnabled = userObj.bool("chat_notify", default: true)
            } else if sum.value("chat_notify").raw != nil {
                chatNotifyEnabled = sum.bool("chat_notify", default: true)
            }
        }
        if session.userId > 0, let cr = try? await api.get("/discover/creator/\(session.userId)/profile") {
            let p = cr.json("profile").object != nil ? cr.json("profile") : cr
            followersCount = p.int("followers_count")
            followingCount = p.int("following_count")
            likesCount = p.int("total_likes")
            let items = cr.jsonArray("items")
            postsCount = items.count
            let mapped = items.enumerated().map { idx, it in
                CreatorMediaPost(
                    id: it.int("id", default: idx + 1),
                    mediaUrl: it.string("media_url", default: it.string("url")),
                    thumbUrl: it.string("thumb_url", default: it.string("thumbnail_url")),
                    mediaType: it.string("media_type", default: "video"),
                    caption: it.string("caption"),
                    likeCount: it.int("like_count", default: it.int("likes_count")),
                    viewCount: it.int("view_count", default: it.int("views_count")),
                    commentCount: it.int("comment_count", default: it.int("comments_count"))
                )
            }
            myReelPosts = mapped.filter { $0.mediaType.lowercased() == "video" || $0.mediaUrl.lowercased().hasSuffix(".mp4") }
            myPhotoPosts = mapped.filter { $0.mediaType.lowercased() != "video" && !$0.mediaUrl.lowercased().hasSuffix(".mp4") }
        }
        if myReelPosts.isEmpty, let mineReels = try? await api.get("/reels?mine=1&per_page=18") {
            let arr = mineReels.jsonArray("reels").isEmpty ? mineReels.jsonArray("data") : mineReels.jsonArray("reels")
            myReelPosts = arr.enumerated().map { idx, r in
                CreatorMediaPost(
                    id: r.int("id", default: idx + 1),
                    mediaUrl: r.string("video_url", default: r.string("media_url")),
                    thumbUrl: r.string("thumbnail", default: r.string("thumbnail_url")),
                    mediaType: "video",
                    caption: r.string("caption"),
                    likeCount: r.int("likes_count"),
                    viewCount: r.int("views_count"),
                    commentCount: r.int("comments_count")
                )
            }
            if postsCount == 0 { postsCount = myReelPosts.count + myPhotoPosts.count }
        }
        if let savedRes = try? await api.get("/account/saved-looks") {
            let arr = savedRes.jsonArray("items").isEmpty ? savedRes.jsonArray("data") : savedRes.jsonArray("items")
            mySavedPosts = arr.enumerated().map { idx, s in
                let url = s.string("url", default: s.string("media_url", default: s.string("thumb")))
                return CreatorMediaPost(
                    id: s.int("id", default: 500 + idx),
                    mediaUrl: url,
                    thumbUrl: s.string("thumb", default: url),
                    mediaType: s.string("media_type", default: "image"),
                    caption: s.string("caption"),
                    likeCount: s.int("likes_count"),
                    viewCount: s.int("views_count"),
                    commentCount: 0
                )
            }
        }
    }

    private func uploadNewAvatar(_ item: PhotosPickerItem) async {
        guard let rawData = try? await item.loadTransferable(type: Data.self),
              let uiImg = UIImage(data: rawData),
              let jpegData = uiImg.jpegData(compressionQuality: 0.82) else { return }
        isUploadingAvatar = true
        defer { isUploadingAvatar = false }

        var uploadedRes = try? await api.postMultipart(
            "/account/avatar",
            fileData: jpegData,
            filename: "customer_avatar.jpg",
            fieldName: "avatar",
            mimeType: "image/jpeg"
        )
        if uploadedRes == nil {
            uploadedRes = try? await api.postMultipart(
                "/discover/profile",
                fileData: jpegData,
                filename: "customer_avatar.jpg",
                fieldName: "avatar",
                mimeType: "image/jpeg"
            )
        }
        if let res = uploadedRes {
            let newUrl = !res.string("avatar_url").isEmpty
                ? res.string("avatar_url")
                : (!res.string("avatar").isEmpty ? res.string("avatar") : res.json("user").string("avatar"))
            if !newUrl.isEmpty {
                session.updateProfile(
                    name: session.name,
                    email: session.email,
                    phone: session.phone,
                    avatar: newUrl
                )
            }
        }
    }

    @MainActor
    private func updateChatNotify(to newValue: Bool) async {
        guard !isUpdatingChatNotify else { return }
        let previous = chatNotifyEnabled
        chatNotifyEnabled = newValue
        chatNotifyError = nil
        isUpdatingChatNotify = true
        defer { isUpdatingChatNotify = false }

        do {
            let res = try await api.patch("/account/chat-notify", ["chat_notify": newValue])
            let reconciled: Bool
            if res.value("chat_notify").raw != nil {
                reconciled = res.bool("chat_notify", default: newValue)
            } else if res.json("user").value("chat_notify").raw != nil {
                reconciled = res.json("user").bool("chat_notify", default: newValue)
            } else {
                reconciled = newValue
            }
            chatNotifyEnabled = reconciled
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            chatNotifyEnabled = previous
            chatNotifyError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    @MainActor
    private func loadLegalPages() async {
        isLoadingLegal = true
        defer { isLoadingLegal = false }
        do {
            let res = try await api.get("/account/legal")
            let rawPages = !res.jsonArray("pages").isEmpty
                ? res.jsonArray("pages")
                : res.json("data").jsonArray("pages")
            let parsed = rawPages.compactMap { item -> LegalPageItem? in
                let label = item.string("label").trimmingCharacters(in: .whitespacesAndNewlines)
                let path = item.string("path").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty, !path.isEmpty else { return nil }
                let lowerLabel = label.lowercased()
                let lowerPath = path.lowercased()
                if lowerLabel.contains("delete") || lowerPath.contains("delete") {
                    return nil
                }
                return LegalPageItem(label: label, path: path)
            }
            legalPages = parsed.isEmpty ? Self.fallbackLegalPages : parsed
        } catch {
            legalPages = Self.fallbackLegalPages
        }
    }

    private func openLegalPage(_ path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let fullString: String
        if trimmed.lowercased().hasPrefix("http://") {
            fullString = "https://" + trimmed.dropFirst("http://".count)
        } else if trimmed.lowercased().hasPrefix("https://") {
            fullString = trimmed
        } else {
            let normalized = trimmed.hasPrefix("/") ? trimmed : "/\(trimmed)"
            fullString = "https://lipslay.ae\(normalized)"
        }
        if let url = URL(string: fullString) {
            activeLegalTarget = LegalSafariTarget(url: url)
        }
    }

    private func legalIcon(for path: String, label: String) -> String {
        let text = "\(path) \(label)".lowercased()
        if text.contains("term") { return "doc.plaintext.fill" }
        if text.contains("privacy") { return "hand.raised.fill" }
        if text.contains("faq") { return "questionmark.circle.fill" }
        if text.contains("contact") { return "envelope.fill" }
        if text.contains("about") { return "info.circle.fill" }
        return "doc.text.fill"
    }

    private func logout() {
        AppEnvironment.shared.auth.logout()
    }
}

struct CustomerAffiliateQrSheet: View {
    let code: String
    let userId: Int
    @Environment(\.dismiss) private var dismiss

    private var shareLink: String {
        let clean = code.isEmpty ? "VIP\(max(1, userId))" : code
        return "https://lipslay.ae/r/\(clean)"
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                Text("Scan to Join Lipslay UAE")
                    .font(.headlineSmall)
                    .foregroundStyle(LipslayPalette.ink)

                if let qrImage = generateQrImage(from: shareLink) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 210, height: 210)
                        .padding(16)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }

                Text(shareLink)
                    .font(.caption.monospaced())
                    .foregroundStyle(LipslayPalette.mute)

                ShareLink(item: "Join me on Lipslay UAE for 5-star home salon & spa services: \(shareLink)") {
                    Label("Share Invite Link", systemImage: "square.and.arrow.up")
                        .font(.titleSmall)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(LipslayGradients.coralCta)
                        .clipShape(Capsule())
                }
                .padding(.horizontal, 24)
            }
            .padding(24)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("My Invite QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func generateQrImage(from string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        if let outputImage = filter.outputImage {
            let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
            if let cgimg = context.createCGImage(scaled, from: scaled.extent) {
                return UIImage(cgImage: cgimg)
            }
        }
        return nil
    }
}

struct MenuRow: View {
    let icon: String
    let title: String
    let trailing: String
    let color: Color

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).foregroundColor(color).frame(width: 26)
            Text(title).font(.bodyLarge).foregroundColor(LipslayPalette.ink)
            Spacer()
            if !trailing.isEmpty { Text(trailing).font(.labelMedium).foregroundColor(color) }
            Image(systemName: "chevron.right").font(.caption).foregroundColor(LipslayPalette.subtle)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        Divider().padding(.leading, 56)
    }
}

// MARK: - Edit Profile Screen (`PATCH /account/me` with `PUT` fallback)

struct EditProfileAccountView: View {
    @ObservedObject private var session = SessionStore.shared
    @State private var name: String = SessionStore.shared.name
    @State private var email: String = SessionStore.shared.email
    @State private var phone: String = SessionStore.shared.phone
    @State private var isSaving = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Personal Information")
                    .font(.headlineSmall)
                    .foregroundColor(LipslayPalette.ink)

                TextField("Full Name", text: $name)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                TextField("Email Address", text: $email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                TextField("UAE Mobile (+971...)", text: $phone)
                    .keyboardType(.phonePad)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                if let err = errorMessage {
                    Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
                }

                if let msg = statusMessage {
                    Text(msg).font(.bodySmall).foregroundColor(LipslayPalette.emerald)
                }

                LipslayPrimaryButton(title: "Save Changes", icon: "checkmark.circle.fill", busy: isSaving) {
                    Task { await saveProfile() }
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Edit Profile")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func saveProfile() async {
        isSaving = true
        statusMessage = nil
        errorMessage = nil
        defer { isSaving = false }
        let payload: [String: Any] = ["name": name, "email": email, "phone": phone]
        do {
            _ = try await api.patch("/account/me", payload)
            session.updateProfile(name: name, email: email, phone: phone)
            statusMessage = "Profile updated successfully."
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - VIP Loyalty & Sanctuary Status (`GET /messenger/vip-loyalty-status`)

struct VipMembershipAccountView: View {
    @State private var spend30d: Double = 0
    @State private var targetSpend: Double = 1000
    @State private var tierName: String = "Gold Sanctuary Member"
    @State private var showRewardsHub = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "crown.fill")
                            .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        Text(tierName.uppercased())
                            .font(.labelLarge)
                            .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        Spacer()
                    }
                    Text("30-Day Luxury Spend: AED \(Int(spend30d)) / AED \(Int(targetSpend))")
                        .font(.titleMedium)
                        .foregroundColor(.white)
                    ProgressView(value: min(spend30d, targetSpend), total: targetSpend)
                        .tint(LipslayPalette.luxeGoldChampagne)
                    Text("Enjoy priority female specialist dispatch, zero peak-hour surcharges, and 2X Power Pass stacking.")
                        .font(.bodySmall)
                        .foregroundColor(.white.opacity(0.85))
                }
                .padding(20)
                .background(LipslayGradients.luxeDarkBackdrop)
                .clipShape(RoundedRectangle(cornerRadius: Radius.lg))

                Button {
                    showRewardsHub = true
                } label: {
                    HStack {
                        Image(systemName: "bolt.shield.fill")
                        Text("Open Power Pass 2X & Influencer Hub")
                            .fontWeight(.bold)
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .padding(16)
                    .background(LipslayGradients.coralCta)
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                }
                .buttonStyle(.plain)
            }
            .padding(20)
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("VIP & Sanctuary Status")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showRewardsHub) {
            RewardsHubView()
        }
        .task {
            if let res = try? await api.get("/messenger/vip-loyalty-status") {
                spend30d = res.double("spend_30d", default: res.double("current_spend", default: 0))
                targetSpend = res.double("target_spend", default: 1000)
                let t = res.string("tier_name")
                if !t.isEmpty { tierName = t }
            }
        }
    }
}

// MARK: - App Store Guideline 5.1.1(v) Account Deletion (`POST /account/delete`)

struct DeleteAccountComplianceView: View {
    @State private var confirmationText = ""
    @State private var isDeleting = false
    @State private var errorMsg: String?
    @Environment(\.dismiss) private var dismiss

    private let api = AppEnvironment.shared.api

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.title)
                        .foregroundColor(LipslayPalette.danger)
                    Text("Permanent Account Deletion")
                        .font(.headlineSmall)
                        .foregroundColor(LipslayPalette.ink)
                }

                Text("Deleting your Lipslay account will permanently remove your profile, saved addresses, booking history, and any unused wallet or Power Pass balances. This action cannot be undone.")
                    .font(.bodyMedium)
                    .foregroundColor(LipslayPalette.mute)

                Text("Type DELETE below to confirm:")
                    .font(.labelLarge)
                    .foregroundColor(LipslayPalette.ink)

                TextField("DELETE", text: $confirmationText)
                    .textInputAutocapitalization(.characters)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                if let err = errorMsg {
                    Text(err).font(.bodySmall).foregroundColor(LipslayPalette.danger)
                }

                Button {
                    Task { await performDelete() }
                } label: {
                    HStack {
                        if isDeleting {
                            ProgressView().tint(.white)
                        } else {
                            Text("Permanently Delete My Account")
                                .font(.titleSmall)
                                .foregroundColor(.white)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(confirmationText.uppercased() == "DELETE" ? LipslayPalette.danger : LipslayPalette.subtle)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                }
                .disabled(confirmationText.uppercased() != "DELETE" || isDeleting)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationTitle("Delete Account")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func performDelete() async {
        isDeleting = true
        errorMsg = nil
        defer { isDeleting = false }
        do {
            _ = try await api.post("/customer/delete-account", ["confirm": "DELETE"])
            AppEnvironment.shared.auth.logout()
            dismiss()
        } catch {
            errorMsg = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - Help & Legal Models + SFSafariViewController Wrapper

struct LegalPageItem: Identifiable, Hashable {
    let label: String
    let path: String
    var id: String { "\(label)|\(path)" }
}

struct LegalSafariTarget: Identifiable {
    let id = UUID()
    let url: URL
}

struct LegalSafariSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.dismissButtonStyle = .close
        return vc
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

// MARK: - Change Password Sheet (`POST /account/change-password`)

struct ChangePasswordSheet: View {
    let onSuccess: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var currentPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var showCurrent = false
    @State private var showNew = false
    @State private var showConfirm = false
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Update your account password. Your session will stay active with a refreshed security token.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)

                    passwordField(title: "Current Password", text: $currentPassword, isVisible: $showCurrent)
                    passwordField(title: "New Password (min 6 characters)", text: $newPassword, isVisible: $showNew)
                    passwordField(title: "Confirm New Password", text: $confirmPassword, isVisible: $showConfirm)

                    if let err = errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(LipslayPalette.danger.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    LipslayPrimaryButton(
                        title: "Update Password",
                        icon: "lock.rotation",
                        busy: isSubmitting
                    ) {
                        Task { await submitChangePassword() }
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Change Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func passwordField(title: String, text: Binding<String>, isVisible: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(LipslayPalette.mute)
            HStack(spacing: 8) {
                Group {
                    if isVisible.wrappedValue {
                        TextField(title, text: text)
                    } else {
                        SecureField(title, text: text)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundColor(LipslayPalette.ink)

                Button {
                    isVisible.wrappedValue.toggle()
                } label: {
                    Image(systemName: isVisible.wrappedValue ? "eye.slash.fill" : "eye.fill")
                        .font(.system(size: 15))
                        .foregroundColor(LipslayPalette.mute)
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(LipslayPalette.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        }
    }

    @MainActor
    private func submitChangePassword() async {
        errorMessage = nil

        guard !currentPassword.isEmpty, !newPassword.isEmpty, !confirmPassword.isEmpty else {
            errorMessage = "Please enter your current password, new password, and confirmation."
            return
        }
        guard newPassword.count >= 6 else {
            errorMessage = "New password must be at least 6 characters."
            return
        }
        guard newPassword == confirmPassword else {
            errorMessage = "New password and confirmation do not match."
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        do {
            let res = try await api.post("/account/change-password", [
                "current_password": currentPassword,
                "new_password": newPassword
            ])
            let newToken = [
                res.string("token"),
                res.string("access_token"),
                res.json("data").string("token"),
                res.json("data").string("access_token")
            ].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? ""
            if !newToken.isEmpty {
                SessionStore.shared.updateToken(newToken)
            }
            let message = res.string("message", default: "Password updated successfully.")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onSuccess(message)
            dismiss()
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}
