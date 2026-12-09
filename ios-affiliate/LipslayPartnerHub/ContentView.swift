import SwiftUI

/// Root Luxury Influencer Super-App Shell (`Discover`, `Chats`, Center `+ Create` Pill, `Studio`, `Profile` & `Partner Tiers`).
struct ContentView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var voipManager = PartnerVoipCallManager.shared

    private var shouldShowCreatorHeader: Bool {
        !(viewModel.selectedTab == .chats && !viewModel.messengerPath.isEmpty)
    }

    private var callFullScreenPresentedBinding: Binding<Bool> {
        Binding(
            get: {
                voipManager.incomingCall != nil || (voipManager.activeCall != nil && !voipManager.isMinimized)
            },
            set: { presented in
                if !presented && voipManager.activeCall != nil {
                    voipManager.isMinimized = true
                }
            }
        )
    }

    var body: some View {
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                if let activeCall = voipManager.activeCall, voipManager.isMinimized {
                    ongoingCallReturnPill(activeCall)
                }

                if shouldShowCreatorHeader {
                    CreatorStoryHeaderBar()
                        .environmentObject(viewModel)
                }

                Group {
                    switch viewModel.selectedTab {
                    case .marketplace:
                        MarketplaceTabView()
                    case .reels:
                        PartnerReelsAffiliateTabView()
                    case .chats:
                        UniversalMessengerInboxView()
                    case .studio:
                        PartnerStudioTabView()
                    case .loyaltyVault:
                        LoyaltyVaultTabView()
                    case .wallet:
                        UnifiedWalletTabView()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(PartnerHubTheme.canvas.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if shouldShowCreatorHeader {
                    CreatorFloatingBottomDock()
                        .environmentObject(viewModel)
                }
            }
            .tint(PartnerHubTheme.roseCoral)

            if let message = viewModel.bannerMessage {
                statusBanner(message: message, isError: viewModel.bannerIsError)
                    .padding(.top, (voipManager.activeCall != nil && voipManager.isMinimized) ? 48 : 8)
                    .padding(.horizontal, 16)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(20)
            }
        }
        .fullScreenCover(isPresented: callFullScreenPresentedBinding) {
            if let incoming = voipManager.incomingCall {
                PartnerIncomingCallSheetView(session: incoming)
            } else if voipManager.activeCall != nil {
                PartnerActiveCallSheetView()
            }
        }
        .sheet(isPresented: $viewModel.showQuickCreateSheet) {
            CreatorQuickCreateSheet()
                .environmentObject(viewModel)
                .presentationDetents([.height(410), .medium])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $viewModel.showAuthSheet) {
            AuthSignInSheet()
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $viewModel.showQuickLeadSheet) {
            QuickLeadSalesView(isSheetModal: true)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $viewModel.showCloudPlansSheet) {
            CreatorCloudPlansSheet()
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $viewModel.showContextualHelpSheet) {
            CreatorContextualHelpSheet(contextTopic: viewModel.contextualHelpTopic)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $viewModel.showSmartContactsSheet) {
            AffiliateSmartContactsSheet(initialTab: viewModel.smartContactsInitialTab)
                .environmentObject(viewModel)
        }
        .onChange(of: viewModel.isAuthenticated) { _, authenticated in
            if authenticated {
                voipManager.startIncomingCallWatcherIfNeeded()
                voipManager.syncVoipTokenIfAuthenticated()
                PartnerSoketiRealtimeClient.shared.connectIfAuthenticated(userId: viewModel.currentUser?.id)
                Task {
                    await PartnerPushNotificationManager.shared.syncApnsTokenIfAuthenticated()
                }
            } else {
                voipManager.stopIncomingCallWatcher()
                PartnerSoketiRealtimeClient.shared.disconnect()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            switch newPhase {
            case .active:
                if viewModel.isAuthenticated {
                    voipManager.startIncomingCallWatcherIfNeeded()
                    PartnerSoketiRealtimeClient.shared.connectIfAuthenticated(userId: viewModel.currentUser?.id)
                } else {
                    voipManager.stopIncomingCallWatcher()
                    PartnerSoketiRealtimeClient.shared.disconnect()
                }
                Task {
                    await viewModel.handleAppForegroundContactsHeartbeatAndSync()
                    await viewModel.processDueScheduledMessages()
                }
            case .background:
                Task {
                    await viewModel.handleAppBackgroundHeartbeat()
                }
            default:
                break
            }
        }
        .alert("Monthly Cloud Quota Notice", isPresented: $viewModel.showQuotaNoticeAlert) {
            Button("View Plans & Quotas") {
                viewModel.openCloudPlansSheet(clearQuotaNotice: false)
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(
                viewModel.quotaExceededAlertMessage
                    ?? "You've reached your monthly cloud automation quota for this cycle. Partner links, WhatsApp sharing, and 50% Quick Leads remain unlimited and free!"
            )
        }
        .task {
            if viewModel.isAuthenticated {
                voipManager.startIncomingCallWatcherIfNeeded()
                voipManager.syncVoipTokenIfAuthenticated()
                PartnerSoketiRealtimeClient.shared.connectIfAuthenticated(userId: viewModel.currentUser?.id)
                await PartnerPushNotificationManager.shared.syncApnsTokenIfAuthenticated()
            } else {
                voipManager.stopIncomingCallWatcher()
                PartnerSoketiRealtimeClient.shared.disconnect()
            }
            await viewModel.refreshAllData()
        }
    }

    private func ongoingCallReturnPill(_ session: PartnerVoipCallSession) -> some View {
        Button {
            PartnerHaptics.lightImpact()
            voipManager.isMinimized = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: session.video ? "video.fill" : "phone.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)

                Text("Ongoing Call — Tap to Return • \(voipManager.formattedDuration)")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(session.peerName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(PartnerHubTheme.emerald)
            .clipShape(Capsule())
            .padding(.horizontal, 12)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .shadow(color: PartnerHubTheme.emerald.opacity(0.32), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ongoing Call with \(session.peerName), Tap to Return, \(voipManager.formattedDuration)")
    }

    private func statusBanner(message: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "sparkles")
                .foregroundStyle(isError ? .white : PartnerHubTheme.champagneLight)
            Text(message)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            isError
                ? AnyShapeStyle(PartnerHubTheme.crimson)
                : AnyShapeStyle(PartnerHubTheme.velvetHeroGradient)
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .strokeBorder(PartnerHubTheme.champagneGold.opacity(isError ? 0.0 : 0.38), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.20), radius: 10, y: 4)
        .onTapGesture {
            viewModel.bannerMessage = nil
        }
    }
}

// MARK: - Story-Ring `@handle` Creator Top Header

struct CreatorStoryHeaderBar: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @ObservedObject private var themeManager = PartnerThemeManager.shared

    var body: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(compact: false)
            headerRow(compact: true)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(PartnerHubTheme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(PartnerHubTheme.cardBorder)
                .frame(height: 0.8)
        }
    }

    @ViewBuilder
    private func headerRow(compact: Bool) -> some View {
        HStack(spacing: compact ? 6 : 10) {
            Button {
                PartnerHaptics.lightImpact()
                if viewModel.isAuthenticated {
                    viewModel.selectedTab = .wallet
                } else {
                    viewModel.showAuthSheet = true
                }
            } label: {
                HStack(spacing: compact ? 7 : 10) {
                    CreatorStoryRingAvatar(
                        name: viewModel.resolvedCreatorDisplayName,
                        avatarUrl: viewModel.currentUser?.avatarUrl,
                        size: compact ? 34 : 38,
                        ringWidth: 2.4,
                        showVerifiedBadge: viewModel.isAuthenticated && viewModel.isCertifiedCreator
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(viewModel.resolvedCreatorHandle)
                                .font(.system(size: compact ? 13 : 14, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)

                            if !viewModel.isAuthenticated {
                                Text("Sign In")
                                    .font(.system(size: 10, weight: .bold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(PartnerHubTheme.roseCoral)
                                    .padding(.horizontal, compact ? 5 : 6)
                                    .padding(.vertical, 2)
                                    .background(PartnerHubTheme.roseCoral.opacity(0.12))
                                    .clipShape(Capsule())
                            }
                        }

                        Text(
                            viewModel.isAuthenticated
                                ? "\(viewModel.walletSummary.loyaltyVault.currentTier.rawValue) Partner"
                                : "Guest Preview • Free to join"
                        )
                            .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                            .foregroundStyle(PartnerHubTheme.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer(minLength: compact ? 4 : 6)

            HStack(spacing: compact ? 4 : 5) {
                let isWalletSelected = (viewModel.selectedTab == .wallet || viewModel.selectedTab == .loyaltyVault)
                Button {
                    PartnerHaptics.lightImpact()
                    viewModel.selectedTab = .wallet
                } label: {
                    Group {
                        if compact {
                            Image(systemName: "wallet.pass.fill")
                                .font(.system(size: 11, weight: .bold))
                                .frame(width: 28, height: 28)
                                .background(
                                    isWalletSelected
                                        ? AnyShapeStyle(PartnerHubTheme.createPillGradient)
                                        : AnyShapeStyle(PartnerHubTheme.cardSurface)
                                )
                                .clipShape(Circle())
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            isWalletSelected ? Color.clear : PartnerHubTheme.cardBorder,
                                            lineWidth: 0.9
                                        )
                                )
                        } else {
                            HStack(spacing: 3) {
                                Image(systemName: "wallet.pass.fill")
                                    .font(.system(size: 10, weight: .bold))
                                Text("Wallet")
                                    .font(.system(size: 11, weight: .bold))
                                    .lineLimit(1)
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(
                                isWalletSelected
                                    ? AnyShapeStyle(PartnerHubTheme.createPillGradient)
                                    : AnyShapeStyle(PartnerHubTheme.cardSurface)
                            )
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(
                                        isWalletSelected ? Color.clear : PartnerHubTheme.cardBorder,
                                        lineWidth: 0.9
                                    )
                            )
                        }
                    }
                    .foregroundStyle(isWalletSelected ? .white : PartnerHubTheme.textPrimary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open Partner Wallet & Tiers")

                let isStarterPlan = (viewModel.activeCloudPlanEnum == .starter)
                Button {
                    viewModel.openCloudPlansSheet()
                } label: {
                    Text(viewModel.activeCloudPlanEnum.compactPillLabel)
                        .font(.system(size: 11, weight: .heavy))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundStyle(isStarterPlan ? PartnerHubTheme.textPrimary : PartnerHubTheme.obsidianDeep)
                        .padding(.horizontal, compact ? 7 : 8)
                        .padding(.vertical, 7)
                        .background(
                            isStarterPlan
                                ? AnyShapeStyle(PartnerHubTheme.cardSurface)
                                : AnyShapeStyle(PartnerHubTheme.champagneGradient)
                        )
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isStarterPlan ? PartnerHubTheme.cardBorder : PartnerHubTheme.champagneGold.opacity(0.65),
                                    lineWidth: 0.9
                                )
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("View Plans & Quotas")

                Button {
                    themeManager.toggle()
                } label: {
                    Image(systemName: themeManager.isDark ? "sun.max.fill" : "moon.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.champagneGold)
                        .frame(width: 28, height: 28)
                        .background(PartnerHubTheme.cardSurface)
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Toggle Theme")

                Button {
                    viewModel.copyBioShopLinkToClipboard()
                } label: {
                    Image(systemName: "link")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.roseCoral)
                        .frame(width: 28, height: 28)
                        .background(PartnerHubTheme.roseCoral.opacity(0.12))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy Creator Bio Link")

                Button {
                    viewModel.openQuickLeadModal()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("50%")
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(PartnerHubTheme.emerald)
                    .padding(.horizontal, compact ? 7 : 8)
                    .padding(.vertical, 7)
                    .background(PartnerHubTheme.emerald.opacity(0.14))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open 10-Second 50% Commission Quick Lead")
            }
            .fixedSize(horizontal: true, vertical: false)
            .layoutPriority(1)
        }
    }
}

// MARK: - 5-Item Floating Creator Bottom Dock (`Discover` | `Reels` | `+ Create` | `Chats` | `Studio`)

struct CreatorFloatingBottomDock: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    var body: some View {
        HStack(spacing: 0) {
            dockTabButton(
                title: "Discover",
                icon: "flame.fill",
                isSelected: viewModel.selectedTab == .marketplace,
                badgeCount: 0
            ) {
                PartnerHaptics.lightImpact()
                viewModel.selectedTab = .marketplace
            }

            dockTabButton(
                title: "Reels",
                icon: "play.square.stack.fill",
                isSelected: viewModel.selectedTab == .reels,
                badgeCount: 0
            ) {
                PartnerHaptics.lightImpact()
                viewModel.selectedTab = .reels
            }

            // Center Glowing Gold `+ Create` Pill
            Button {
                guard PartnerActionDebouncer.shared.allow("dock.quick_create") else { return }
                PartnerHaptics.lightImpact()
                viewModel.showQuickCreateSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .black))
                    Text("Create")
                        .font(.system(size: 12, weight: .heavy))
                        .lineLimit(1)
                }
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(PartnerHubTheme.goldButtonInk)
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .background(PartnerHubTheme.champagneGradient)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(PartnerHubTheme.champagneLight.opacity(0.65), lineWidth: 0.9)
                )
                .shadow(color: PartnerHubTheme.champagneGold.opacity(0.42), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .offset(y: -4)
            .padding(.horizontal, 4)
            .accessibilityLabel("Open Creator Quick-Create Sheet")

            dockTabButton(
                title: "Chats",
                icon: "bubble.left.and.bubble.right.fill",
                isSelected: viewModel.selectedTab == .chats,
                badgeCount: viewModel.totalUnreadChats
            ) {
                PartnerHaptics.lightImpact()
                viewModel.selectedTab = .chats
            }

            dockTabButton(
                title: "Studio",
                icon: "sparkles",
                isSelected: viewModel.selectedTab == .studio,
                badgeCount: 0
            ) {
                PartnerHaptics.lightImpact()
                if viewModel.selectedTab == .studio && viewModel.isStudioShowingSubTool {
                    viewModel.returnToStudioHub()
                } else {
                    viewModel.isStudioShowingSubTool = false
                    viewModel.selectedTab = .studio
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .background(PartnerHubTheme.dockBackground, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 16, y: 6)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    private func dockTabButton(
        title: String,
        icon: String,
        isSelected: Bool,
        badgeCount: Int,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: isSelected ? .bold : .medium))
                        .foregroundStyle(isSelected ? PartnerHubTheme.atelierGoldAccent : PartnerHubTheme.textSecondary)
                        .frame(height: 20)

                    if badgeCount > 0 {
                        Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(PartnerHubTheme.roseCoralSolid)
                            .clipShape(Capsule())
                            .offset(x: 9, y: -5)
                    }
                }

                Text(title)
                    .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                    .foregroundStyle(isSelected ? PartnerHubTheme.atelierGoldAccent : PartnerHubTheme.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Center `+ Create` Obsidian Velvet Quick-Create Sheet

struct CreatorQuickCreateSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    private var cleanBioPath: String {
        viewModel.resolvedBioShopUrl.replacingOccurrences(of: "https://", with: "")
    }

    private let gridColumns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ZStack {
            PartnerHubTheme.velvetHeroGradient
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Creator Quick-Create")
                            .font(PartnerHubTheme.editorialFont(size: 22, weight: .semibold))
                            .foregroundStyle(.white)
                        Text("Launch a viral post, Multi-Live room, or 50% Quick Lead in one tap")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.14))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                }

                LazyVGrid(columns: gridColumns, spacing: 12) {
                    quickCreateTile(
                        icon: "bolt.badge.automatic.fill",
                        badge: "1-TAP",
                        title: "1-Tap Social Post",
                        subtitle: "TikTok · IG · Shorts",
                        tint: PartnerHubTheme.roseCoralSolid
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            viewModel.openStudioTool(.autoPost)
                        }
                    }

                    quickCreateTile(
                        icon: "dot.radiowaves.left.and.right",
                        badge: "5 CH",
                        title: "Go Multi-Live",
                        subtitle: "Stream 5 Channels",
                        tint: PartnerHubTheme.velvetOrchid
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            viewModel.openStudioTool(.multiLive)
                        }
                    }

                    quickCreateTile(
                        icon: "phone.arrow.up.right.fill",
                        badge: "50% EARN",
                        title: "Drop 50% Lead",
                        subtitle: "10s Concierge Handoff",
                        tint: PartnerHubTheme.emerald
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                            viewModel.openQuickLeadModal()
                        }
                    }

                    quickCreateTile(
                        icon: "wand.and.stars",
                        badge: "AI HOOK",
                        title: "AI Viral Script",
                        subtitle: "EN · UR · AR · TL",
                        tint: PartnerHubTheme.champagneGold
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            viewModel.openStudioTool(.toolkit)
                        }
                    }
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MY BIO-SHOP & PROMO CODE")
                            .font(.system(size: 10, weight: .bold))
                            .tracking(0.6)
                            .foregroundStyle(PartnerHubTheme.champagneLight)
                        Text("\(cleanBioPath) • \(viewModel.resolvedPrimaryPromoCode)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.90))
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            viewModel.copyBioShopLinkToClipboard()
                        }
                    } label: {
                        Text("Copy Bio")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(PartnerHubTheme.obsidianDeep)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(PartnerHubTheme.champagneGradient)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(13)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(PartnerHubTheme.champagneGold.opacity(0.28), lineWidth: 1)
                )

                Spacer(minLength: 0)
            }
            .padding(20)
        }
    }

    private func quickCreateTile(
        icon: String,
        badge: String,
        title: String,
        subtitle: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(tint.opacity(0.85))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Spacer()
                    Text(badge)
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12))
                        .clipShape(Capsule())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.09))
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }
}
