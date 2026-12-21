import SwiftUI

/// VelCall V4 — Atelier Luxury Design System (Glacier Pearl Light & Noir Titanium Dark).
/// Zero neon purple, zero WhatsApp greens, zero bubble tails.
public struct VelCallPalette: Sendable {
    public let bg: Color
    public let card: Color
    public let bubbleIn: Color
    public let bubbleOut: Color
    public let bubbleOutBorder: Color
    public let gold: Color
    public let goldSoft: Color
    public let hairline: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textOnOut: Color
    public let danger: Color
    public let isDark: Bool

    public static let glacierPearl = VelCallPalette(
        bg: Color(hex: 0xF7F5F1),
        card: Color(hex: 0xFDFCF9),
        bubbleIn: Color(hex: 0xEDEBE6),
        bubbleOut: Color(hex: 0x141720),
        bubbleOutBorder: Color(hex: 0x141720).opacity(0.08),
        gold: Color(hex: 0xB68D4C),
        goldSoft: Color(hex: 0xB68D4C).opacity(0.12),
        hairline: Color(hex: 0xE2DED7),
        textPrimary: Color(hex: 0x0E0F13),
        textSecondary: Color(hex: 0x6B6760),
        textOnOut: Color(hex: 0xF4F3EF),
        danger: Color(hex: 0xC0392B),
        isDark: false
    )

    public static let noirTitanium = VelCallPalette(
        bg: Color(hex: 0x090A0D),
        card: Color(hex: 0x12141A),
        bubbleIn: Color(hex: 0x1C1E25),
        bubbleOut: Color(hex: 0x1A1C24),
        bubbleOutBorder: Color(hex: 0xD4AF6A).opacity(0.28),
        gold: Color(hex: 0xD4AF6A),
        goldSoft: Color(hex: 0xD4AF6A).opacity(0.14),
        hairline: Color(hex: 0xD4AF6A).opacity(0.18),
        textPrimary: Color(hex: 0xF4F3EF),
        textSecondary: Color(hex: 0x8A8880),
        textOnOut: Color(hex: 0xF4F3EF),
        danger: Color(hex: 0xC0392B),
        isDark: true
    )

    public static func forScheme(_ scheme: ColorScheme) -> VelCallPalette {
        scheme == .dark ? .noirTitanium : .glacierPearl
    }
}

public extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }
}

/// Zero-tail grouped bubble geometry (20pt outer, 6pt inner sender corner).
public struct AtelierBubbleShape: Shape {
    public let isMine: Bool
    public let isGrouped: Bool

    public func path(in rect: CGRect) -> Path {
        let r: CGFloat = 20
        let g: CGFloat = isGrouped ? 6 : 20
        let tl: CGFloat = isMine ? r : (isGrouped ? g : r)
        let tr: CGFloat = isMine ? (isGrouped ? g : r) : r
        let br: CGFloat = isMine ? 6 : r
        let bl: CGFloat = isMine ? r : 6

        var p = Path()
        p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + tr), control: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - br, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - bl), control: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        p.addQuadCurve(to: CGPoint(x: rect.minX + tl, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

public struct LuxuryAvatarView: View {
    public let name: String
    public let size: CGFloat
    public let isOnline: Bool
    public let palette: VelCallPalette

    private var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let chars = parts.compactMap { $0.first.map(String.init) }.joined()
        return chars.isEmpty ? "V" : chars.uppercased()
    }

    public var body: some View {
        ZStack {
            Circle()
                .fill(LinearGradient(
                    colors: [Color(hex: 0x2B303E), Color(hex: 0x161922)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
                .frame(width: size, height: size)
            Text(initials)
                .font(.system(size: size * 0.34, weight: .semibold, design: .rounded))
                .foregroundColor(Color(hex: 0xF4F3EF))
        }
        .padding(isOnline ? 2.5 : 0)
        .overlay(
            Circle()
                .stroke(isOnline ? palette.gold : Color.clear, lineWidth: 1.5)
        )
    }
}
