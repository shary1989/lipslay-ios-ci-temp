import SwiftUI
import UIKit
import UserNotifications

public final class VelCallAppDelegate: NSObject, UIApplicationDelegate {
    public func application(
        _ application: UIApplication,
        didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
    ) {
        let hex = deviceToken.map { String(format: "%02x", $0) }.joined()
        guard !hex.isEmpty else { return }
        Task {
            await VelCallAPI.shared.registerApnsToken(hex)
        }
    }
}

@main
public struct VelCallApp: App {
    @UIApplicationDelegateAdaptor(VelCallAppDelegate.self) private var appDelegate
    @StateObject private var store = VelCallStore()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            VelCallRootView()
                .environmentObject(store)
                .onOpenURL { url in
                    Task {
                        await store.handleDeepLink(url)
                    }
                }
        }
    }
}

public struct VelCallRootView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var systemScheme

    public init() {}

    private var effectiveScheme: ColorScheme {
        store.preferredColorScheme ?? systemScheme
    }

    private var palette: VelCallPalette {
        VelCallTheme.palette(for: effectiveScheme)
    }

    private var tabLabels: [String] {
        [
            store.tr("chats"),
            store.tr("calls"),
            store.tr("groups"),
            store.tr("contacts"),
            store.tr("profile"),
            store.tr("channels")
        ]
    }

    public var body: some View {
        ZStack {
            if !store.isAuthenticated {
                AuthFlowView()
            } else {
                authenticatedContent
            }
        }
        .preferredColorScheme(store.preferredColorScheme)
        .environment(\.layoutDirection, VelStrings.layoutDirection(for: store.languageCode))
        .fullScreenCover(isPresented: $store.showStatusHubSheet) {
            StatusHubSheetView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
        }
        .fullScreenCover(isPresented: $store.showStatusTextComposer) {
            StatusTextComposerView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
        }
        .fullScreenCover(item: $store.activeStatusViewerRing) { ring in
            StatusFullscreenViewer(ring: ring)
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
        }
    }

    private var authenticatedContent: some View {
        ZStack {
            #if DEBUG
            if store.uitestInitialRoute == "thread", let firstConv = store.conversations.first {
                NavigationStack {
                    ThreadView(conversation: firstConv)
                }
            } else if store.uitestInitialRoute == "status_hub" {
                StatusHubSheetView()
            } else if store.uitestInitialRoute == "status_composer" {
                StatusTextComposerView()
            } else if store.uitestInitialRoute == "status_viewer", let firstRing = store.statusRings.first {
                StatusFullscreenViewer(ring: firstRing)
            } else if store.uitestInitialRoute == "settings_qr" {
                NavigationStack { ProfileQRCodeSheetView() }
            } else if store.uitestInitialRoute == "settings_storage" {
                NavigationStack { StorageAndDataDetailView() }
            } else {
                mainTabbedScaffold
            }
            #else
            mainTabbedScaffold
            #endif

            if let incoming = store.incomingCallBanner, store.activeCall == nil {
                VStack {
                    IncomingCallBannerView(
                        session: incoming,
                        subtitle: incomingSubtitle(for: incoming),
                        onDecline: { Task { await store.declineIncomingCall(incoming) } },
                        onAnswer: { Task { await store.acceptIncomingCall(incoming) } },
                        palette: palette
                    )
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    Spacer()
                }
            }

            if let call = store.activeCall, !store.isCallMinimized {
                CallOverlayView(session: call)
            }

            if let room = store.activeGroupCall, !store.isCallMinimized {
                GroupCallOverlayView(room: room)
            }

            if store.requiresTwoStepVerification {
                TwoStepGateModalView()
            }

            if store.isAppBiometricLocked {
                AppBiometricLockCurtainView(palette: palette)
            }

            if let toast = store.toastMessage {
                VStack {
                    Spacer()
                    toastCapsule(toast)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .animation(.easeInOut(duration: 0.22), value: store.toastMessage)
    }

    private var mainTabbedScaffold: some View {
        VStack(spacing: 0) {
            if (store.activeCall != nil || store.activeGroupCall != nil) && store.isCallMinimized {
                MinimizedActiveCallPillView(palette: palette)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 4)
            }
            GlobalVoiceMiniPlayerBar(palette: palette) { convId in
                if let conv = store.conversations.first(where: { $0.id == convId }) {
                    store.activeThreadJumpConversation = conv
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            AtelierGlassBottomBar(
                selectedTab: $store.selectedTab,
                palette: palette,
                unreadCount: store.totalUnreadChats,
                labels: tabLabels
            )
        }
        .sheet(item: $store.activeThreadJumpConversation) { conv in
            NavigationStack {
                ThreadView(conversation: conv)
                    .environmentObject(store)
            }
        }
    }

    @ViewBuilder
    private var tabContent: some View {
        switch store.selectedTab {
        case 0:
            ChatsView(groupsOnly: false)
        case 1:
            CallHistoryView(showBackButton: false)
        case 2:
            ChatsView(groupsOnly: true)
        case 3:
            ContactsView()
        case 4:
            ProfileSettingsView()
        case 5:
            ChannelsAndCommunitiesView(showBackButton: false)
        default:
            ChatsView(groupsOnly: false)
        }
    }

    private func incomingSubtitle(for session: VCCallSession) -> String {
        let key = session.isVideo ? "incoming_video_call" : "incoming_voice_call"
        let localized = store.tr(key)
        if localized == key || localized.isEmpty {
            return session.isVideo ? "Incoming video call" : "Incoming voice call"
        }
        return localized
    }

    private func toastCapsule(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(palette.textOnOut)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background(
                Capsule(style: .continuous)
                    .fill(palette.bubbleOutBottom)
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(palette.bubbleOutBorder, lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.25), radius: 12, x: 0, y: 6)
            .padding(.horizontal, 24)
            .padding(.bottom, 92)
    }
}

private struct AtelierGlassBottomBar: View {
    @Binding var selectedTab: Int
    let palette: VelCallPalette
    let unreadCount: Int
    let labels: [String]

    private let icons: [String] = [
        "bubble.left.and.bubble.right.fill",
        "phone.fill",
        "person.3.fill",
        "person.crop.rectangle.stack.fill",
        "person.fill",
        "megaphone.fill"
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { index in
                tabButton(index: index)
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .background(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(palette.glass)
            }
            .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.hairline)
                .frame(height: 0.5)
        }
    }

    @ViewBuilder
    private func tabButton(index: Int) -> some View {
        let isSelected = selectedTab == index
        let label = labels.indices.contains(index) ? labels[index] : ""
        let icon = icons.indices.contains(index) ? icons[index] : "circle"

        Button {
            if selectedTab != index {
                VelCallHaptics.selection()
                selectedTab = index
            }
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(palette.goldSoft)
                            .frame(width: 46, height: 30)
                    }
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? palette.goldInk : palette.textSecondary)
                        .frame(width: 46, height: 30)
                        .overlay(alignment: .topTrailing) {
                            if index == 0 && unreadCount > 0 {
                                AtelierUnreadBadge(count: unreadCount, hasMention: false, palette: palette)
                                    .offset(x: 10, y: -7)
                            }
                        }
                }
                Text(label)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? palette.goldInk : palette.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct IncomingCallBannerView: View {
    let session: VCCallSession
    let subtitle: String
    let onDecline: () -> Void
    let onAnswer: () -> Void
    let palette: VelCallPalette

    var body: some View {
        HStack(spacing: 12) {
            avatarView

            VStack(alignment: .leading, spacing: 2) {
                Text(session.peerName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button(action: onDecline) {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(palette.danger))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)

            Button(action: onAnswer) {
                Image(systemName: session.isVideo ? "video.fill" : "phone.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.bg)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(palette.gold))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(palette.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(palette.gold.opacity(0.7), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 16, x: 0, y: 8)
    }

    private var avatarView: some View {
        ZStack {
            Circle().fill(palette.goldSoft)
            Text(initials(session.peerName))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(palette.goldInk)
        }
        .frame(width: 42, height: 42)
        .overlay(alignment: .bottomTrailing) {
            Circle()
                .fill(palette.gold)
                .frame(width: 16, height: 16)
                .overlay(
                    Image(systemName: session.isVideo ? "video.fill" : "phone.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(palette.bg)
                )
                .overlay(
                    Circle().stroke(palette.card, lineWidth: 2)
                )
        }
    }

    private func initials(_ name: String) -> String {
        let parts = name.split(separator: " ").map { String($0) }
        let first = parts.first?.first.map { String($0) } ?? ""
        let second = parts.dropFirst().first?.first.map { String($0) } ?? ""
        let combined = (first + second).uppercased()
        return combined.isEmpty ? "?" : combined
    }
}