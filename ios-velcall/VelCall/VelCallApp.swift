import SwiftUI

@main
public struct VelCallApp: App {
    @StateObject private var store = VelCallStore()

    public init() {}

    public var body: some Scene {
        WindowGroup {
            VelCallRootView()
                .environmentObject(store)
                .preferredColorScheme(store.preferredColorScheme)
                .onOpenURL { url in
                    guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                          let sid = comps.queryItems?.first(where: { $0.name == "session_id" })?.value,
                          sid.hasPrefix("cs_") else { return }
                    Task {
                        if (try? await VelCallAPI.shared.verifyPlusCheckout(sessionId: sid)) == true {
                            await store.loadPlusData()
                            store.showToast("VelCall Plus activated!")
                        }
                    }
                }
        }
    }
}

private struct VelCallRootView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme

    private var palette: VelCallPalette { .forScheme(scheme) }

    var body: some View {
        ZStack {
            if store.isAuthenticated {
                TabView {
                    ChatsView(groupsOnly: false)
                        .tabItem { Label("Chats", systemImage: "bubble.left.and.bubble.right") }
                    ChatsView(groupsOnly: true)
                        .tabItem { Label("Groups", systemImage: "person.3") }
                    ContactsView()
                        .tabItem { Label("Contacts", systemImage: "person.crop.rectangle.stack") }
                    ProfileSettingsView()
                        .tabItem { Label("Profile", systemImage: "person.circle") }
                }
                .tint(palette.gold)
            } else {
                AuthFlowView()
            }

            if let activeCall = store.activeCall {
                CallOverlayView(session: activeCall)
                    .transition(.opacity)
            }

            if let toast = store.toastMessage {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(palette.gold)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(palette.bubbleOut))
                        .overlay(Capsule().stroke(palette.gold, lineWidth: 1))
                        .padding(.bottom, 84)
                }
                .transition(.opacity)
            }
        }
    }
}
