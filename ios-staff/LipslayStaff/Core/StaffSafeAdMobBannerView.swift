import SwiftUI
import UIKit
#if canImport(GoogleMobileAds)
import GoogleMobileAds
#endif

// MARK: - LOCK-164 Canonical Staff iOS Safe AdMob Banner (`ca-app-pub-6566929492108799/2210812395`)

struct StaffSafeAdMobBannerView: View {
    let placement: String

    @ObservedObject private var session = StaffSessionStore.shared
    @State private var isEligible: Bool = false
    @State private var isAdLoaded: Bool = false
    @State private var adLoadFailed: Bool = false

    static let canonicalAppId = "ca-app-pub-6566929492108799~4106347995"
    static let canonicalAdUnitId = "ca-app-pub-6566929492108799/2210812395"

    private static let receptionistNames: Set<String> = [
        "aqsa", "saman", "ayesha", "zainab", "nadia"
    ]

    static func isReceptionistExcluded(session: StaffSessionStore = .shared) -> Bool {
        let cleanEmail = session.email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if cleanEmail == "aqsa1@lipslay.ae" || cleanEmail == "aqsa@lipslay.ae" {
            return true
        }
        let role = (UserDefaults.standard.string(forKey: "staff_role") ?? "").lowercased()
        let designation = (UserDefaults.standard.string(forKey: "staff_designation") ?? "").lowercased()
        if role.contains("reception") || designation.contains("reception") {
            return true
        }
        let cleanName = session.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let firstToken = cleanName.components(separatedBy: .whitespacesAndNewlines).first ?? ""
        if receptionistNames.contains(cleanName) || receptionistNames.contains(firstToken) {
            return true
        }
        return false
    }

    var body: some View {
        Group {
            #if canImport(GoogleMobileAds)
            if session.isLoggedIn && !Self.isReceptionistExcluded(session: session) && isEligible && !adLoadFailed {
                VStack(spacing: 4) {
                    if isAdLoaded {
                        HStack {
                            Text("SPONSORED PARTNER SPOTLIGHT")
                                .font(.system(size: 8.5, weight: .bold))
                                .tracking(0.8)
                                .foregroundStyle(StaffTheme.textMuted.opacity(0.75))
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 6)
                    }

                    StaffGADBannerRepresentable(
                        adUnitID: Self.canonicalAdUnitId,
                        onAdLoaded: {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                isAdLoaded = true
                            }
                        },
                        onAdFailed: {
                            isAdLoaded = false
                            adLoadFailed = true
                            isEligible = false
                        }
                    )
                    .frame(width: 320, height: 50)
                    .padding(.bottom, isAdLoaded ? 6 : 0)
                }
                .frame(maxWidth: .infinity)
                .frame(height: isAdLoaded ? 74 : 1)
                .clipped()
                .opacity(isAdLoaded ? 1 : 0.01)
                .background(isAdLoaded ? StaffTheme.surface.opacity(0.85) : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(isAdLoaded ? StaffTheme.border.opacity(0.7) : Color.clear, lineWidth: 1)
                )
            }
            #else
            EmptyView()
            #endif
        }
        .task(id: "\(session.userId)_\(session.email)_\(placement)") {
            await evaluatePlacementEligibility()
        }
    }

    private func evaluatePlacementEligibility() async {
        guard session.isLoggedIn, !Self.isReceptionistExcluded(session: session) else {
            isEligible = false
            isAdLoaded = false
            return
        }

        let encodedPlacement = placement.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? placement
        let path = "/v1/ads/placement-decision?placement=\(encodedPlacement)&app_package=com.lipslay.staff&platform=ios"
        var req = URLRequest(url: StaffApiClient.shared.url(path))
        req.httpMethod = "GET"
        req.timeoutInterval = 10
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("ios-staff", forHTTPHeaderField: "X-App-Platform")
        req.setValue("staff", forHTTPHeaderField: "X-Lipslay-App")
        req.setValue(StaffConfig.versionName, forHTTPHeaderField: "X-App-Version")
        if let token = session.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                isEligible = false
                return
            }
            let parsed = StaffApiClient.parse(data)
            let d = parsed.json("data").raw != nil ? parsed.json("data") : parsed

            if d.bool("is_receptionist") || parsed.bool("is_receptionist") || d.bool("ad_free") || parsed.bool("ad_free") {
                isEligible = false
                return
            }

            let eligibleFlag: Bool
            if d.object?["eligible"] != nil {
                eligibleFlag = d.bool("eligible")
            } else if parsed.object?["eligible"] != nil {
                eligibleFlag = parsed.bool("eligible")
            } else if d.object?["show_ad"] != nil {
                eligibleFlag = d.bool("show_ad")
            } else if d.object?["allowed"] != nil {
                eligibleFlag = d.bool("allowed")
            } else {
                eligibleFlag = false
            }

            if !Self.isReceptionistExcluded(session: session) && eligibleFlag {
                adLoadFailed = false
                isEligible = true
            } else {
                isEligible = false
            }
        } catch {
            isEligible = false
        }
    }
}

#if canImport(GoogleMobileAds)
private struct StaffGADBannerRepresentable: UIViewRepresentable {
    let adUnitID: String
    let onAdLoaded: () -> Void
    let onAdFailed: () -> Void

    final class Coordinator: NSObject, GADBannerViewDelegate {
        var onAdLoaded: () -> Void
        var onAdFailed: () -> Void
        var hasRequestedAd = false

        init(onAdLoaded: @escaping () -> Void, onAdFailed: @escaping () -> Void) {
            self.onAdLoaded = onAdLoaded
            self.onAdFailed = onAdFailed
        }

        func bannerViewDidReceiveAd(_ bannerView: GADBannerView) {
            DispatchQueue.main.async { [weak self] in
                self?.onAdLoaded()
            }
        }

        func bannerView(_ bannerView: GADBannerView, didFailToReceiveAdWithError error: Error) {
            DispatchQueue.main.async { [weak self] in
                self?.onAdFailed()
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onAdLoaded: onAdLoaded, onAdFailed: onAdFailed)
    }

    func makeUIView(context: Context) -> GADBannerView {
        let banner = GADBannerView(adSize: GADAdSizeBanner)
        banner.adUnitID = adUnitID
        banner.backgroundColor = .clear
        banner.delegate = context.coordinator
        if let rootVC = Self.resolveRootViewController() {
            banner.rootViewController = rootVC
            context.coordinator.hasRequestedAd = true
            banner.load(GADRequest())
        }
        return banner
    }

    func updateUIView(_ uiView: GADBannerView, context: Context) {
        context.coordinator.onAdLoaded = onAdLoaded
        context.coordinator.onAdFailed = onAdFailed
        if uiView.rootViewController == nil, let rootVC = Self.resolveRootViewController() {
            uiView.rootViewController = rootVC
        }
        if !context.coordinator.hasRequestedAd, uiView.rootViewController != nil {
            context.coordinator.hasRequestedAd = true
            uiView.load(GADRequest())
        }
    }

    private static func resolveRootViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let keyWin = scene.windows.first(where: { $0.isKeyWindow }), let rvc = keyWin.rootViewController {
                return rvc
            }
            if let firstWin = scene.windows.first, let rvc = firstWin.rootViewController {
                return rvc
            }
        }
        return nil
    }
}
#endif
