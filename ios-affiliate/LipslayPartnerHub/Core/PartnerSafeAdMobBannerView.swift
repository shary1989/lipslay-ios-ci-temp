import SwiftUI
import UIKit
import Foundation
#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

// MARK: - LOCK-164 Safe Placement-Guarded AdMob Banner (`ca-app-pub-6566929492108799~9311407369`)

/// Discreet inline AdMob banner that queries `GET /api/v1/ads/placement-decision` before rendering
/// and automatically hides whenever the creator is on a paid Creator Cloud tier (`Creator Pro` / `Studio Max`)
/// or when `eligible == false`.
struct PartnerSafeAdMobBannerView: View {
    let placement: String

    static let canonicalAppId = "ca-app-pub-6566929492108799~9311407369"
    static let canonicalBannerAdUnitId = "ca-app-pub-6566929492108799/1404997181"

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var isPlacementEligible: Bool = false
    @State private var resolvedAdUnitId: String = PartnerSafeAdMobBannerView.canonicalBannerAdUnitId
    @State private var isAdLoaded: Bool = false
    @State private var didFailToLoad: Bool = false
    @State private var availableWidth: CGFloat = 0
    @State private var adaptiveBannerHeight: CGFloat = 50

    init(placement: String = "partner_discover_inline") {
        self.placement = placement
    }

    private var isPaidCreatorCloudPlan: Bool {
        viewModel.activeCloudPlanEnum != .starter
    }

    private var decisionRefreshKey: String {
        "\(placement)|\(viewModel.isAuthenticated)|\(viewModel.activeCloudPlanEnum.rawValue)"
    }

    var body: some View {
        Group {
            #if canImport(GoogleMobileAds)
            if !isPaidCreatorCloudPlan && isPlacementEligible && !didFailToLoad {
                let bannerWidth = availableWidth > 0 ? availableWidth : 320
                VStack(spacing: 4) {
                    if isAdLoaded {
                        HStack {
                            Text("SPONSORED")
                                .font(.system(size: 8.5, weight: .bold))
                                .tracking(0.7)
                                .foregroundStyle(PartnerHubTheme.textSecondary.opacity(0.75))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                    }

                    PartnerGADBannerRepresentable(
                        adUnitID: resolvedAdUnitId,
                        adWidth: bannerWidth,
                        adaptiveHeight: $adaptiveBannerHeight,
                        isAdLoaded: $isAdLoaded,
                        didFailToLoad: $didFailToLoad
                    )
                    .frame(width: bannerWidth, height: adaptiveBannerHeight)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, isAdLoaded ? 6 : 0)
                }
                .frame(height: isAdLoaded ? (adaptiveBannerHeight + 24) : 1)
                .opacity(isAdLoaded ? 1.0 : 0.01)
                .clipped()
                .background(
                    Group {
                        if isAdLoaded {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(PartnerHubTheme.cardSurface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 0.8)
                                )
                        }
                    }
                )
                .animation(.easeInOut(duration: 0.22), value: isAdLoaded)
            }
            #endif
        }
        .frame(maxWidth: .infinity)
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        let w = floor(proxy.size.width)
                        if w > 0 && abs(w - availableWidth) > 1 {
                            availableWidth = w
                        }
                    }
                    .onChange(of: proxy.size.width) { _, newWidth in
                        let w = floor(newWidth)
                        if w > 0 && abs(w - availableWidth) > 1 {
                            availableWidth = w
                        }
                    }
            }
        )
        .task(id: decisionRefreshKey) {
            await evaluatePlacementDecision()
        }
    }

    @MainActor
    private func evaluatePlacementDecision() async {
        if isPaidCreatorCloudPlan {
            isPlacementEligible = false
            isAdLoaded = false
            return
        }

        let origin = PartnerURLNormalizer.defaultOrigin.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let encodedPlacement = placement.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? placement
        let urlString = "\(origin)/api/v1/ads/placement-decision?placement=\(encodedPlacement)&app_package=com.lipslay.partnerhub&platform=ios"
        guard let url = URL(string: urlString) else {
            isPlacementEligible = false
            return
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ios", forHTTPHeaderField: "X-App-Platform")
        request.setValue("partner-hub", forHTTPHeaderField: "X-Lipslay-App")
        if let token = KeychainService.shared.readToken(), !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                isPlacementEligible = false
                return
            }

            let dataNode = (root["data"] as? [String: Any]) ?? root
            let adFreeFlag = Self.readBool(dataNode, keys: ["ad_free", "is_ad_free", "is_paid_plan"])
                ?? Self.readBool(root, keys: ["ad_free", "is_ad_free", "is_paid_plan"])
                ?? false

            if adFreeFlag || isPaidCreatorCloudPlan {
                isPlacementEligible = false
                isAdLoaded = false
                return
            }

            let eligible = Self.readBool(dataNode, keys: ["eligible", "allow_ad", "allow_ads", "show_ad", "allowed"])
                ?? Self.readBool(root, keys: ["eligible", "allow_ad", "allow_ads", "show_ad", "allowed"])
                ?? false

            if let serverUnit = Self.readString(dataNode, keys: ["ios_ad_unit_id", "ad_unit_id", "banner_ad_unit_id"])
                ?? Self.readString(root, keys: ["ios_ad_unit_id", "ad_unit_id", "banner_ad_unit_id"]),
               serverUnit.hasPrefix("ca-app-pub-"),
               serverUnit.contains("/") {
                resolvedAdUnitId = serverUnit
            } else {
                resolvedAdUnitId = Self.canonicalBannerAdUnitId
            }

            didFailToLoad = false
            isPlacementEligible = eligible
        } catch {
            isPlacementEligible = false
        }
    }

    private static func readBool(_ dict: [String: Any], keys: [String]) -> Bool? {
        for key in keys {
            if let b = dict[key] as? Bool { return b }
            if let n = dict[key] as? NSNumber { return n.boolValue }
            if let s = dict[key] as? String {
                let lower = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if ["true", "1", "yes"].contains(lower) { return true }
                if ["false", "0", "no"].contains(lower) { return false }
            }
        }
        return nil
    }

    private static func readString(_ dict: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let s = dict[key] as? String {
                let clean = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty && clean.lowercased() != "null" {
                    return clean
                }
            }
        }
        return nil
    }
}

#if canImport(GoogleMobileAds)
private struct PartnerGADBannerRepresentable: UIViewRepresentable {
    let adUnitID: String
    let adWidth: CGFloat
    @Binding var adaptiveHeight: CGFloat
    @Binding var isAdLoaded: Bool
    @Binding var didFailToLoad: Bool

    final class Coordinator: NSObject, GADBannerViewDelegate, @unchecked Sendable {
        @Binding var isAdLoaded: Bool
        @Binding var didFailToLoad: Bool
        var loadedUnitID: String?
        var loadedWidth: CGFloat?

        init(isAdLoaded: Binding<Bool>, didFailToLoad: Binding<Bool>) {
            _isAdLoaded = isAdLoaded
            _didFailToLoad = didFailToLoad
        }

        func bannerViewDidReceiveAd(_ bannerView: GADBannerView) {
            DispatchQueue.main.async {
                self.didFailToLoad = false
                self.isAdLoaded = true
            }
        }

        func bannerView(_ bannerView: GADBannerView, didFailToReceiveAdWithError error: Error) {
            DispatchQueue.main.async {
                self.isAdLoaded = false
                self.didFailToLoad = true
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(isAdLoaded: $isAdLoaded, didFailToLoad: $didFailToLoad)
    }

    func makeUIView(context: Context) -> GADBannerView {
        let clampedWidth = max(320, adWidth)
        let adaptiveSize = GADCurrentOrientationAnchoredAdaptiveBannerAdSizeWithWidth(clampedWidth)
        let banner = GADBannerView(adSize: adaptiveSize)
        banner.adUnitID = adUnitID
        banner.delegate = context.coordinator
        banner.backgroundColor = .clear
        banner.rootViewController = Self.resolveRootViewController()
        context.coordinator.loadedUnitID = adUnitID
        context.coordinator.loadedWidth = clampedWidth
        let resolvedHeight = max(50, adaptiveSize.size.height)
        DispatchQueue.main.async {
            if abs(self.adaptiveHeight - resolvedHeight) > 0.5 {
                self.adaptiveHeight = resolvedHeight
            }
        }
        banner.load(GADRequest())
        return banner
    }

    func updateUIView(_ uiView: GADBannerView, context: Context) {
        if uiView.rootViewController == nil {
            uiView.rootViewController = Self.resolveRootViewController()
        }
        let clampedWidth = max(320, adWidth)
        let widthChanged = abs((context.coordinator.loadedWidth ?? 0) - clampedWidth) > 1
        if context.coordinator.loadedUnitID != adUnitID || widthChanged {
            let adaptiveSize = GADCurrentOrientationAnchoredAdaptiveBannerAdSizeWithWidth(clampedWidth)
            uiView.adSize = adaptiveSize
            context.coordinator.loadedUnitID = adUnitID
            context.coordinator.loadedWidth = clampedWidth
            uiView.adUnitID = adUnitID
            let resolvedHeight = max(50, adaptiveSize.size.height)
            DispatchQueue.main.async {
                if abs(self.adaptiveHeight - resolvedHeight) > 0.5 {
                    self.adaptiveHeight = resolvedHeight
                }
            }
            uiView.load(GADRequest())
        }
    }

    private static func resolveRootViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        var current = window?.rootViewController
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }
}
#endif
