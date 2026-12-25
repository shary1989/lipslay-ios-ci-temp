import SwiftUI

// MARK: - Hex color helper

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    /// A color that automatically adapts to light/dark using the active trait collection.
    static func adaptive(light: Color, dark: Color) -> Color {
        Color(UIColor { trait in
            let color = trait.userInterfaceStyle == .dark ? dark : light
            return UIColor(color)
        })
    }
}

// MARK: - Radius scale (parity with `ui/theme/Shape.kt`)

enum Radius {
    static let xs: CGFloat = 8   // inputs, chips
    static let sm: CGFloat = 12  // buttons
    static let md: CGFloat = 16  // cards
    static let lg: CGFloat = 24  // sheets, modals
    static let pill: CGFloat = 999 // pills, avatars
}

// MARK: - Design tokens (parity with `ui/theme/Theme.kt`)

enum LipslayPalette {
    // Atelier v3 Ink & Gold Contrast
    static let inkLight = Color(hex: 0x0B0F17)
    static let inkDark = Color(hex: 0xF5EFE3)
    static var ink: Color { .adaptive(light: inkLight, dark: inkDark) }
    static var atelierInk: Color { .adaptive(light: Color(hex: 0x0B0F17), dark: Color(hex: 0xF5EFE3)) }
    static let atelierOnGold = Color(hex: 0x140F05)
    static var navy: Color { ink } // alias

    // u5 Tasks / Offer / Chat / bottom-nav active (LOCK — never remap to Ink)
    static let navBlue = Color(hex: 0x2563EB)

    // Book / Featured / unseen story rings (LOCK — Book/Add+/Confirm CTAs stay coral)
    static let coral = Color(hex: 0xE11D48)

    static let cyan = Color(hex: 0x00A8E8)
    static let starGold = Color(hex: 0xF59E0B)

    // Web CTA yellow
    static let ctaYellow = Color(hex: 0xF5C842)

    // Meta / secondary
    static var mute: Color { .adaptive(light: Color(hex: 0x57534E), dark: Color(hex: 0xA8A29E)) }
    static var chipOutline: Color { .adaptive(light: Color(hex: 0xD6CFC2), dark: Color(hex: 0xFFFFFF, alpha: 0.16)) }

    // Atelier v3 Warm Ivory Light / Deep Obsidian Dark Canvas & Surfaces
    static var pageBg: Color { .adaptive(light: Color(hex: 0xF6F2EA), dark: Color(hex: 0x07090F)) }
    static var surface: Color { .adaptive(light: Color(hex: 0xFFFFFF), dark: Color(hex: 0x0F131C)) }

    // Design System v3 "Atelier" tokens
    static let brandNavy = Color(hex: 0x1E293B)
    static let rose = Color(hex: 0xF43F5E)
    static let emerald = Color(hex: 0x10B981)
    static let atelierEmeraldDeep = Color(hex: 0x0B6B5B)
    static let atelierEmeraldBright = Color(hex: 0x14A88A)
    static let danger = Color(hex: 0xEF4444)
    static var surface2: Color { .adaptive(light: Color(hex: 0xEFEAE0), dark: Color(hex: 0x161B26)) }
    static var border: Color { .adaptive(light: Color(hex: 0xE9E2D5), dark: Color(hex: 0xFFFFFF, alpha: 0.12)) }
    static var atelierLine: Color { border }

    // Luxury Salon & Spa tokens
    static let luxeGold = Color(hex: 0xD4AF37)
    static let luxeGoldChampagne = Color(hex: 0xF1D58A)
    static let luxeGoldDeep = Color(hex: 0x8F6619)
    static let heritageGoldDark = Color(hex: 0x7A5510)
    static var offerPriceGold: Color { .adaptive(light: heritageGoldDark, dark: luxeGoldChampagne) }
    static var atelierGoldAccent: Color { .adaptive(light: luxeGoldDeep, dark: luxeGoldChampagne) }
    static let luxeRoseGold = Color(hex: 0xE8927C)
    static let luxeObsidian = Color(hex: 0x07090F)
    static let luxeDarkSurface = Color(hex: 0x0F131C)
    static let luxeInk = Color(hex: 0x0B0F17)
    static let luxeBorderLight = Color(hex: 0xE9E2D5)
    static let luxeBorderDark = Color(hex: 0xFFFFFF, alpha: 0.12)

    // Design System v2 additive tokens
    static let coralStrong = Color(hex: 0xBE123C)
    static let amber = Color(hex: 0xF59E0B)
    static let onlineGreen = Color(hex: 0x16A34A)
    static var body: Color { .adaptive(light: Color(hex: 0x292524), dark: Color(hex: 0xE7E1D6)) }
    static var subtle: Color { .adaptive(light: Color(hex: 0x94A3B8), dark: Color(hex: 0x64748B)) }

    // Glass surfaces
    static let glassLight = Color(hex: 0xFFFFFF, alpha: 0.78)
    static let glassDark = Color(hex: 0x0F131C, alpha: 0.78)
}

// MARK: - Gradients (parity with `ui/theme/Effects.kt`)

enum LipslayGradients {
    /// CTA coral gradient (`#F43F5E → #E11D48`)
    static let coralCta = LinearGradient(
        colors: [LipslayPalette.rose, LipslayPalette.coral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Hero navy gradient (`#0F2A43 → #1E3A5F → #2563EB`)
    static let heroNavy = LinearGradient(
        colors: [Color(hex: 0x0F2A43), Color(hex: 0x1E3A5F), LipslayPalette.navBlue],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Atelier v3 Champagne Gold gradient (`#F1D58A → #D4AF37 → #B8892B → #8F6619`)
    static let champagneGold = LinearGradient(
        colors: [Color(hex: 0xF1D58A), Color(hex: 0xD4AF37), Color(hex: 0xB8892B), Color(hex: 0x8F6619)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Luxury Salon Gold gradient (Atelier v3 Champagne Gold)
    static let luxeGold = champagneGold

    /// Atelier v3 Emerald gradient (`#0B6B5B → #14A88A`) for Chat & Verified CTAs
    static let atelierEmerald = LinearGradient(
        colors: [LipslayPalette.atelierEmeraldDeep, LipslayPalette.atelierEmeraldBright],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Luxury Rose Gold gradient
    static let luxeRose = LinearGradient(
        colors: [Color(hex: 0xF8B4A6), Color(hex: 0xE8927C), LipslayPalette.coral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// Luxury dark obsidian backdrop
    static let luxeDarkBackdrop = LinearGradient(
        colors: [Color(hex: 0x161B26), Color(hex: 0x07090F)],
        startPoint: .top,
        endPoint: .bottom
    )
}

// MARK: - Typography (parity with `ui/theme/Theme.kt` Typography scale)

extension Font {
    static let headlineLarge = Font.system(size: 28, weight: .bold)
    static let headlineMedium = Font.system(size: 24, weight: .bold)
    static let headlineSmall = Font.system(size: 20, weight: .semibold)
    static let titleLarge = Font.system(size: 18, weight: .semibold)
    static let titleMedium = Font.system(size: 16, weight: .semibold)
    static let titleSmall = Font.system(size: 14, weight: .medium)
    static let bodyLarge = Font.system(size: 16)
    static let bodyMedium = Font.system(size: 14)
    static let bodySmall = Font.system(size: 12)
    static let labelLarge = Font.system(size: 13, weight: .semibold)
    static let labelMedium = Font.system(size: 11, weight: .medium)
    static let labelSmall = Font.system(size: 10, weight: .medium)
}
