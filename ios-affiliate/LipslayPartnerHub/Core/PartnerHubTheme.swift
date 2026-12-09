import SwiftUI
import Combine
import UIKit

/// Theme mode for Partner Hub (`System`, `Light` Warm Atelier Ivory, `Dark` Deep Obsidian).
enum PartnerThemeMode: String, CaseIterable {
    case system
    case light
    case dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
final class PartnerThemeManager: ObservableObject {
    static let shared = PartnerThemeManager()

    @Published var mode: PartnerThemeMode {
        didSet {
            UserDefaults.standard.set(mode.rawValue, forKey: key)
            applyInterfaceStyle()
        }
    }

    private let key = "partnerhub_theme_mode"

    private init() {
        let raw = UserDefaults.standard.string(forKey: key) ?? PartnerThemeMode.system.rawValue
        self.mode = PartnerThemeMode(rawValue: raw) ?? .system
        Task { @MainActor [weak self] in
            self?.applyInterfaceStyle()
        }
    }

    private var activeSystemIsDark: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let screen = (scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first)?.screen {
            return screen.traitCollection.userInterfaceStyle == .dark
        }
        return false
    }

    var isDark: Bool {
        switch mode {
        case .system: return activeSystemIsDark
        case .light: return false
        case .dark: return true
        }
    }

    func toggle() {
        PartnerHaptics.lightImpact()
        mode = isDark ? .light : .dark
    }

    func applyInterfaceStyle() {
        let style = mode.uiInterfaceStyle
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// Supported display currencies for Unified Wallet equivalent preview (`AED` settlement base + GCC/USD pegged equivalents).
enum PartnerDisplayCurrency: String, CaseIterable, Codable, Identifiable, Sendable {
    case aed = "AED"
    case sar = "SAR"
    case qar = "QAR"
    case omr = "OMR"
    case bhd = "BHD"
    case usd = "USD"

    var id: String { rawValue }

    var flagEmoji: String {
        switch self {
        case .aed: return "🇦🇪"
        case .sar: return "🇸🇦"
        case .qar: return "🇶🇦"
        case .omr: return "🇴🇲"
        case .bhd: return "🇧🇭"
        case .usd: return "🇺🇸"
        }
    }

    var fractionDigits: Int {
        switch self {
        case .omr, .bhd:
            return 3
        case .aed, .sar, .qar, .usd:
            return 2
        }
    }

    /// Standard pegged exchange rate from `1.00 AED` when server `currency_rates` is not yet loaded.
    var fallbackRateFromAed: Double {
        switch self {
        case .aed: return 1.0
        case .sar: return 1.0204
        case .qar: return 0.9926
        case .omr: return 0.1048
        case .bhd: return 0.1026
        case .usd: return 0.2723
        }
    }
}

/// Dubai Atelier v3 Ivory (`#F6F2EA`) & Deep Obsidian (`#07090F`) + Champagne Gold (`#F1D58A -> #D4AF37 -> #8F6619`) & Rose-Coral (`#E11D48`) Luxury Influencer Super-App Design System.
enum PartnerHubTheme {
    // MARK: - Adaptive Atelier v3 Ivory (Light) & Obsidian (Dark) Surfaces

    /// Screen background: Warm Atelier Ivory (`#F6F2EA`) in Light Mode, Deep Obsidian (`#07090F`) in Dark Mode.
    static let canvas = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 7.0 / 255.0, green: 9.0 / 255.0, blue: 15.0 / 255.0, alpha: 1.0)
            : UIColor(red: 246.0 / 255.0, green: 242.0 / 255.0, blue: 234.0 / 255.0, alpha: 1.0)
    })

    /// Card surface: Crisp Editorial White (`#FFFFFF`) in Light Mode, Elevated Obsidian Card (`#0F131C`) in Dark Mode.
    static let cardSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 15.0 / 255.0, green: 19.0 / 255.0, blue: 28.0 / 255.0, alpha: 1.0)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    })

    /// Subtle chip/input surface: Soft Atelier Sand (`#EFE9DD`) in Light Mode, Muted Slate (`#171C28`) in Dark Mode.
    static let subtleSurface = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 23.0 / 255.0, green: 28.0 / 255.0, blue: 40.0 / 255.0, alpha: 1.0)
            : UIColor(red: 239.0 / 255.0, green: 233.0 / 255.0, blue: 221.0 / 255.0, alpha: 1.0)
    })

    /// 1pt hairline border: Warm Atelier Sand (`#E9E2D5`) in Light Mode, Translucent Ivory Hairline (`rgba(255,255,255,0.12)`) in Dark Mode.
    static let cardBorder = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(white: 1.0, alpha: 0.12)
            : UIColor(red: 233.0 / 255.0, green: 226.0 / 255.0, blue: 213.0 / 255.0, alpha: 1.0)
    })

    /// High-contrast headline ink (`#0B0F17` Light / `#F5EFE3` Dark).
    static let textPrimary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 245.0 / 255.0, green: 239.0 / 255.0, blue: 227.0 / 255.0, alpha: 1.0)
            : UIColor(red: 11.0 / 255.0, green: 15.0 / 255.0, blue: 23.0 / 255.0, alpha: 1.0)
    })

    /// Muted editorial metadata & disclaimer ink (`#5A6270` Light / `#B2BAC8` Dark).
    static let textSecondary = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 178.0 / 255.0, green: 186.0 / 255.0, blue: 200.0 / 255.0, alpha: 1.0)
            : UIColor(red: 90.0 / 255.0, green: 98.0 / 255.0, blue: 112.0 / 255.0, alpha: 1.0)
    })

    /// Floating dock surface with translucent Atelier v3 glass tint.
    static let dockBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 15.0 / 255.0, green: 19.0 / 255.0, blue: 28.0 / 255.0, alpha: 0.90)
            : UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.92)
    })

    // MARK: - Luxury Brand Accents

    /// Dark Ink for Champagne Gold CTAs (`#140F05`)
    static let goldButtonInk = Color(red: 20.0 / 255.0, green: 15.0 / 255.0, blue: 5.0 / 255.0)
    /// Adaptive Atelier Gold accent for Light/Dark icons & selected dock tabs (`#8F6619` Light / `#F1D58A` Dark)
    static let atelierGoldAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 241.0 / 255.0, green: 213.0 / 255.0, blue: 138.0 / 255.0, alpha: 1.0)
            : UIColor(red: 143.0 / 255.0, green: 102.0 / 255.0, blue: 25.0 / 255.0, alpha: 1.0)
    })
    /// Deep Obsidian Velvet (`#161122`)
    static let obsidian = Color(red: 22.0 / 255.0, green: 17.0 / 255.0, blue: 34.0 / 255.0)
    /// Midnight Obsidian (`#07090F`)
    static let obsidianDeep = Color(red: 7.0 / 255.0, green: 9.0 / 255.0, blue: 15.0 / 255.0)
    /// Elevated Velvet Plum (`#271636`)
    static let velvetPlum = Color(red: 39.0 / 255.0, green: 22.0 / 255.0, blue: 54.0 / 255.0)
    /// Champagne Gold (`#D4AF37`)
    static let champagneGold = Color(red: 212.0 / 255.0, green: 175.0 / 255.0, blue: 55.0 / 255.0)
    /// Soft Champagne Highlight (`#FDE68A`)
    static let champagneLight = Color(red: 253.0 / 255.0, green: 230.0 / 255.0, blue: 138.0 / 255.0)
    /// Rose-Coral Signature Accent (`#E11D48` Light / `#FB7185` Dark)
    static let roseCoral = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 251.0 / 255.0, green: 113.0 / 255.0, blue: 133.0 / 255.0, alpha: 1.0)
            : UIColor(red: 225.0 / 255.0, green: 29.0 / 255.0, blue: 72.0 / 255.0, alpha: 1.0)
    })
    /// Crisp Rose-Coral Solid (`#E11D48`) for high-contrast white-text buttons
    static let roseCoralSolid = Color(red: 225.0 / 255.0, green: 29.0 / 255.0, blue: 72.0 / 255.0)
    /// Vivid Rose Pink (`#EC4899`)
    static let rosePink = Color(red: 236.0 / 255.0, green: 72.0 / 255.0, blue: 153.0 / 255.0)
    /// Velvet Orchid (`#9333EA`)
    static let velvetOrchid = Color(red: 147.0 / 255.0, green: 51.0 / 255.0, blue: 234.0 / 255.0)
    /// Verified Emerald (`#059669` Light / `#34D399` Dark)
    static let emerald = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 52.0 / 255.0, green: 211.0 / 255.0, blue: 153.0 / 255.0, alpha: 1.0)
            : UIColor(red: 5.0 / 255.0, green: 150.0 / 255.0, blue: 105.0 / 255.0, alpha: 1.0)
    })
    /// Warm Amber (`#D97706`)
    static let amber = Color(red: 217.0 / 255.0, green: 119.0 / 255.0, blue: 6.0 / 255.0)
    /// Alert Crimson (`#E11D48`)
    static let crimson = Color(red: 225.0 / 255.0, green: 29.0 / 255.0, blue: 72.0 / 255.0)

    // MARK: - Backward-Compatible Semantic Aliases Across All 22 Views

    static let navy = obsidian
    static let navyDeep = obsidianDeep
    static let royalBlue = roseCoralSolid
    static let gold = champagneGold
    static let pageBackground = canvas
    static let cardBackground = cardSurface
    static let inputBackground = subtleSurface
    static let mutedSurface = subtleSurface
    static let subtleBorder = cardBorder

    // MARK: - Luxury Gradients & Editorial Typography

    static let roseCoralGradient = LinearGradient(
        colors: [roseCoralSolid, rosePink],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let velvetHeroGradient = LinearGradient(
        colors: [
            Color(red: 22.0 / 255.0, green: 16.0 / 255.0, blue: 34.0 / 255.0),
            Color(red: 39.0 / 255.0, green: 22.0 / 255.0, blue: 54.0 / 255.0),
            Color(red: 27.0 / 255.0, green: 18.0 / 255.0, blue: 40.0 / 255.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let liveBroadcastVelvetGradient = LinearGradient(
        colors: [
            Color(red: 30.0 / 255.0, green: 16.0 / 255.0, blue: 38.0 / 255.0),
            Color(red: 59.0 / 255.0, green: 15.0 / 255.0, blue: 43.0 / 255.0),
            Color(red: 18.0 / 255.0, green: 12.0 / 255.0, blue: 28.0 / 255.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroGradient = velvetHeroGradient

    static let champagneGradient = LinearGradient(
        colors: [
            Color(red: 241.0 / 255.0, green: 213.0 / 255.0, blue: 138.0 / 255.0), // #F1D58A
            Color(red: 212.0 / 255.0, green: 175.0 / 255.0, blue: 55.0 / 255.0),  // #D4AF37
            Color(red: 143.0 / 255.0, green: 102.0 / 255.0, blue: 25.0 / 255.0)   // #8F6619
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let goldGradient = champagneGradient

    static let createPillGradient = LinearGradient(
        colors: [
            Color(red: 225.0 / 255.0, green: 29.0 / 255.0, blue: 72.0 / 255.0),
            Color(red: 219.0 / 255.0, green: 39.0 / 255.0, blue: 119.0 / 255.0),
            Color(red: 217.0 / 255.0, green: 119.0 / 255.0, blue: 6.0 / 255.0)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let storyRingAngularGradient = AngularGradient(
        gradient: Gradient(colors: [
            Color(red: 244.0 / 255.0, green: 63.0 / 255.0, blue: 94.0 / 255.0),   // #F43F5E
            Color(red: 236.0 / 255.0, green: 72.0 / 255.0, blue: 153.0 / 255.0),  // #EC4899
            Color(red: 245.0 / 255.0, green: 158.0 / 255.0, blue: 11.0 / 255.0),  // #F59E0B
            Color(red: 253.0 / 255.0, green: 230.0 / 255.0, blue: 138.0 / 255.0), // #FDE68A
            Color(red: 244.0 / 255.0, green: 63.0 / 255.0, blue: 94.0 / 255.0)    // #F43F5E
        ]),
        center: .center
    )

    /// Editorial New York Serif display font for Influencer Studio & Feed headlines.
    static func editorialFont(size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .serif)
    }

    /// Curated rich backdrop gradients for 9:16 Vertical Reel Brief Cards when photography is loading or absent.
    static func reelBackdropGradient(index: Int) -> LinearGradient {
        let palettes: [[Color]] = [
            [
                Color(red: 131.0 / 255.0, green: 24.0 / 255.0, blue: 67.0 / 255.0),
                Color(red: 190.0 / 255.0, green: 24.0 / 255.0, blue: 93.0 / 255.0),
                Color(red: 31.0 / 255.0, green: 18.0 / 255.0, blue: 43.0 / 255.0)
            ],
            [
                Color(red: 49.0 / 255.0, green: 46.0 / 255.0, blue: 129.0 / 255.0),
                Color(red: 109.0 / 255.0, green: 40.0 / 255.0, blue: 217.0 / 255.0),
                Color(red: 27.0 / 255.0, green: 19.0 / 255.0, blue: 46.0 / 255.0)
            ],
            [
                Color(red: 120.0 / 255.0, green: 53.0 / 255.0, blue: 15.0 / 255.0),
                Color(red: 180.0 / 255.0, green: 83.0 / 255.0, blue: 9.0 / 255.0),
                Color(red: 28.0 / 255.0, green: 18.0 / 255.0, blue: 32.0 / 255.0)
            ],
            [
                Color(red: 6.0 / 255.0, green: 78.0 / 255.0, blue: 59.0 / 255.0),
                Color(red: 15.0 / 255.0, green: 118.0 / 255.0, blue: 110.0 / 255.0),
                Color(red: 20.0 / 255.0, green: 16.0 / 255.0, blue: 34.0 / 255.0)
            ]
        ]
        let chosen = palettes[abs(index) % palettes.count]
        return LinearGradient(colors: chosen, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

enum AEDFormatter {
    private static let currencyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.groupingSeparator = ","
        f.decimalSeparator = "."
        return f
    }()

    private static let threeDecimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 3
        f.maximumFractionDigits = 3
        f.groupingSeparator = ","
        f.decimalSeparator = "."
        return f
    }()

    private static let integerFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.groupingSeparator = ","
        return f
    }()

    static func aed(_ value: Double, decimals: Bool = true) -> String {
        if decimals {
            let formatted = currencyFormatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
            return "AED \(formatted)"
        } else {
            let formatted = integerFormatter.string(from: NSNumber(value: value)) ?? "\(Int(value.rounded()))"
            return "AED \(formatted)"
        }
    }

    static func converted(
        aedAmount: Double,
        to currency: PartnerDisplayCurrency,
        rates: [String: Double] = [:]
    ) -> String {
        if currency == .aed {
            return aed(aedAmount, decimals: true)
        }
        let upper = currency.rawValue.uppercased()
        let lower = currency.rawValue.lowercased()
        let rate = rates[upper] ?? rates[lower] ?? currency.fallbackRateFromAed
        let convertedValue = aedAmount * (rate > 0 ? rate : currency.fallbackRateFromAed)

        if currency.fractionDigits == 3 {
            let formatted = threeDecimalFormatter.string(from: NSNumber(value: convertedValue))
                ?? String(format: "%.3f", convertedValue)
            return "\(upper) \(formatted)"
        } else {
            let formatted = currencyFormatter.string(from: NSNumber(value: convertedValue))
                ?? String(format: "%.2f", convertedValue)
            return "\(upper) \(formatted)"
        }
    }

    static func compactCount(_ value: Int) -> String {
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000.0)
        }
        if value >= 10_000 {
            return String(format: "%.1fK", Double(value) / 1_000.0)
        }
        return integerFormatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static func pct(_ value: Double, decimals: Int = 1) -> String {
        String(format: "%.\(decimals)f%%", value)
    }
}

enum PartnerHaptics {
    static func success() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.success)
    }

    static func warning() {
        let generator = UINotificationFeedbackGenerator()
        generator.notificationOccurred(.warning)
    }

    static func lightImpact() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.impactOccurred()
    }
}

@MainActor
final class PartnerActionDebouncer {
    static let shared = PartnerActionDebouncer()
    private var lastActionAt: [String: TimeInterval] = [:]

    /// Enforces a `0.5s` (`LOCK-171`) cooldown per action key so double-taps cannot fire duplicate requests or sheets.
    func allow(_ key: String, cooldown: TimeInterval = 0.5) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastActionAt[key], (now - last) < cooldown {
            return false
        }
        lastActionAt[key] = now
        return true
    }
}

// MARK: - Signature Luxury Influencer GPU Views

/// Glowing Angular-Gradient Story Ring (`#F43F5E -> #EC4899 -> #F59E0B -> #FDE68A`) around Creator Avatar or Initials.
struct CreatorStoryRingAvatar: View {
    let name: String
    var avatarUrl: String? = nil
    var size: CGFloat = 42
    var ringWidth: CGFloat = 2.5
    var showVerifiedBadge: Bool = false

    private var initials: String {
        let clean = name
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: ".", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = clean.split(separator: " ").prefix(2)
        let joined = parts.compactMap { $0.first.map(String.init) }.joined().uppercased()
        return joined.isEmpty ? "LC" : joined
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                Circle()
                    .strokeBorder(PartnerHubTheme.storyRingAngularGradient, lineWidth: ringWidth)
                    .frame(width: size + ringWidth * 2 + 3, height: size + ringWidth * 2 + 3)

                avatarCore
                    .frame(width: size, height: size)
                    .clipShape(Circle())
            }

            if showVerifiedBadge {
                ZStack {
                    Circle()
                        .fill(PartnerHubTheme.cardSurface)
                        .frame(width: max(15, size * 0.36), height: max(15, size * 0.36))
                    Circle()
                        .fill(PartnerHubTheme.roseCoralSolid)
                        .frame(width: max(12, size * 0.30), height: max(12, size * 0.30))
                    Image(systemName: "checkmark")
                        .font(.system(size: max(7, size * 0.16), weight: .black))
                        .foregroundStyle(.white)
                }
                .offset(x: 1, y: 1)
            }
        }
    }

    @ViewBuilder
    private var avatarCore: some View {
        if let raw = PartnerURLNormalizer.cleanNonNullString(avatarUrl),
           let validUrl = URL(string: PartnerHubApiClient.sanitizePublicUrl(raw)) {
            AsyncImage(url: validUrl) { phase in
                switch phase {
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                default:
                    initialsFallback
                }
            }
        } else {
            initialsFallback
        }
    }

    private var initialsFallback: some View {
        LinearGradient(
            colors: [
                Color(red: 59.0 / 255.0, green: 29.0 / 255.0, blue: 74.0 / 255.0),
                Color(red: 126.0 / 255.0, green: 34.0 / 255.0, blue: 206.0 / 255.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .overlay(
            Text(initials)
                .font(.system(size: max(12, size * 0.34), weight: .bold, design: .rounded))
                .foregroundStyle(.white)
        )
    }
}

/// Smooth Cubic-Bezier Sparkline & Area Chart rendered natively with SwiftUI `Path` + translucent gradient fill.
struct SparklineAreaChart: View {
    let points: [Double]
    var lineColor: Color = Color(red: 110.0 / 255.0, green: 231.0 / 255.0, blue: 183.0 / 255.0)
    var secondaryTint: Color = PartnerHubTheme.champagneGold
    var lineWidth: CGFloat = 2.4
    var showEndDot: Bool = true

    private var safePoints: [Double] {
        if points.count >= 2 {
            return points
        }
        let seed = points.first ?? 0.0
        if seed > 0 {
            return Array(repeating: seed, count: 7)
        }
        return [0, 0, 0, 0, 0, 0, 0]
    }

    private var isAllZeroSeries: Bool {
        (safePoints.max() ?? 0.0) <= 0.0001
    }

    var body: some View {
        GeometryReader { geo in
            let w = max(12, geo.size.width)
            let h = max(12, geo.size.height)
            let coords = normalizedCoordinates(in: CGSize(width: w, height: h))

            ZStack {
                if !isAllZeroSeries {
                    smoothAreaPath(points: coords, height: h)
                        .fill(
                            LinearGradient(
                                colors: [
                                    lineColor.opacity(0.34),
                                    secondaryTint.opacity(0.12),
                                    lineColor.opacity(0.0)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                }

                smoothStrokePath(points: coords)
                    .stroke(
                        isAllZeroSeries
                            ? AnyShapeStyle(lineColor.opacity(0.35))
                            : AnyShapeStyle(
                                LinearGradient(
                                    colors: [secondaryTint, lineColor],
                                    startPoint: .leading,
                                    endPoint: .trailing
                                )
                            ),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                    )

                if showEndDot, !isAllZeroSeries, let last = coords.last {
                    Circle()
                        .fill(lineColor.opacity(0.28))
                        .frame(width: 12, height: 12)
                        .position(last)

                    Circle()
                        .fill(lineColor)
                        .frame(width: 6, height: 6)
                        .position(last)
                }
            }
        }
    }

    private func normalizedCoordinates(in size: CGSize) -> [CGPoint] {
        let vals = safePoints
        let minVal = vals.min() ?? 0
        let maxVal = vals.max() ?? 0
        let topPad: CGFloat = 6
        let bottomPad: CGFloat = 6
        let usableHeight = max(4, size.height - topPad - bottomPad)
        let stepX = vals.count > 1 ? size.width / CGFloat(vals.count - 1) : size.width

        if maxVal <= 0.0001 {
            let flatY = size.height - bottomPad
            return vals.enumerated().map { idx, _ in
                CGPoint(x: CGFloat(idx) * stepX, y: flatY)
            }
        }

        let span = max(0.001, maxVal - minVal)
        return vals.enumerated().map { idx, val in
            let normalizedY: CGFloat = abs(maxVal - minVal) < 0.0001
                ? 0.5
                : CGFloat((val - minVal) / span)
            let x = CGFloat(idx) * stepX
            let y = topPad + usableHeight * (1.0 - normalizedY)
            return CGPoint(x: x, y: y)
        }
    }

    private func smoothStrokePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }

        for i in 1..<points.count {
            let prev = points[i - 1]
            let curr = points[i]
            let midX = (prev.x + curr.x) * 0.5
            path.addCurve(
                to: curr,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: curr.y)
            )
        }
        return path
    }

    private func smoothAreaPath(points: [CGPoint], height: CGFloat) -> Path {
        var path = smoothStrokePath(points: points)
        guard let first = points.first, let last = points.last else { return path }
        path.addLine(to: CGPoint(x: last.x, y: height))
        path.addLine(to: CGPoint(x: first.x, y: height))
        path.closeSubpath()
        return path
    }
}

/// Champagne Gold & Rose-Coral `Circle().trim(from:to:)` Arc Gauge for Influencer Tier Progression (`Gold -> Platinum Ambassador Tier`).
struct AmbassadorArcGauge: View {
    let progress: Double
    let currentTierLabel: String
    let nextTierLabel: String
    let centerMetric: String
    let captionLabel: String
    var size: CGFloat = 132

    private var clampedProgress: Double {
        min(1.0, max(0.06, progress))
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(
                        Color.white.opacity(0.14),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round)
                    )
                    .rotationEffect(.degrees(90))

                Circle()
                    .trim(from: 0.15, to: 0.15 + (0.70 * clampedProgress))
                    .stroke(
                        LinearGradient(
                            colors: [
                                PartnerHubTheme.roseCoralSolid,
                                PartnerHubTheme.champagneGold,
                                PartnerHubTheme.champagneLight
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        ),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round)
                    )
                    .rotationEffect(.degrees(90))
                    .shadow(color: PartnerHubTheme.champagneGold.opacity(0.35), radius: 6)

                VStack(spacing: 2) {
                    Image(systemName: "crown.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.champagneLight)
                    Text(centerMetric)
                        .font(.system(size: 18, weight: .extraboldFallback, design: .rounded))
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                    Text(captionLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
            }
            .frame(width: size, height: size)

            Text("\(currentTierLabel) → \(nextTierLabel)")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(PartnerHubTheme.champagneLight)
                .lineLimit(1)
        }
    }
}

private extension Font.Weight {
    static var extraboldFallback: Font.Weight { .heavy }
}

// MARK: - Reusable Native Editorial UI Components

struct PartnerSectionCard<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PartnerHubTheme.cardSurface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.03), radius: 8, y: 3)
    }
}

struct PartnerBadgePill: View {
    let title: String
    var icon: String? = nil
    var tint: Color = PartnerHubTheme.roseCoral

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(tint.opacity(0.13))
        .clipShape(Capsule())
    }
}

struct PartnerStatTile: View {
    let label: String
    let value: String
    var subtitle: String? = nil
    var icon: String
    var accent: Color = PartnerHubTheme.roseCoral

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 26, height: 26)
                    .background(accent.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Spacer(minLength: 0)
            }
            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.75)
                .lineLimit(1)
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PartnerHubTheme.cardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(PartnerHubTheme.cardBorder, lineWidth: 1)
        )
    }
}
