import SwiftUI
import UIKit

#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

// MARK: - LOCK-164 Canonical Driver Safe AdMob Banner (Bookings List Footer Only — NEVER on Maps or Active Navigation Modals)
enum DriverAdMobConfig {
    static let canonicalAppId = "ca-app-pub-6566929492108799~5563734048"
    static let canonicalBannerUnitId = "ca-app-pub-6566929492108799/6657323869"
    static let placementKey = "dashboard_safe_banner"
    static let appPackage = "com.lipslay.driverpartner"
}

@MainActor
final class DriverAdPlacementController: ObservableObject {
    @Published var isAllowed: Bool = false
    @Published var resolvedAdUnitId: String = DriverAdMobConfig.canonicalBannerUnitId
    @Published var didReceiveAd: Bool = false
    @Published var didFailAd: Bool = false

    private var hasEvaluated = false

    func evaluatePlacementIfNeeded() async {
        guard !hasEvaluated else { return }
        hasEvaluated = true

        guard DriverSessionStore.shared.isLoggedIn else {
            isAllowed = false
            return
        }

        do {
            let res = try await DriverAPIClient.shared.get(
                "v1/ads/placement-decision",
                query: [
                    "placement": DriverAdMobConfig.placementKey,
                    "app_package": DriverAdMobConfig.appPackage,
                    "platform": "ios"
                ]
            )
            let node = res.dict("data") ?? res.dict("decision") ?? res
            let action = node.string("action", fallback: node.string("decision")).lowercased()
            if ["block", "deny", "disabled", "off", "hide"].contains(action) {
                isAllowed = false
                return
            }

            let explicitBoolKeys = ["allow", "allowed", "show_ad", "show", "enabled"]
            var explicitDecision: Bool?
            for key in explicitBoolKeys {
                if node[key] != nil {
                    explicitDecision = node.bool(key)
                    break
                } else if res[key] != nil {
                    explicitDecision = res.bool(key)
                    break
                }
            }

            let allowed = explicitDecision ?? true
            guard allowed else {
                isAllowed = false
                return
            }

            let serverUnit = node.string("ad_unit_id", fallback: node.string("unit_id", fallback: res.string("ad_unit_id")))
            if serverUnit.hasPrefix("ca-app-pub-6566929492108799/") {
                resolvedAdUnitId = serverUnit
            } else {
                resolvedAdUnitId = DriverAdMobConfig.canonicalBannerUnitId
            }
            didFailAd = false
            isAllowed = true
        } catch {
            // Fail closed when placement-decision denies or is unreachable
            isAllowed = false
        }
    }
}

#if canImport(GoogleMobileAds)
private struct DriverGADBannerRepresentable: UIViewRepresentable {
    let adUnitId: String
    let onAdLoaded: () -> Void
    let onAdFailed: () -> Void

    final class Coordinator: NSObject, GADBannerViewDelegate {
        let onAdLoaded: () -> Void
        let onAdFailed: () -> Void
        var loadedUnitId: String?

        init(onAdLoaded: @escaping () -> Void, onAdFailed: @escaping () -> Void) {
            self.onAdLoaded = onAdLoaded
            self.onAdFailed = onAdFailed
        }

        func bannerViewDidReceiveAd(_ bannerView: GADBannerView) {
            Task { @MainActor in
                self.onAdLoaded()
            }
        }

        func bannerView(_ bannerView: GADBannerView, didFailToReceiveAdWithError error: Error) {
            Task { @MainActor in
                self.onAdFailed()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onAdLoaded: onAdLoaded, onAdFailed: onAdFailed)
    }

    func makeUIView(context: Context) -> GADBannerView {
        let banner = GADBannerView(adSize: GADAdSizeBanner)
        banner.adUnitID = adUnitId
        banner.delegate = context.coordinator
        banner.backgroundColor = .clear
        banner.rootViewController = Self.topRootViewController()
        context.coordinator.loadedUnitId = adUnitId
        banner.load(GADRequest())
        return banner
    }

    func updateUIView(_ uiView: GADBannerView, context: Context) {
        if uiView.rootViewController == nil {
            uiView.rootViewController = Self.topRootViewController()
        }
        if context.coordinator.loadedUnitId != adUnitId {
            context.coordinator.loadedUnitId = adUnitId
            uiView.adUnitID = adUnitId
            uiView.load(GADRequest())
        }
    }

    private static func topRootViewController() -> UIViewController? {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            if let keyWin = windowScene.windows.first(where: { $0.isKeyWindow }),
               let root = keyWin.rootViewController {
                return root
            }
            if let firstRoot = windowScene.windows.first?.rootViewController {
                return firstRoot
            }
        }
        return nil
    }
}
#endif

struct DriverSafeAdMobBannerView: View {
    @StateObject private var controller = DriverAdPlacementController()

    var body: some View {
        Group {
            #if canImport(GoogleMobileAds)
            if controller.isAllowed && !controller.didFailAd {
                VStack(spacing: 4) {
                    if controller.didReceiveAd {
                        Text("SPONSORED PARTNER OFFER")
                            .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.secondary.opacity(0.75))
                            .tracking(0.6)
                    }
                    DriverGADBannerRepresentable(
                        adUnitId: controller.resolvedAdUnitId,
                        onAdLoaded: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                controller.didReceiveAd = true
                            }
                        },
                        onAdFailed: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                controller.didFailAd = true
                                controller.didReceiveAd = false
                            }
                        }
                    )
                    .frame(width: 320, height: 50)
                    .opacity(controller.didReceiveAd ? 1.0 : 0.01)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, controller.didReceiveAd ? 8 : 0)
                .background(
                    Group {
                        if controller.didReceiveAd {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        } else {
                            Color.clear
                        }
                    }
                )
            }
            #endif
        }
        .task {
            await controller.evaluatePlacementIfNeeded()
        }
    }
}
