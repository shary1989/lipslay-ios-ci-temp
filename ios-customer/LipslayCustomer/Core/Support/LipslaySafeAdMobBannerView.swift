import SwiftUI
import UIKit
#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

/// `LOCK-164` Safe AdMob Banner View (`ca-app-pub-6566929492108799/6263210222`).
/// First consults `GET /v1/ads/placement-decision` for `com.lipslay.Customerapp` (`platform=ios`)
/// and hides completely whenever `eligible == false` or no ad fills.
struct LipslaySafeAdMobBannerView: View {
    var placement: String = "chat_inbox_bottom"

    static let canonicalCustomerBannerUnitId = "ca-app-pub-6566929492108799/6263210222"

    @State private var decisionResolved = false
    @State private var isEligible = false
    @State private var resolvedAdUnitId: String = Self.canonicalCustomerBannerUnitId
    @State private var isAdLoaded = false
    @State private var didFailToLoad = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        Group {
            #if canImport(GoogleMobileAds)
            if decisionResolved && isEligible && !didFailToLoad {
                VStack(spacing: 2) {
                    if isAdLoaded {
                        Text("SPONSORED")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(LipslayPalette.subtle)
                            .kerning(0.6)
                    }
                    GADBannerContainerRepresentable(
                        adUnitID: resolvedAdUnitId,
                        isLoaded: $isAdLoaded,
                        didFail: $didFailToLoad
                    )
                    .frame(width: 320, height: 50)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isAdLoaded ? 62 : 1)
                .opacity(isAdLoaded ? 1.0 : 0.01)
                .clipped()
                .padding(.vertical, isAdLoaded ? 6 : 0)
            }
            #endif
        }
        .task(id: placement) {
            await resolvePlacementDecision()
        }
    }

    @MainActor
    private func resolvePlacementDecision() async {
        let encodedPlacement = placement.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? placement
        let path = "/v1/ads/placement-decision?placement=\(encodedPlacement)&app_package=com.lipslay.Customerapp&platform=ios"

        if let res = try? await api.get(path, ttlSeconds: 180) {
            let root = res.json("data").object != nil ? res.json("data") : res
            if root.object?["eligible"] != nil {
                isEligible = root.bool("eligible", default: true)
            } else if res.object?["eligible"] != nil {
                isEligible = res.bool("eligible", default: true)
            } else {
                isEligible = true
            }

            let serverUnit = root.string("ad_unit_id", default: res.string("ad_unit_id"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if serverUnit.hasPrefix("ca-app-pub-") && serverUnit.contains("/") {
                resolvedAdUnitId = serverUnit
            } else {
                resolvedAdUnitId = Self.canonicalCustomerBannerUnitId
            }
        } else {
            // Fail closed when placement decision endpoint is unreachable so transient errors never show ads to VIP / Ad-Free users
            isEligible = false
            resolvedAdUnitId = Self.canonicalCustomerBannerUnitId
        }
        decisionResolved = true
    }
}

#if canImport(GoogleMobileAds)
private struct GADBannerContainerRepresentable: UIViewRepresentable {
    let adUnitID: String
    @Binding var isLoaded: Bool
    @Binding var didFail: Bool

    final class Coordinator: NSObject, GADBannerViewDelegate {
        var parent: GADBannerContainerRepresentable
        var loadedUnitID: String = ""

        init(parent: GADBannerContainerRepresentable) {
            self.parent = parent
        }

        func bannerViewDidReceiveAd(_ bannerView: GADBannerView) {
            DispatchQueue.main.async {
                self.parent.didFail = false
                self.parent.isLoaded = true
            }
        }

        func bannerView(_ bannerView: GADBannerView, didFailToReceiveAdWithError error: Error) {
            DispatchQueue.main.async {
                self.parent.isLoaded = false
                self.parent.didFail = true
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> GADBannerView {
        let banner = GADBannerView(adSize: GADAdSizeBanner)
        banner.backgroundColor = .clear
        banner.delegate = context.coordinator
        configureAndLoadIfNeeded(banner, coordinator: context.coordinator)
        return banner
    }

    func updateUIView(_ uiView: GADBannerView, context: Context) {
        context.coordinator.parent = self
        configureAndLoadIfNeeded(uiView, coordinator: context.coordinator)
    }

    private func configureAndLoadIfNeeded(_ banner: GADBannerView, coordinator: Coordinator) {
        if banner.rootViewController == nil {
            banner.rootViewController = Self.activeRootViewController()
        }
        guard !adUnitID.isEmpty, coordinator.loadedUnitID != adUnitID, banner.rootViewController != nil else {
            return
        }
        coordinator.loadedUnitID = adUnitID
        banner.adUnitID = adUnitID
        banner.load(GADRequest())
    }

    private static func activeRootViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyRoot = scenes.flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController {
            return keyRoot
        }
        return scenes.flatMap({ $0.windows }).first?.rootViewController
    }
}
#endif
