import SwiftUI
import UIKit

/// Atelier Watch & Earn + Partner Beauty Showcase / Bonus Spin Wheel Card
/// (100% Apple Guideline 3.1.1-safe complimentary reward — zero payment / zero IAP).
struct CustomerWatchAndEarnCard: View {
    var onRewardClaimed: (() async -> Void)? = nil

    @ObservedObject private var session = SessionStore.shared
    @State private var isStartingSession = false
    @State private var activeSession: WatchAndEarnSession?
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api

    struct WatchAndEarnSession: Identifiable {
        let id: String
        let partnerName: String
        let showcaseTitle: String
        let showcaseSubtitle: String
        let durationSeconds: Int
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles.tv.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    Text("WATCH & EARN • BONUS WHEEL")
                        .font(.system(size: 10.5, weight: .heavy))
                        .kerning(0.9)
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                }
                Spacer()
                Text("FREE REWARD")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(LipslayPalette.luxeGoldChampagne)
                    .clipShape(Capsule())
            }

            Text("Partner Beauty Showcase & Spin Wheel")
                .font(.titleMedium)
                .foregroundStyle(.white)

            Text("Watch a 15-second curated UAE Partner Beauty Showcase and spin the Atelier Bonus Wheel to claim complimentary Lipslay Wallet Coins.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.86))

            if let status = statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                    Text(status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                .padding(10)
                .background(Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            if let err = errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color(hex: 0xFCA5A5))
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(hex: 0xFEE2E2))
                    Spacer()
                }
                .padding(10)
                .background(Color.black.opacity(0.28))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            Button {
                Task { await startAdSession() }
            } label: {
                HStack(spacing: 8) {
                    if isStartingSession {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 16, weight: .bold))
                        Text("Watch 15s Showcase & Spin Wheel")
                            .font(.system(size: 13.5, weight: .heavy))
                    }
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(LipslayPalette.luxeGoldChampagne)
                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isStartingSession)
        }
        .padding(18)
        .background(LipslayGradients.heroNavy)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(LipslayPalette.luxeGoldChampagne.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .sheet(item: $activeSession) { sess in
            CustomerWatchAndEarnShowcaseSheet(
                adSession: sess,
                onClaimed: { serverMessage in
                    statusMessage = serverMessage
                    errorMessage = nil
                    Task {
                        await AppEnvironment.shared.wallet.fetchBalance()
                        await AppEnvironment.shared.wallet.fetchStatement()
                        await onRewardClaimed?()
                    }
                },
                onFailed: { errText in
                    errorMessage = errText
                }
            )
        }
    }

    @MainActor
    private func startAdSession() async {
        guard session.isLoggedIn else {
            DeepLinks.loginGate.stash(true)
            return
        }
        isStartingSession = true
        errorMessage = nil
        statusMessage = nil
        defer { isStartingSession = false }

        do {
            let res = try await api.post("/rewards/start-ad-session", [
                "reward_type": "wallet_coins",
                "ad_format": "rewarded"
            ])
            let root = res.json("data").object != nil ? res.json("data") : res
            let sid = root.string(
                "ad_session_id",
                default: root.string(
                    "session_id",
                    default: res.string("ad_session_id", default: root.string("id"))
                )
            )
            guard !sid.isEmpty else {
                errorMessage = res.string("message", default: "Unable to start reward session. Please try again.")
                return
            }
            let partner = root.string("partner_name", default: "Lipslay Atelier UAE Partners")
            let title = root.string("title", default: "2026 Bridal Glow, Moroccan Hammam & Gel Couture")
            let sub = root.string("subtitle", default: "Verified at-home specialists across Dubai, Abu Dhabi & Sharjah")
            let dur = max(15, root.int("duration_seconds", default: 15))
            activeSession = WatchAndEarnSession(
                id: sid,
                partnerName: partner,
                showcaseTitle: title,
                showcaseSubtitle: sub,
                durationSeconds: dur
            )
        } catch {
            errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

struct CustomerWatchAndEarnShowcaseSheet: View {
    let adSession: CustomerWatchAndEarnCard.WatchAndEarnSession
    let onClaimed: (String) -> Void
    let onFailed: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var remainingSeconds: Int
    @State private var showcaseCompleted = false
    @State private var slideIndex = 0

    // Spin Wheel State
    @State private var wheelRotation: Double = 0
    @State private var hasSpunWheel = false
    @State private var isSpinning = false
    @State private var isClaiming = false
    @State private var selectedSliceLabel = ""
    @State private var claimStatusMessage: String?
    @State private var claimErrorMessage: String?

    private let api = AppEnvironment.shared.api
    private let showcaseSlides: [(badge: String, title: String, detail: String, icon: String, accent: Color)] = [
        ("ATELIER SALON", "Signature Bridal & Red-Carpet Glam", "Book vetted female hair & makeup artists directly to your UAE residence.", "sparkles", Color(hex: 0xE11D48)),
        ("ROYAL HAMMAM", "Authentic Moroccan Bath & Spa Rituals", "Warm argan steam, black soap exfoliation & aromatherapy at home.", "drop.fill", Color(hex: 0xD97706)),
        ("NAIL COUTURE", "24-Shade Russian Gel & BIAB Studio", "Sterilized salon tools & custom nail art delivered anywhere in UAE.", "paintbrush.pointed.fill", Color(hex: 0x7C3AED))
    ]
    private let wheelSegments: [String] = [
        "+5 Coins", "+15 Coins", "+10 Coins", "+25 Coins", "+50 Coins", "+100 Gems"
    ]

    init(
        adSession: CustomerWatchAndEarnCard.WatchAndEarnSession,
        onClaimed: @escaping (String) -> Void,
        onFailed: @escaping (String) -> Void
    ) {
        self.adSession = adSession
        self.onClaimed = onClaimed
        self.onFailed = onFailed
        _remainingSeconds = State(initialValue: adSession.durationSeconds)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    // Partner Beauty Showcase Spotlight (15-second timer)
                    let slide = showcaseSlides[slideIndex % showcaseSlides.count]
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text(slide.badge)
                                .font(.system(size: 10, weight: .heavy))
                                .kerning(0.8)
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(slide.accent)
                                .clipShape(Capsule())
                            Spacer()
                            HStack(spacing: 5) {
                                Image(systemName: showcaseCompleted ? "checkmark.circle.fill" : "timer")
                                    .foregroundColor(showcaseCompleted ? LipslayPalette.emerald : LipslayPalette.luxeGoldChampagne)
                                Text(showcaseCompleted ? "Showcase Complete" : "\(remainingSeconds)s")
                                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                                    .foregroundColor(.white)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.black.opacity(0.45))
                            .clipShape(Capsule())
                        }

                        HStack(spacing: 12) {
                            Image(systemName: slide.icon)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(LipslayPalette.luxeGoldChampagne)
                                .frame(width: 54, height: 54)
                                .background(Color.white.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(adSession.partnerName)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(LipslayPalette.luxeGoldChampagne)
                                Text(slide.title)
                                    .font(.titleSmall)
                                    .foregroundColor(.white)
                                Text(slide.detail)
                                    .font(.caption)
                                    .foregroundColor(.white.opacity(0.82))
                            }
                        }

                        let progress = Double(adSession.durationSeconds - remainingSeconds) / Double(max(1, adSession.durationSeconds))
                        ProgressView(value: min(1.0, max(0.0, progress)))
                            .tint(LipslayPalette.luxeGoldChampagne)
                    }
                    .padding(16)
                    .background(LipslayGradients.heroNavy)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))

                    // Atelier Bonus Spin Wheel
                    VStack(spacing: 14) {
                        Text("Atelier Bonus Spin Wheel")
                            .font(.headlineSmall)
                            .foregroundStyle(LipslayPalette.ink)

                        ZStack {
                            // Top Pointer
                            VStack {
                                Image(systemName: "arrowtriangle.down.fill")
                                    .font(.title3)
                                    .foregroundStyle(LipslayPalette.coral)
                                Spacer()
                            }
                            .frame(height: 226)
                            .zIndex(2)

                            // Rotating Wheel
                            ZStack {
                                Circle()
                                    .fill(
                                        AngularGradient(
                                            colors: [
                                                LipslayPalette.coral,
                                                Color(hex: 0x0F172A),
                                                LipslayPalette.luxeGold,
                                                Color(hex: 0x7C3AED),
                                                LipslayPalette.emerald,
                                                LipslayPalette.navBlue,
                                                LipslayPalette.coral
                                            ],
                                            center: .center
                                        )
                                    )
                                    .frame(width: 196, height: 196)
                                    .overlay(Circle().stroke(LipslayPalette.luxeGoldChampagne, lineWidth: 4))

                                ForEach(0..<wheelSegments.count, id: \.self) { idx in
                                    let angle = Double(idx) * 60.0
                                    Text(wheelSegments[idx])
                                        .font(.system(size: 10, weight: .heavy))
                                        .foregroundStyle(.white)
                                        .shadow(color: .black.opacity(0.6), radius: 2)
                                        .offset(y: -66)
                                        .rotationEffect(.degrees(angle))
                                }

                                Circle()
                                    .fill(Color.white)
                                    .frame(width: 44, height: 44)
                                    .overlay(
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 18, weight: .bold))
                                            .foregroundStyle(LipslayPalette.coral)
                                    )
                            }
                            .rotationEffect(.degrees(wheelRotation))
                        }

                        if !selectedSliceLabel.isEmpty {
                            Text("Wheel Bonus: \(selectedSliceLabel)")
                                .font(.titleSmall)
                                .foregroundStyle(LipslayPalette.coral)
                        }

                        if let msg = claimStatusMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(LipslayPalette.emerald)
                                Text(msg)
                                    .font(.bodySmall.weight(.semibold))
                                    .foregroundStyle(LipslayPalette.ink)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity)
                            .background(LipslayPalette.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        if let err = claimErrorMessage {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(LipslayPalette.danger)
                                Text(err)
                                    .font(.bodySmall)
                                    .foregroundStyle(LipslayPalette.danger)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity)
                            .background(LipslayPalette.danger.opacity(0.1))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        if claimStatusMessage != nil {
                            LipslayPrimaryButton(title: "Back to Wallet", icon: "checkmark.circle.fill") {
                                dismiss()
                            }
                        } else {
                            LipslayPrimaryButton(
                                title: showcaseCompleted
                                    ? (hasSpunWheel ? "Claim Wallet Coins" : "Spin & Claim Coins")
                                    : "Watch Showcase (\(remainingSeconds)s)…",
                                icon: showcaseCompleted ? "gift.fill" : "clock.fill",
                                enabled: showcaseCompleted && !isSpinning && !isClaiming,
                                busy: isSpinning || isClaiming
                            ) {
                                Task { await spinAndClaim() }
                            }
                        }
                    }
                    .padding(16)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Partner Beauty Showcase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task {
                while !Task.isCancelled && remainingSeconds > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    if remainingSeconds > 0 {
                        remainingSeconds -= 1
                        if remainingSeconds % 5 == 0 {
                            slideIndex += 1
                        }
                    }
                }
                if remainingSeconds == 0 {
                    showcaseCompleted = true
                }
            }
        }
        .presentationDetents([.large])
    }

    @MainActor
    private func spinAndClaim() async {
        guard showcaseCompleted else { return }
        claimErrorMessage = nil

        if !hasSpunWheel {
            isSpinning = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let pickedIndex = Int.random(in: 0..<wheelSegments.count)
            let extraTurns = 1080.0
            let targetAngle = extraTurns + Double(360 - (pickedIndex * 60))
            withAnimation(.easeOut(duration: 2.2)) {
                wheelRotation += targetAngle
            }
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            selectedSliceLabel = wheelSegments[pickedIndex]
            hasSpunWheel = true
            isSpinning = false
        }

        isClaiming = true
        defer { isClaiming = false }

        do {
            let res = try await api.post("/rewards/claim-ad-reward", [
                "ad_session_id": adSession.id,
                "ad_completed": 1,
                "reward_type": "wallet_coins",
                "ad_format": "rewarded"
            ])
            let root = res.json("data").object != nil ? res.json("data") : res
            let msg = res.string("message").isEmpty
                ? root.string("message", default: "Complimentary Wallet Coins credited to your account!")
                : res.string("message")
            claimStatusMessage = msg
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onClaimed(msg)
        } catch {
            let errText = (error as? ApiError)?.message ?? error.localizedDescription
            claimErrorMessage = errText
            onFailed(errText)
        }
    }
}
