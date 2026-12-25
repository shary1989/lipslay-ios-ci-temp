import SwiftUI
import UIKit

// MARK: - VelCallPalette

public struct VelCallPalette: Sendable {
    public let bg: Color
    public let bgGrouped: Color
    public let card: Color
    public let surface2: Color
    public let bubbleIn: Color
    public let bubbleOut: Color
    public let bubbleOutTop: Color
    public let bubbleOutBottom: Color
    public let bubbleOutBorder: Color
    public let gold: Color
    public let goldPressed: Color
    public let goldInk: Color
    public let goldSoft: Color
    public let hairline: Color
    public let glass: Color
    public let textPrimary: Color
    public let textSecondary: Color
    public let textTertiary: Color
    public let textOnOut: Color
    public let danger: Color
    public let teal: Color
    public let blue: Color
    public let pink: Color
    public let online: Color
    public let hues: [Color]
    public let isDark: Bool

    public static let glacierPearl = VelCallPalette(
        bg: Color(hex: 0xF7F5F1),
        bgGrouped: Color(hex: 0xEFECE6),
        card: Color(hex: 0xFDFCF9),
        surface2: Color(hex: 0xEDEBE6),
        bubbleIn: Color(hex: 0xEDEBE6),
        bubbleOut: Color(hex: 0x141720),
        bubbleOutTop: Color(hex: 0x1B1F2B),
        bubbleOutBottom: Color(hex: 0x141720),
        bubbleOutBorder: Color(hex: 0x141720, alpha: 0.08),
        gold: Color(hex: 0xB68D4C),
        goldPressed: Color(hex: 0x9E783D),
        goldInk: Color(hex: 0x8A6A32),
        goldSoft: Color(hex: 0xB68D4C, alpha: 0.12),
        hairline: Color(hex: 0xE2DED7),
        glass: Color(hex: 0xF7F5F1, alpha: 0.86),
        textPrimary: Color(hex: 0x0E0F13),
        textSecondary: Color(hex: 0x6B6760),
        textTertiary: Color(hex: 0x9B968D),
        textOnOut: Color(hex: 0xF4F3EF),
        danger: Color(hex: 0xC0392B),
        teal: Color(hex: 0x2D6A6A),
        blue: Color(hex: 0x2C4A6E),
        pink: Color(hex: 0x8A4A64),
        online: Color(hex: 0xB68D4C),
        hues: [
            Color(hex: 0xC0392B),
            Color(hex: 0x2D6A6A),
            Color(hex: 0x2C4A6E),
            Color(hex: 0x8A4A64),
            Color(hex: 0x6B4423),
            Color(hex: 0x1E3D2F),
            Color(hex: 0x3B2F2F),
            Color(hex: 0x262D3D)
        ],
        isDark: false
    )

    public static let noirTitanium = VelCallPalette(
        bg: Color(hex: 0x090A0D),
        bgGrouped: Color(hex: 0x050608),
        card: Color(hex: 0x12141A),
        surface2: Color(hex: 0x1A1C24),
        bubbleIn: Color(hex: 0x1C1E25),
        bubbleOut: Color(hex: 0x1A1C24),
        bubbleOutTop: Color(hex: 0x212430),
        bubbleOutBottom: Color(hex: 0x1A1C24),
        bubbleOutBorder: Color(hex: 0xD4AF6A, alpha: 0.28),
        gold: Color(hex: 0xD4AF6A),
        goldPressed: Color(hex: 0xB68D4C),
        goldInk: Color(hex: 0xD4AF6A),
        goldSoft: Color(hex: 0xD4AF6A, alpha: 0.14),
        hairline: Color(hex: 0xD4AF6A, alpha: 0.18),
        glass: Color(hex: 0x090A0D, alpha: 0.88),
        textPrimary: Color(hex: 0xF4F3EF),
        textSecondary: Color(hex: 0x8A8880),
        textTertiary: Color(hex: 0x5C5B56),
        textOnOut: Color(hex: 0xF4F3EF),
        danger: Color(hex: 0xC0392B),
        teal: Color(hex: 0x5FA8A8),
        blue: Color(hex: 0x6A94C4),
        pink: Color(hex: 0xC47A98),
        online: Color(hex: 0xD4AF6A),
        hues: [
            Color(hex: 0xE74C3C),
            Color(hex: 0x5FA8A8),
            Color(hex: 0x6A94C4),
            Color(hex: 0xC47A98),
            Color(hex: 0xD4AF6A),
            Color(hex: 0x8E6B32),
            Color(hex: 0x4A8C6A),
            Color(hex: 0x7A8CA8)
        ],
        isDark: true
    )

    public static func forScheme(_ scheme: ColorScheme) -> VelCallPalette {
        scheme == .dark ? .noirTitanium : .glacierPearl
    }

    public static var light: VelCallPalette { .glacierPearl }
    public static var dark: VelCallPalette { .noirTitanium }

    /// High-contrast ink for text/icons placed directly on `palette.gold` buttons/badges.
    public var onGold: Color {
        isDark ? Color(hex: 0x0E0F13) : Color.white
    }

    public func senderHue(for id: Int) -> Color {
        let safeId = abs(id)
        return hues[safeId % hues.count]
    }

    public static let statusBackgrounds: [(hex: String, name: String, color: Color)] = [
        ("#141720", "Noir Obsidian", Color(hex: 0x141720)),
        ("#8E6B32", "Champagne Bronze", Color(hex: 0x8E6B32)),
        ("#1E3A4C", "Deep Ocean Slate", Color(hex: 0x1E3A4C)),
        ("#4A1E2C", "Atelier Burgundy", Color(hex: 0x4A1E2C)),
        ("#1E3D2F", "Alpine Pine", Color(hex: 0x1E3D2F)),
        ("#3B2F2F", "Espresso", Color(hex: 0x3B2F2F)),
        ("#262D3D", "Midnight Steel", Color(hex: 0x262D3D)),
        ("#6B4423", "Warm Amber", Color(hex: 0x6B4423))
    ]
}

public extension VelCallPalette {
    init(isDark: Bool) {
        self = isDark ? .noirTitanium : .glacierPearl
    }
}

// MARK: - Color Extension

public extension Color {
    init(hex: UInt, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(red: red, green: green, blue: blue, opacity: alpha)
    }

    init(hexString: String, fallback: Color = Color(hex: 0x141720)) {
        var hexSanitized = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        if hexSanitized.hasPrefix("#") {
            hexSanitized.removeFirst()
        }

        guard hexSanitized.count == 6 || hexSanitized.count == 8,
              let hexValue = UInt(hexSanitized, radix: 16) else {
            self = fallback
            return
        }

        if hexSanitized.count == 6 {
            self.init(hex: hexValue, alpha: 1.0)
        } else {
            let alpha = Double((hexValue >> 24) & 0xFF) / 255.0
            let rgb = hexValue & 0x00FFFFFF
            self.init(hex: rgb, alpha: alpha)
        }
    }
}

// MARK: - VCGroupPos

public enum VelCallTheme {
    public static func forScheme(_ scheme: ColorScheme) -> VelCallPalette {
        VelCallPalette.forScheme(scheme)
    }

    public static func palette(for scheme: ColorScheme) -> VelCallPalette {
        VelCallPalette.forScheme(scheme)
    }
}

public enum VCGroupPos: Sendable {
    case single
    case first
    case middle
    case last
}

// MARK: - AtelierBubbleShape

public struct AtelierBubbleShape: InsettableShape {
    private let isMine: Bool
    private let position: VCGroupPos
    private var insetAmount: CGFloat = 0

    public init(isMine: Bool, position: VCGroupPos) {
        self.isMine = isMine
        self.position = position
    }

    public init(isMine: Bool, isGrouped: Bool) {
        self.isMine = isMine
        self.position = isGrouped ? .middle : .single
    }

    public func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let outer: CGFloat = 20
        let inner: CGFloat = 6
        let topInner = (position == .middle || position == .last)
        let bottomInner = (position == .first || position == .middle)
        let senderTop: CGFloat = (position == .single) ? outer : (topInner ? inner : outer)
        let senderBottom: CGFloat = (position == .single) ? outer : (bottomInner ? inner : outer)

        let topLeft: CGFloat = isMine ? outer : senderTop
        let topRight: CGFloat = isMine ? senderTop : outer
        let bottomLeft: CGFloat = isMine ? outer : senderBottom
        let bottomRight: CGFloat = isMine ? senderBottom : outer

        return createRoundedRectPath(
            in: r,
            topLeft: topLeft,
            topRight: topRight,
            bottomLeft: bottomLeft,
            bottomRight: bottomRight
        )
    }

    private func createRoundedRectPath(in rect: CGRect,
                                      topLeft: CGFloat,
                                      topRight: CGFloat,
                                      bottomLeft: CGFloat,
                                      bottomRight: CGFloat) -> Path {
        var path = Path()
        let maxR = max(0, min(rect.width, rect.height) / 2)
        let tl = min(topLeft, maxR)
        let tr = min(topRight, maxR)
        let bl = min(bottomLeft, maxR)
        let br = min(bottomRight, maxR)
        let minX = rect.minX
        let minY = rect.minY
        let maxX = rect.maxX
        let maxY = rect.maxY

        path.move(to: CGPoint(x: minX + tl, y: minY))
        path.addLine(to: CGPoint(x: maxX - tr, y: minY))
        path.addArc(tangent1End: CGPoint(x: maxX, y: minY),
                    tangent2End: CGPoint(x: maxX, y: minY + tr),
                    radius: tr)
        path.addLine(to: CGPoint(x: maxX, y: maxY - br))
        path.addArc(tangent1End: CGPoint(x: maxX, y: maxY),
                    tangent2End: CGPoint(x: maxX - br, y: maxY),
                    radius: br)
        path.addLine(to: CGPoint(x: minX + bl, y: maxY))
        path.addArc(tangent1End: CGPoint(x: minX, y: maxY),
                    tangent2End: CGPoint(x: minX, y: maxY - bl),
                    radius: bl)
        path.addLine(to: CGPoint(x: minX, y: minY + tl))
        path.addArc(tangent1End: CGPoint(x: minX, y: minY),
                    tangent2End: CGPoint(x: minX + tl, y: minY),
                    radius: tl)
        path.closeSubpath()
        return path
    }
}

// MARK: - LuxuryAvatarView

public struct LuxuryAvatarView: View {
    public let name: String
    public let size: CGFloat
    public let isOnline: Bool
    public let palette: VelCallPalette
    public let userId: Int
    public let avatarUrl: String?
    public let hasRing: Bool
    public let ringSeen: Bool

    public init(name: String,
                size: CGFloat,
                isOnline: Bool,
                palette: VelCallPalette,
                userId: Int = 0,
                avatarUrl: String? = nil,
                hasRing: Bool = false,
                ringSeen: Bool = false) {
        self.name = name
        self.size = size
        self.isOnline = isOnline
        self.palette = palette
        self.userId = userId
        self.avatarUrl = avatarUrl
        self.hasRing = hasRing
        self.ringSeen = ringSeen
    }

    public static func deterministicStableHash(_ text: String) -> Int {
        var hash: UInt64 = 14695981039346656037
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return Int(hash & 0x7FFF_FFFF)
    }

    public var body: some View {
        let id = userId != 0 ? userId : Self.deterministicStableHash(name)
        let hue = palette.senderHue(for: id)
        let gradient = LinearGradient(
            colors: [hue, hue.opacity(0.7)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        return ZStack {
            Circle()
                .fill(gradient)
                .frame(width: size, height: size)

            if let urlString = avatarUrl, let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .empty:
                        initials
                    case .success(let image):
                        image
                            .resizable()
                            .scaledToFill()
                            .frame(width: size, height: size)
                            .clipShape(Circle())
                    case .failure:
                        initials
                    @unknown default:
                        initials
                    }
                }
                .frame(width: size, height: size)
                .clipShape(Circle())
            } else {
                initials
            }

            if hasRing {
                Circle()
                    .stroke(
                        LinearGradient(
                            colors: [palette.gold, palette.danger],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: max(1, size * 0.05)
                    )
                    .frame(width: size * 1.08, height: size * 1.08)
            }

            if isOnline {
                Circle()
                    .fill(palette.online)
                    .frame(width: size * 0.22, height: size * 0.22)
                    .overlay(Circle().stroke(palette.card, lineWidth: 1))
                    .offset(x: size * 0.35, y: size * 0.35)
            }
        }
        .frame(width: size * (hasRing ? 1.08 : 1.0),
               height: size * (hasRing ? 1.08 : 1.0))
    }

    private var initials: some View {
        Text(initialsFromName(name))
            .font(.system(size: size * 0.35, weight: .semibold, design: .rounded))
            .foregroundColor(.white)
            .frame(width: size, height: size)
    }

    private func initialsFromName(_ name: String) -> String {
        let components = name.split(separator: " ")
        if components.isEmpty { return "?" }
        let first = components.first?.prefix(1).uppercased() ?? "?"
        let last = components.count > 1 ? components.last?.prefix(1).uppercased() ?? "" : ""
        return first + last
    }
}

// MARK: - AtelierUnreadBadge

public struct AtelierUnreadBadge: View {
    public let count: Int
    public let hasMention: Bool
    public let palette: VelCallPalette

    public init(count: Int, hasMention: Bool = false, palette: VelCallPalette) {
        self.count = count
        self.hasMention = hasMention
        self.palette = palette
    }

    public var body: some View {
        if count > 0 {
            Text(displayText)
                .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundColor(hasMention ? .white : palette.onGold)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .frame(minWidth: 20, minHeight: 20)
                .background(
                    Capsule()
                        .fill(hasMention ? palette.danger : palette.gold)
                )
        }
    }

    private var displayText: String {
        count > 99 ? "99+" : "\(count)"
    }
}

// MARK: - AtelierGlassTopBar

public struct AtelierGlassTopBar<Content: View>: View {
    public let palette: VelCallPalette
    private let content: Content

    public init(palette: VelCallPalette, @ViewBuilder content: () -> Content) {
        self.palette = palette
        self.content = content()
    }

    public var body: some View {
        content
            .background {
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                    Rectangle()
                        .fill(palette.glass)
                    VStack {
                        Spacer()
                        Rectangle()
                            .fill(palette.hairline)
                            .frame(height: 0.5)
                    }
                }
            }
    }
}

// MARK: - AtelierWaveMark

public struct AtelierWaveMark: View {
    public var body: some View {
        WaveShape()
            .fill(
                LinearGradient(
                    colors: [VelCallPalette.glacierPearl.gold, VelCallPalette.glacierPearl.goldPressed],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .aspectRatio(2.0, contentMode: .fit)
    }
}

private struct WaveShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = rect.width
        let height = rect.height
        let midY = height * 0.5

        path.move(to: CGPoint(x: 0, y: midY))
        path.addCurve(
            to: CGPoint(x: width * 0.3, y: midY),
            control1: CGPoint(x: width * 0.1, y: height * 0.1),
            control2: CGPoint(x: width * 0.2, y: height * 0.9)
        )
        path.addCurve(
            to: CGPoint(x: width * 0.7, y: midY),
            control1: CGPoint(x: width * 0.4, y: height * 0.9),
            control2: CGPoint(x: width * 0.5, y: height * 0.1)
        )
        path.addCurve(
            to: CGPoint(x: width, y: midY),
            control1: CGPoint(x: width * 0.8, y: height * 0.1),
            control2: CGPoint(x: width * 0.9, y: height * 0.9)
        )
        path.addLine(to: CGPoint(x: width, y: height))
        path.addLine(to: CGPoint(x: 0, y: height))
        path.closeSubpath()
        return path
    }
}

// MARK: - AtelierShimmerRow

public struct AtelierShimmerRow: View {
    public let palette: VelCallPalette
    @State private var animate = false

    public init(palette: VelCallPalette) {
        self.palette = palette
    }

    public var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(palette.surface2)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 6) {
                RoundedRectangle(cornerRadius: 4)
                    .fill(palette.surface2)
                    .frame(height: 12)
                RoundedRectangle(cornerRadius: 4)
                    .fill(palette.surface2)
                    .frame(width: 150, height: 12)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .frame(height: 72)
        .opacity(animate ? 0.5 : 1.0)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                animate = true
            }
        }
    }
}