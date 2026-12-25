import SwiftUI
import UIKit
import ImageIO

// MARK: - Off-Main ImageIO Thumbnail Downsampler

final class ImageIODownsampler: @unchecked Sendable {
    static let shared = ImageIODownsampler()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 120
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func cachedImage(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func load(urlString: String, maxPixelSize: CGFloat = 320) async -> UIImage? {
        let resolved = MediaURL.resolve(urlString)
        guard !resolved.isEmpty, let url = URL(string: resolved) else { return nil }
        let cacheKey = "\(resolved)#\(Int(maxPixelSize))"
        if let hit = cache.object(forKey: cacheKey as NSString) {
            return hit
        }

        let image: UIImage? = await Task.detached(priority: .utility) {
            guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                return nil
            }
            return Self.downsample(data: data, maxPixelSize: maxPixelSize)
        }.value

        if let image {
            let cost = Int(image.size.width * image.size.height * 4)
            cache.setObject(image, forKey: cacheKey as NSString, cost: max(1, cost))
        }
        return image
    }

    nonisolated static func downsample(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, Int(maxPixelSize))
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}

struct DownsampledThumbnailImage: View {
    let path: String
    var targetWidth: CGFloat = 320
    var targetHeight: CGFloat = 220
    var contentMode: ContentMode = .fill
    var placeholder: Color = LipslayPalette.surface2

    @State private var uiImage: UIImage?
    @State private var didFail = false

    private var maxPixelSize: CGFloat {
        max(targetWidth, targetHeight)
    }

    var body: some View {
        Group {
            if let uiImage {
                Image(uiImage: uiImage)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if didFail {
                fallback
            } else {
                LipslaySkeletonRect(cornerRadius: 0)
            }
        }
        .task(id: "\(path)#\(Int(maxPixelSize))") {
            didFail = false
            let resolved = MediaURL.resolve(path)
            if resolved.isEmpty {
                didFail = true
                return
            }
            let cacheKey = "\(resolved)#\(Int(maxPixelSize))"
            if let cached = ImageIODownsampler.shared.cachedImage(for: cacheKey) {
                uiImage = cached
                return
            }
            let decoded = await ImageIODownsampler.shared.load(urlString: path, maxPixelSize: maxPixelSize)
            if let decoded {
                uiImage = decoded
            } else {
                didFail = true
            }
        }
    }

    private var fallback: some View {
        ZStack {
            placeholder
            Image(systemName: "photo")
                .font(.title3)
                .foregroundColor(LipslayPalette.subtle)
        }
    }
}

struct LipslaySkeletonRect: View {
    var cornerRadius: CGFloat = Radius.md
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(LipslayPalette.surface2)
            .opacity(reduceMotion ? 0.85 : (pulse ? 0.55 : 0.95))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    pulse = true
                }
            }
    }
}

// MARK: - Media image (always resolves via `MediaURL.resolve` → http upgraded to https)

struct LipslayAsyncImage: View {
    let path: String
    var contentMode: ContentMode = .fill
    var placeholder: Color = LipslayPalette.surface2

    var body: some View {
        let resolved = MediaURL.resolve(path)
        if let url = URL(string: resolved) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: contentMode)
                case .failure:
                    fallback
                case .empty:
                    ZStack { placeholder; ProgressView().tint(LipslayPalette.coral) }
                @unknown default:
                    fallback
                }
            }
        } else {
            fallback
        }
    }

    private var fallback: some View {
        ZStack {
            placeholder
            Image(systemName: "photo")
                .font(.title2)
                .foregroundColor(LipslayPalette.subtle)
        }
    }
}

// MARK: - Buttons

struct LipslayPrimaryButton: View {
    let title: String
    var icon: String? = nil
    var enabled: Bool = true
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().tint(enabled ? LipslayPalette.atelierOnGold : LipslayPalette.ink.opacity(0.45))
                } else {
                    if let icon = icon {
                        Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                    }
                    Text(title).font(.system(size: 14, weight: .bold))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .foregroundColor(enabled ? LipslayPalette.atelierOnGold : LipslayPalette.ink.opacity(0.45))
            .background(
                Group {
                    if enabled {
                        AnyView(LipslayGradients.champagneGold)
                    } else {
                        AnyView(LipslayPalette.surface2)
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .stroke(enabled ? Color.white.opacity(0.28) : Color.clear, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .shadow(color: enabled ? LipslayPalette.luxeGold.opacity(0.22) : .clear, radius: 8, y: 3)
        }
        .disabled(!enabled || busy)
    }
}

struct AtelierEmeraldButton: View {
    let title: String
    var icon: String? = nil
    var enabled: Bool = true
    var busy: Bool = false
    let action: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().tint(enabled ? .white : LipslayPalette.ink.opacity(0.45))
                } else {
                    if let icon = icon {
                        Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                    }
                    Text(title).font(.system(size: 14, weight: .bold))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
            .foregroundColor(enabled ? .white : LipslayPalette.ink.opacity(0.45))
            .background(
                Group {
                    if enabled {
                        AnyView(LipslayGradients.atelierEmerald)
                    } else {
                        AnyView(LipslayPalette.surface2)
                    }
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .shadow(color: enabled ? LipslayPalette.atelierEmeraldBright.opacity(0.24) : .clear, radius: 8, y: 3)
        }
        .disabled(!enabled || busy)
    }
}

struct AtelierGoldSeal: View {
    var size: CGFloat = 18

    var body: some View {
        Circle()
            .fill(LipslayGradients.champagneGold)
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.54, weight: .heavy))
                    .foregroundColor(LipslayPalette.atelierOnGold)
            )
            .overlay(
                Circle().stroke(LipslayPalette.surface, lineWidth: 1.5)
            )
    }
}

struct AtelierRingAvatar: View {
    let path: String
    var initials: String = "L"
    var size: CGFloat = 48
    var hasStoryRing: Bool = false
    var isVerified: Bool = false

    private var hasValidImage: Bool {
        let clean = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return !clean.isEmpty
            && !clean.lowercased().contains("default.png")
            && !clean.lowercased().contains("logo.svg")
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if hasValidImage {
                    LipslayAsyncImage(path: path)
                        .frame(width: size, height: size)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .fill(LipslayGradients.atelierEmerald)
                        .frame(width: size, height: size)
                        .overlay(
                            Text(String(initials.prefix(2)).uppercased())
                                .font(.system(size: max(12, size * 0.36), weight: .heavy))
                                .foregroundColor(.white)
                        )
                }
            }
            .padding(hasStoryRing ? 2.5 : 0)
            .overlay(
                Circle()
                    .strokeBorder(
                        hasStoryRing ? AnyShapeStyle(LipslayGradients.champagneGold) : AnyShapeStyle(LipslayPalette.border),
                        lineWidth: hasStoryRing ? 2 : 1
                    )
            )

            if isVerified {
                AtelierGoldSeal(size: max(14, size * 0.32))
                    .offset(x: 2, y: 2)
            }
        }
    }
}

struct AtelierCardModifier: ViewModifier {
    var cornerRadius: CGFloat = Radius.md
    var useElevatedSurface: Bool = false

    func body(content: Content) -> some View {
        content
            .background(useElevatedSurface ? LipslayPalette.surface : LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(LipslayPalette.border, lineWidth: 1)
            )
    }
}

extension View {
    func atelierCard(cornerRadius: CGFloat = Radius.md, useElevatedSurface: Bool = false) -> some View {
        modifier(AtelierCardModifier(cornerRadius: cornerRadius, useElevatedSurface: useElevatedSurface))
    }
}

struct LipslayOutlineButton: View {
    let title: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .foregroundColor(LipslayPalette.ink)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(LipslayPalette.chipOutline, lineWidth: 1)
                )
        }
        .disabled(!enabled)
    }
}

// MARK: - Back bar (parity with Android `BackBar`)

struct LipslayBackBar: View {
    let title: String
    var onBack: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 12) {
            Button(action: { onBack?() ?? dismiss() }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(LipslayPalette.ink)
            }
            Text(title)
                .font(.titleLarge)
                .foregroundColor(LipslayPalette.ink)
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

// MARK: - Empty state

struct LipslayEmptyState: View {
    let icon: String
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 40))
                .foregroundColor(LipslayPalette.subtle)
            Text(title)
                .font(.headlineSmall)
                .foregroundColor(LipslayPalette.ink)
                .multilineTextAlignment(.center)
            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.bodyMedium)
                    .foregroundColor(LipslayPalette.mute)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(32)
    }
}

// MARK: - Status pill (parity with booking status tags)

struct StatusPill: View {
    let status: String
    private var color: Color {
        switch status.lowercased() {
        case "completed", "complete", "delivered": return LipslayPalette.emerald
        case "pending", "draft", "accepted": return LipslayPalette.amber
        case "cancelled", "canceled", "rejected": return LipslayPalette.danger
        default: return LipslayPalette.navBlue
        }
    }

    var body: some View {
        Text(status.capitalized)
            .font(.labelMedium)
            .foregroundColor(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }
}
