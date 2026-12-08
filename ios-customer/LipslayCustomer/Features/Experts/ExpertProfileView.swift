import SwiftUI

/// Luxury Expert & Agency Profile Screen (`ExpertProfileScreens.kt` parity + `LOCK-140` + `LOCK-152`):
///  - Strict `LOCK-140` Privacy: ZERO raw phone numbers or `tel://` links exposed!
///  - Strict `LOCK-152` Catalog Integrity: NEVER shows other providers' services or fake fallback services when specialist has 0 services!
///  - 6 Luxury Tabs: `Services` (with 2-Tier Parent -> Subcategory chips), `Portfolio`, `Reviews`, `Team` (Agency Specialists), `About Us`, `Policies & Zones`
///  - Agency Specialist / Slot Picker when viewing an Agency (`!teamMembers.isEmpty`)
struct ExpertProfileView: View {
    let expertSummary: LipslayJSON

    @ObservedObject private var draft = BookingDraftStore.shared
    @ObservedObject private var session = SessionStore.shared

    @State private var detail: LipslayJSON?
    @State private var services: [LipslayJSON] = []
    @State private var portfolio: [LipslayJSON] = []
    @State private var reviews: [LipslayJSON] = []
    @State private var teamMembers: [LipslayJSON] = []
    @State private var zones: [String] = []

    @State private var selectedTab: Int = 0 // 0=Services, 1=Portfolio, 2=Reviews, 3=Team, 4=About, 5=Policies
    @State private var selectedCategoryFilter: String = "All"
    @State private var selectedSubcategoryFilter: String = "All"
    @State private var selectedAgencySpecialistId: Int = 0
    @State private var selectedAgencySpecialistName: String = ""
    @State private var zoneSearch: String = ""
    @State private var isFavorite = false
    @State private var isFollowing = false
    @State private var isLoading = false
    @State private var noServicesNotice: String?
    @State private var showBookingWizard = false
    @State private var openedConversation: LipslayJSON?
    @State private var navigateToChat = false
    @State private var savedLookKeys: Set<String> = []
    @State private var portfolioViewer: PortfolioViewerPresentation?
    @State private var portfolioEngagement: [String: PortfolioMediaEngagement] = [:]
    @State private var portfolioError: String?

    private let api = AppEnvironment.shared.api

    private var expertId: Int {
        let uId = detail?.json("user").int("id") ?? 0
        if uId > 0 { return uId }
        let a = detail?.int("id") ?? 0
        if a > 0 { return a }
        let b = expertSummary.int("id")
        return b > 0 ? b : expertSummary.int("user_id", default: expertSummary.int("staff_id"))
    }

    private var expertName: String {
        let un = detail?.json("user").string("name") ?? ""
        if !un.isEmpty { return un }
        let n = detail?.string("name") ?? ""
        if !n.isEmpty { return n }
        return expertSummary.string("name").isEmpty ? expertSummary.string("title", default: "Specialist") : expertSummary.string("name")
    }

    private var expertAvatar: String {
        let src = detail ?? expertSummary
        let userObj = src.json("user")
        let summaryImg = !expertSummary.string("image").isEmpty ? expertSummary.string("image") : expertSummary.string("photo")
        if !summaryImg.isEmpty { return summaryImg }
        if !src.string("image").isEmpty { return src.string("image") }
        if !userObj.string("avatar").isEmpty { return userObj.string("avatar") }
        return src.string("avatar")
    }

    private var activeBookingExpertId: Int {
        selectedAgencySpecialistId > 0 ? selectedAgencySpecialistId : expertId
    }

    private var activeBookingExpertName: String {
        !selectedAgencySpecialistName.isEmpty ? selectedAgencySpecialistName : expertName
    }

    private var isMaleExpert: Bool {
        let lowerName = expertName.lowercased()
        let roleText = "\(detail?.string("sub_title") ?? "") \(expertSummary.string("role")) \(expertSummary.string("sub_title"))".lowercased()
        return lowerName.hasPrefix("mr.") || lowerName.hasPrefix("mr ") || roleText.contains("male") || roleText.contains("men's") || roleText.contains("gents")
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LipslayBackBar(title: expertName)

                    heroProfileHeader

                    if !teamMembers.isEmpty {
                        agencySpecialistPickerRibbon
                    }

                    if let noServicesNotice {
                        Text(noServicesNotice)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.coral)
                            .padding(.horizontal, 20)
                    }

                    tabRibbon

                    switch selectedTab {
                    case 0:
                        servicesTab
                    case 1:
                        portfolioTab
                    case 2:
                        reviewsTab
                    case 3:
                        teamTab
                    case 4:
                        aboutShowcaseTab
                    default:
                        policiesAndZonesTab
                    }
                }
                .padding(.bottom, draft.totalCount > 0 ? 96 : 28)
            }

            if draft.totalCount > 0 {
                BookingFloatingCartBar {
                    showBookingWizard = true
                }
            }
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .navigationBarHidden(true)
        .task { await loadProfile() }
        .sheet(isPresented: $showBookingWizard) {
            BookingWizardView()
        }
        .fullScreenCover(item: $portfolioViewer) { presentation in
            PortfolioMediaViewerSheet(
                items: portfolio,
                initialIndex: presentation.initialIndex,
                staffUserId: expertId,
                city: resolvedExpertCity,
                slug: resolvedExpertSlug,
                onEngagementChanged: { mediaKey, engagement in
                    applyEngagement(mediaKey: mediaKey, engagement: engagement)
                },
                onBookLook: services.isEmpty ? nil : {
                    draft.selectedExpertId = activeBookingExpertId
                    draft.selectedExpertName = activeBookingExpertName
                    if draft.items.isEmpty, let firstSvc = services.first {
                        draft.add(
                            service: firstSvc,
                            expertId: activeBookingExpertId,
                            expertName: activeBookingExpertName
                        )
                    }
                    showBookingWizard = true
                }
            )
        }
        .navigationDestination(isPresented: $navigateToChat) {
            if let conv = openedConversation {
                ChatThreadView(conversation: conv)
            }
        }
    }

    // MARK: - Hero Header (`LOCK-140`: Zero Raw Phone Exposure!)

    private var heroProfileHeader: some View {
        let src = detail ?? expertSummary
        let userObj = src.json("user")
        let staffObj = userObj.json("staff")
        let summaryImg = !expertSummary.string("image").isEmpty ? expertSummary.string("image") : expertSummary.string("photo")
        let image = !summaryImg.isEmpty
            ? summaryImg
            : (!src.string("image").isEmpty
                ? src.string("image")
                : (!userObj.string("avatar").isEmpty ? userObj.string("avatar") : src.string("avatar")))
        let subTitle = !src.string("sub_title").isEmpty
            ? src.string("sub_title")
            : (!staffObj.string("sub_title").isEmpty
                ? staffObj.string("sub_title")
                : (!expertSummary.string("role").isEmpty
                    ? expertSummary.string("role")
                    : src.string("subtitle", default: "Senior Beauty & Spa Specialist")))
        let rawRating = !src.string("rating").isEmpty
            ? src.string("rating")
            : (!src.string("averageRating").isEmpty
                ? src.string("averageRating")
                : (!expertSummary.string("rating").isEmpty ? expertSummary.string("rating") : "5.0"))
        let rating = Double(rawRating).map { String(format: "%.1f", $0) } ?? rawRating

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                LipslayAsyncImage(path: image)
                    .frame(width: 82, height: 82)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(LipslayPalette.luxeGold, lineWidth: 2))

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(expertName)
                            .font(.headlineSmall)
                            .foregroundColor(.white)
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(LipslayPalette.luxeGoldChampagne)
                    }
                    Text(subTitle)
                        .font(.bodySmall)
                        .foregroundColor(.white.opacity(0.85))
                        .lineLimit(2)

                    HStack(spacing: 10) {
                        Label(rating, systemImage: "star.fill")
                            .font(.labelLarge)
                            .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        if !reviews.isEmpty {
                            Text("(\(reviews.count) reviews)")
                                .font(.labelSmall)
                                .foregroundColor(.white.opacity(0.85))
                        }
                        Text("• Doorstep Verified")
                            .font(.labelSmall)
                            .foregroundColor(.white.opacity(0.85))
                    }
                }

                Spacer()

                VStack(spacing: 8) {
                    Button {
                        Task { await toggleFavorite() }
                    } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart")
                            .font(.title3)
                            .foregroundColor(isFavorite ? LipslayPalette.coral : .white)
                            .frame(width: 40, height: 40)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }

                    Button {
                        Task { await toggleFollow() }
                    } label: {
                        Text(isFollowing ? "✓ Following" : "+ Follow")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(isFollowing ? LipslayPalette.luxeGoldChampagne : .white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.16))
                            .clipShape(Capsule())
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    // LOCK-152: Never create fake fallback services if specialist has 0 bookable services!
                    guard !services.isEmpty || !draft.items.isEmpty else {
                        noServicesNotice = "\(expertName) hasn't published bookable services yet — tap Chat to request availability."
                        selectedTab = 0
                        return
                    }
                    noServicesNotice = nil
                    draft.selectedExpertId = activeBookingExpertId
                    draft.selectedExpertName = activeBookingExpertName
                    if draft.items.isEmpty, let firstSvc = services.first {
                        draft.add(
                            service: firstSvc,
                            expertId: activeBookingExpertId,
                            expertName: activeBookingExpertName
                        )
                    }
                    showBookingWizard = true
                } label: {
                    Label("Book Slot", systemImage: "calendar.badge.plus")
                        .font(.labelLarge)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(LipslayGradients.coralCta)
                        .clipShape(Capsule())
                }

                Button {
                    Task { await startChatWithExpert() }
                } label: {
                    Label("Chat", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.labelLarge)
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 42)
                        .background(LipslayPalette.emerald)
                        .clipShape(Capsule())
                }

                Button {
                    Task { await startCallWithExpert(video: false) }
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(LipslayPalette.emerald)
                        .frame(width: 42, height: 42)
                        .background(LipslayPalette.emerald.opacity(0.18))
                        .overlay(Circle().stroke(LipslayPalette.emerald.opacity(0.45), lineWidth: 1))
                        .clipShape(Circle())
                }
                .accessibilityLabel("Audio Call")

                Button {
                    Task { await startCallWithExpert(video: true) }
                } label: {
                    Image(systemName: "video.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(LipslayPalette.emerald)
                        .frame(width: 42, height: 42)
                        .background(LipslayPalette.emerald.opacity(0.18))
                        .overlay(Circle().stroke(LipslayPalette.emerald.opacity(0.45), lineWidth: 1))
                        .clipShape(Circle())
                }
                .accessibilityLabel("Video Call")
            }
        }
        .padding(18)
        .background(LipslayGradients.heroNavy)
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .padding(.horizontal, 20)
    }

    // MARK: - Agency Specialist / Slot Picker Ribbon

    private var agencySpecialistPickerRibbon: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Select Agency Specialist")
                    .font(.labelLarge)
                    .foregroundColor(LipslayPalette.ink)
                Spacer()
                Text(selectedAgencySpecialistId == 0 ? "Any Available Pro" : selectedAgencySpecialistName)
                    .font(.caption.weight(.bold))
                    .foregroundColor(LipslayPalette.coral)
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Button {
                        selectedAgencySpecialistId = 0
                        selectedAgencySpecialistName = ""
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.bold))
                            Text("Any Available")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundColor(selectedAgencySpecialistId == 0 ? .white : LipslayPalette.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(selectedAgencySpecialistId == 0 ? LipslayPalette.coral : LipslayPalette.surface2)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    ForEach(Array(teamMembers.enumerated()), id: \.offset) { _, member in
                        let mid = member.int("user_id", default: member.int("id"))
                        let mName = member.string("name", default: member.string("title", default: "Specialist"))
                        let mAvatar = !member.string("avatar").isEmpty ? member.string("avatar") : member.string("image", default: member.string("photo"))
                        let active = selectedAgencySpecialistId == mid && mid > 0
                        Button {
                            selectedAgencySpecialistId = mid
                            selectedAgencySpecialistName = mName
                            draft.selectedExpertId = mid
                            draft.selectedExpertName = mName
                        } label: {
                            HStack(spacing: 6) {
                                LipslayAsyncImage(path: mAvatar)
                                    .frame(width: 24, height: 24)
                                    .clipShape(Circle())
                                Text(mName)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }
                            .foregroundColor(active ? .white : LipslayPalette.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Luxury Tabs Ribbon (`Services`, `Portfolio`, `Reviews`, `Team`, `About Us`, `Policies & Zones`)

    private var tabRibbon: some View {
        let tabs: [(idx: Int, title: String)] = {
            var list: [(Int, String)] = [
                (0, "Services (\(services.count))"),
                (1, "Portfolio"),
                (2, "Reviews\(reviews.isEmpty ? "" : " (\(reviews.count))")")
            ]
            if !teamMembers.isEmpty {
                list.append((3, "Team (\(teamMembers.count))"))
            }
            list.append((4, "About Us"))
            list.append((5, "Policies & Zones"))
            return list
        }()

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tabs, id: \.idx) { item in
                    let active = selectedTab == item.idx
                    Button {
                        selectedTab = item.idx
                    } label: {
                        Text(item.title)
                            .font(.labelLarge)
                            .foregroundColor(active ? .white : LipslayPalette.ink)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Tab 0: Services + 2-Tier Category & Subcategory Chips (`LOCK-152`)

    private func parentCategoryName(for s: LipslayJSON) -> String {
        let c = !s.string("parent_category_name").isEmpty
            ? s.string("parent_category_name")
            : (!s.string("category_name").isEmpty ? s.string("category_name") : s.string("category"))
        return c.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func subCategoryName(for s: LipslayJSON) -> String {
        let sub = !s.string("sub_category_name").isEmpty
            ? s.string("sub_category_name")
            : s.string("subcategory")
        return sub.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var servicesTab: some View {
        let parentCategories = ["All"] + Array(Set(services.compactMap { s in
            let c = parentCategoryName(for: s)
            return c.isEmpty ? nil : c
        })).sorted()

        let parentFiltered = selectedCategoryFilter == "All"
            ? services
            : services.filter { parentCategoryName(for: $0) == selectedCategoryFilter }

        let subCategories = ["All"] + Array(Set(parentFiltered.compactMap { s in
            let sub = subCategoryName(for: s)
            return sub.isEmpty ? nil : sub
        })).sorted()

        let finalFiltered = selectedSubcategoryFilter == "All"
            ? parentFiltered
            : parentFiltered.filter { subCategoryName(for: $0) == selectedSubcategoryFilter }

        return VStack(alignment: .leading, spacing: 12) {
            // Tier 1: Parent Category Chips
            if parentCategories.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(parentCategories, id: \.self) { cat in
                            let active = selectedCategoryFilter == cat
                            Button {
                                selectedCategoryFilter = cat
                                selectedSubcategoryFilter = "All"
                            } label: {
                                Text(cat)
                                    .font(.labelMedium)
                                    .foregroundColor(active ? .white : LipslayPalette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(active ? LipslayPalette.navBlue : LipslayPalette.surface2)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            // Tier 2: Subcategory Chips
            if subCategories.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(subCategories, id: \.self) { sub in
                            let active = selectedSubcategoryFilter == sub
                            Button {
                                selectedSubcategoryFilter = sub
                            } label: {
                                Text(sub)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(active ? .white : LipslayPalette.mute)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(active ? LipslayPalette.coral : LipslayPalette.pageBg)
                                    .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 1))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            if isLoading && services.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if finalFiltered.isEmpty {
                LipslayEmptyState(
                    icon: "sparkles",
                    title: "No bookable services listed yet",
                    subtitle: "Tap Chat above to ask \(expertName) about custom packages or availability."
                )
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(Array(finalFiltered.enumerated()), id: \.offset) { _, svc in
                        ServiceRowCard(
                            service: svc,
                            expertId: activeBookingExpertId,
                            expertName: activeBookingExpertName
                        )
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Tab 1: Portfolio Looks Grid

    private var portfolioTab: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return VStack(alignment: .leading, spacing: 12) {
            if let portfolioError, !portfolioError.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(LipslayPalette.danger)
                    Text(portfolioError)
                        .font(.caption)
                        .foregroundColor(LipslayPalette.danger)
                    Spacer()
                    Button {
                        self.portfolioError = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(LipslayPalette.subtle)
                    }
                }
                .padding(10)
                .background(LipslayPalette.danger.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .padding(.horizontal, 20)
            }

            if portfolio.isEmpty {
                LipslayEmptyState(
                    icon: "photo.on.rectangle.angled",
                    title: "Portfolio gallery",
                    subtitle: "Recent verified work & bridal/spa looks by \(expertName)."
                )
            } else {
                LazyVGrid(columns: cols, spacing: 10) {
                    ForEach(Array(portfolio.enumerated()), id: \.offset) { idx, media in
                        let thumb = PortfolioMediaKey.thumbURL(for: media)
                        let img = thumb.isEmpty ? PortfolioMediaKey.imageURL(for: media) : thumb
                        let cap = PortfolioMediaKey.caption(for: media)
                        let mediaKey = PortfolioMediaKey.resolve(for: media)
                        let saveKey = mediaKey.isEmpty ? img : mediaKey
                        let eng = portfolioEngagement[mediaKey]
                        let isSavedLook = eng?.saved ?? (savedLookKeys.contains(saveKey) || media.bool("saved"))
                        let isLiked = eng?.liked ?? media.bool("liked")
                        let likeCount = eng?.likeCount ?? media.int("like_count")
                        let commentCount = eng?.commentCount ?? media.int("comment_count")
                        let isVideo = media.string("type", default: media.string("media_type")).lowercased() == "video"

                        VStack(alignment: .leading, spacing: 6) {
                            ZStack(alignment: .topTrailing) {
                                Button {
                                    portfolioError = nil
                                    portfolioViewer = PortfolioViewerPresentation(initialIndex: idx)
                                } label: {
                                    ZStack(alignment: .bottomLeading) {
                                        LipslayAsyncImage(path: img)
                                            .frame(height: 165)
                                            .frame(maxWidth: .infinity)
                                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                                        if isVideo {
                                            Image(systemName: "play.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(.white)
                                                .shadow(radius: 4)
                                                .padding(8)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                Button {
                                    Task { await togglePortfolioSave(media: media, fallbackImg: img, caption: cap) }
                                } label: {
                                    Image(systemName: isSavedLook ? "bookmark.fill" : "bookmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(isSavedLook ? LipslayPalette.coral : .white)
                                        .padding(7)
                                        .background(.ultraThinMaterial)
                                        .clipShape(Circle())
                                        .padding(6)
                                }
                                .buttonStyle(.plain)
                            }
                            if !cap.isEmpty {
                                Text(cap).font(.labelSmall).foregroundColor(LipslayPalette.ink).lineLimit(1)
                            }
                            HStack(spacing: 10) {
                                Label("\(likeCount)", systemImage: isLiked ? "heart.fill" : "heart")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(isLiked ? LipslayPalette.coral : LipslayPalette.mute)
                                Label("\(commentCount)", systemImage: "bubble.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(LipslayPalette.mute)
                                Spacer()
                            }
                        }
                        .padding(8)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Tab 2: Verified Client Reviews

    private var reviewsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if reviews.isEmpty {
                LipslayEmptyState(
                    icon: "star.bubble",
                    title: "No client reviews yet",
                    subtitle: "Verified booking reviews for \(expertName) appear here automatically after completed appointments."
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(reviews.enumerated()), id: \.offset) { _, rev in
                        let author = !rev.json("user").string("name").isEmpty
                            ? rev.json("user").string("name")
                            : rev.string("customer_name", default: rev.string("author", default: "Verified Client"))
                        let stars = max(1, min(5, rev.int("rating", default: 5)))
                        let comment = rev.string("comment").isEmpty ? rev.string("review", default: rev.string("body")) : rev.string("comment")
                        let dateStr = rev.string("created_at_human", default: rev.string("created_at"))
                        let photos = rev.stringArray("photos").isEmpty ? rev.stringArray("images") : rev.stringArray("photos")

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(author)
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.ink)
                                Spacer()
                                HStack(spacing: 2) {
                                    ForEach(0..<stars, id: \.self) { _ in
                                        Image(systemName: "star.fill")
                                            .font(.caption2)
                                            .foregroundColor(LipslayPalette.starGold)
                                    }
                                }
                            }
                            if !comment.isEmpty {
                                Text(comment)
                                    .font(.bodySmall)
                                    .foregroundColor(LipslayPalette.body)
                            }
                            if !photos.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(photos, id: \.self) { url in
                                            LipslayAsyncImage(path: url)
                                                .frame(width: 68, height: 68)
                                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                        }
                                    }
                                }
                            }
                            if !dateStr.isEmpty {
                                Text(dateStr)
                                    .font(.caption2)
                                    .foregroundColor(LipslayPalette.subtle)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Tab 3: Agency Team Specialists

    private var teamTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            if teamMembers.isEmpty {
                LipslayEmptyState(
                    icon: "person.3",
                    title: "Independent Specialist",
                    subtitle: "\(expertName) delivers appointments personally."
                )
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(Array(teamMembers.enumerated()), id: \.offset) { _, member in
                        let mid = member.int("user_id", default: member.int("id"))
                        let mName = member.string("name", default: member.string("title", default: "Specialist"))
                        let mRole = member.string("role", default: member.string("sub_title", default: "Certified Agency Specialist"))
                        let mAvatar = !member.string("avatar").isEmpty ? member.string("avatar") : member.string("image", default: member.string("photo"))
                        let mRating = member.string("rating", default: "4.9")
                        let isSelected = selectedAgencySpecialistId == mid && mid > 0

                        HStack(spacing: 12) {
                            LipslayAsyncImage(path: mAvatar)
                                .frame(width: 56, height: 56)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 3) {
                                Text(mName)
                                    .font(.titleSmall)
                                    .foregroundColor(LipslayPalette.ink)
                                Text(mRole)
                                    .font(.caption)
                                    .foregroundColor(LipslayPalette.mute)
                                HStack(spacing: 4) {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundColor(LipslayPalette.starGold)
                                    Text(mRating)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(LipslayPalette.ink)
                                }
                            }
                            Spacer()
                            Button {
                                selectedAgencySpecialistId = mid
                                selectedAgencySpecialistName = mName
                                draft.selectedExpertId = mid
                                draft.selectedExpertName = mName
                                selectedTab = 0
                            } label: {
                                Text(isSelected ? "Selected ✓" : "Select Slot")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(isSelected ? LipslayPalette.emerald : LipslayPalette.coral)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                    }
                }
                .padding(.horizontal, 20)
            }
        }
    }

    // MARK: - Tab 4: About Us Showcase

    private var aboutShowcaseTab: some View {
        let src = detail ?? expertSummary
        let userObj = src.json("user")
        let staffObj = userObj.json("staff")
        let rawAbout = !staffObj.string("about").isEmpty
            ? staffObj.string("about")
            : (!userObj.string("bio").isEmpty
                ? userObj.string("bio")
                : (!src.string("about").isEmpty ? src.string("about") : src.string("description")))
        let bio = ApiClient.stripHTML(rawAbout)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.title2)
                    .foregroundColor(isMaleExpert ? LipslayPalette.navBlue : LipslayPalette.coral)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isMaleExpert ? "Dedicated Men's Grooming & Spa Specialist" : "Strictly Female Clients Sanctuary")
                        .font(.titleSmall)
                        .foregroundColor(LipslayPalette.ink)
                    Text(isMaleExpert
                         ? "Certified male specialist providing professional men's grooming, deep tissue & athletic recovery at home."
                         : "Dedicated home salon & spa services exclusively for female clients and families.")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((isMaleExpert ? LipslayPalette.navBlue : LipslayPalette.coral).opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("Professional Overview")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Text(bio.isEmpty ? "\(expertName) is a certified Lipslay home beauty & wellness professional delivering 5-star salon & spa treatments at your doorstep across the UAE." : bio)
                    .font(.bodyMedium)
                    .foregroundColor(LipslayPalette.body)
                    .lineSpacing(4)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("Hygiene & Privacy Guarantee")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Label("Single-use sterilized disposables & sealed kits", systemImage: "checkmark.circle.fill")
                    .font(.bodySmall).foregroundColor(LipslayPalette.emerald)
                Label("Protected in-app chat & HD calls — personal numbers stay private", systemImage: "lock.shield.fill")
                    .font(.bodySmall).foregroundColor(LipslayPalette.emerald)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .padding(.horizontal, 20)
    }

    // MARK: - Tab 5: Policies & Operating Territories

    private var policiesAndZonesTab: some View {
        let displayZones = zones.isEmpty
            ? ["Dubai Marina", "Downtown Dubai", "JVC", "Business Bay", "Palm Jumeirah", "JLT", "Al Barsha", "Sharjah Al Nahda", "Al Majaz"]
            : zones
        let filteredZones = zoneSearch.isEmpty
            ? displayZones
            : displayZones.filter { $0.lowercased().contains(zoneSearch.lowercased()) }

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Doorstep Service Coverage Territories (\(displayZones.count))")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundColor(LipslayPalette.mute)
                    TextField("Search neighborhood / area…", text: $zoneSearch)
                        .textFieldStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(LipslayPalette.pageBg)
                .clipShape(Capsule())

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                    ForEach(filteredZones.prefix(36), id: \.self) { z in
                        Text(z)
                            .font(.labelSmall)
                            .foregroundColor(LipslayPalette.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(LipslayPalette.pageBg)
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(16)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))

            VStack(alignment: .leading, spacing: 8) {
                Text("Booking & Platform Policies")
                    .font(.titleMedium)
                    .foregroundColor(LipslayPalette.ink)
                Text("• Free rescheduling up to 4 hours before appointment.\n• All communications and payments are protected inside the Lipslay App.\n• 100% Satisfaction & Quality Score Guarantee.")
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.mute)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .padding(.horizontal, 20)
    }

    private var resolvedExpertSlug: String {
        let s = detail?.string("slug") ?? ""
        if !s.isEmpty { return s }
        return expertSummary.string("slug")
    }

    private var resolvedExpertCity: String {
        let candidates = [
            detail?.string("seo_city") ?? "",
            expertSummary.string("seo_city"),
            expertSummary.string("city"),
            session.selectedCity
        ]
        for c in candidates {
            let trimmed = c.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed.lowercased() != "all" {
                return trimmed
            }
        }
        return "dubai"
    }

    private func applyEngagement(mediaKey: String, engagement: PortfolioMediaEngagement) {
        portfolioEngagement[mediaKey] = engagement
        if engagement.saved {
            savedLookKeys.insert(mediaKey)
        } else {
            savedLookKeys.remove(mediaKey)
        }
    }

    private func togglePortfolioSave(media: LipslayJSON, fallbackImg: String, caption: String) async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        let mediaKey = PortfolioMediaKey.resolve(for: media)
        guard !mediaKey.isEmpty, expertId > 0 else {
            portfolioError = "Unable to save this portfolio item."
            return
        }
        let currentlySaved = portfolioEngagement[mediaKey]?.saved ?? (savedLookKeys.contains(mediaKey) || media.bool("saved"))
        let nextSaved = !currentlySaved
        var updatedEng = portfolioEngagement[mediaKey] ?? PortfolioMediaEngagement(
            liked: media.bool("liked"),
            likeCount: media.int("like_count"),
            commentCount: media.int("comment_count"),
            saved: currentlySaved
        )
        updatedEng.saved = nextSaved
        applyEngagement(mediaKey: mediaKey, engagement: updatedEng)
        portfolioError = nil

        do {
            let res = try await api.post("/portfolio/save", [
                "media_key": mediaKey,
                "staff_user_id": expertId,
                "city": resolvedExpertCity,
                "slug": resolvedExpertSlug,
                "thumb": fallbackImg,
                "caption": caption
            ])
            updatedEng.saved = res.bool("saved", default: nextSaved)
            applyEngagement(mediaKey: mediaKey, engagement: updatedEng)
        } catch {
            updatedEng.saved = currentlySaved
            applyEngagement(mediaKey: mediaKey, engagement: updatedEng)
            portfolioError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }

    // MARK: - API Calls (`LOCK-152`: Strictly Specialist's Own Services Only!)

    private func loadProfile() async {
        isLoading = true
        defer { isLoading = false }
        let slug = expertSummary.string("slug")
        let candidatePaths: [String] = {
            var arr: [String] = []
            if expertId > 0 { arr.append("/staff/\(expertId)") }
            if !slug.isEmpty { arr.append("/staff/\(slug)") }
            return arr
        }()

        for path in candidatePaths {
            if let obj = try? await api.get(path) {
                let exp = obj.json("expert").raw != nil ? obj.json("expert") : obj
                detail = exp
                isFavorite = exp.bool("is_favorite", default: obj.bool("is_favorite"))
                isFollowing = exp.bool("is_following", default: obj.bool("is_following"))

                let svcs = !exp.jsonArray("services").isEmpty ? exp.jsonArray("services") : obj.jsonArray("services")
                services = svcs

                let port = !exp.jsonArray("images").isEmpty
                    ? exp.jsonArray("images")
                    : (!exp.jsonArray("portfolio").isEmpty ? exp.jsonArray("portfolio") : obj.jsonArray("images"))
                if !port.isEmpty {
                    portfolio = port
                }

                let revs = !exp.jsonArray("reviews").isEmpty ? exp.jsonArray("reviews") : obj.jsonArray("reviews")
                if !revs.isEmpty {
                    reviews = revs
                }

                let team = !exp.jsonArray("team").isEmpty
                    ? exp.jsonArray("team")
                    : (!exp.jsonArray("specialists").isEmpty
                        ? exp.jsonArray("specialists")
                        : (!exp.jsonArray("staff_members").isEmpty ? exp.jsonArray("staff_members") : obj.jsonArray("team")))
                if !team.isEmpty {
                    teamMembers = team
                }

                let zArr = !exp.stringArray("zones").isEmpty ? exp.stringArray("zones") : obj.stringArray("zones")
                if !zArr.isEmpty {
                    zones = zArr
                }
                break
            }
        }

        // Enrich portfolio (like_count, comment_count, liked, saved, videos, canonical media_key)
        let activeSlug = resolvedExpertSlug
        if !activeSlug.isEmpty,
           let encCity = resolvedExpertCity.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let encSlug = activeSlug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
           let beautyRes = try? await api.get("/beauty/\(encCity)/p/\(encSlug)") {
            let enrichedPort = beautyRes.jsonArray("portfolio")
            if !enrichedPort.isEmpty {
                portfolio = enrichedPort
                for item in enrichedPort {
                    let mk = PortfolioMediaKey.resolve(for: item)
                    if !mk.isEmpty {
                        let savedFlag = item.bool("saved")
                        if savedFlag { savedLookKeys.insert(mk) }
                        portfolioEngagement[mk] = PortfolioMediaEngagement(
                            liked: item.bool("liked"),
                            likeCount: item.int("like_count"),
                            commentCount: item.int("comment_count"),
                            saved: savedFlag
                        )
                    }
                }
            }
        }

        if reviews.isEmpty && expertId > 0 {
            if let revRes = try? await api.get("/staff/\(expertId)/reviews") {
                let arr = !revRes.jsonArray("reviews").isEmpty ? revRes.jsonArray("reviews") : revRes.jsonArray("data")
                if !arr.isEmpty {
                    reviews = arr
                }
            }
        }
        // LOCK-152: Intentionally DO NOT query `/search?category=...` when `services` is empty!
    }

    private func toggleFavorite() async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        isFavorite.toggle()
        _ = try? await api.post("/experts/favorite", ["staff_user_id": expertId])
    }

    private func toggleFollow() async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        guard expertId > 0 else { return }
        let previous = isFollowing
        isFollowing.toggle()
        do {
            _ = try await api.post("/v1/users/\(expertId)/follow")
        } catch {
            isFollowing = previous
        }
    }

    private func startChatWithExpert() async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        if let res = try? await api.post("/messenger/open", ["staff_user_id": expertId, "user_id": expertId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : res
            openedConversation = conv
            navigateToChat = true
        } else {
            openedConversation = LipslayJSON([
                "id": expertId,
                "uuid": "\(expertId)",
                "name": expertName,
                "title": expertName,
                "peer_name": expertName
            ])
            navigateToChat = true
        }
    }

    private func startCallWithExpert(video: Bool) async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        guard expertId > 0 else { return }
        if let res = try? await api.post("/messenger/open", ["staff_user_id": expertId, "user_id": expertId]) {
            let conv = res.json("conversation").raw != nil ? res.json("conversation") : res
            let cid = conv.int("id") != 0 ? conv.int("id") : conv.int("conversation_id")
            let uuid = conv.string("uuid", default: cid > 0 ? "\(cid)" : "")
            guard !uuid.isEmpty else { return }
            await MainActor.run {
                CallCenter.shared.startOutgoingCall(
                    chatUuid: uuid,
                    peerName: expertName,
                    peerAvatar: MediaURL.resolve(expertAvatar),
                    video: video
                )
            }
        }
    }
}
