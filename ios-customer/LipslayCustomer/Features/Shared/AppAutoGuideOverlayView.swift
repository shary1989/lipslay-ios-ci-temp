import SwiftUI

/// Android `v1.5.29` Parity: 3-Language Interactive App Auto-Guide (English / اردو / العربية)
/// with 1-tap shortcuts to UAE Ladies Home Salon Packages (100–250 AED), Lipslay AI instant
/// booking, verified female specialists, live order tracking & AED 50 GIFT50 Gift Wallet.
enum AppAutoGuidePrefs {
    private static let doneKey = "lipslay_app_auto_guide_v1_done"
    private static let langKey = "lipslay_app_auto_guide_lang"

    static var isCompleted: Bool {
        UserDefaults.standard.bool(forKey: doneKey)
    }

    static func markCompleted() {
        UserDefaults.standard.set(true, forKey: doneKey)
    }

    static func reset() {
        UserDefaults.standard.set(false, forKey: doneKey)
    }

    static var savedLanguage: String {
        get { UserDefaults.standard.string(forKey: langKey) ?? "en" }
        set { UserDefaults.standard.set(newValue, forKey: langKey) }
    }
}

extension Notification.Name {
    static let lipslayShowAppAutoGuide = Notification.Name("lipslayShowAppAutoGuide")
}

struct AppAutoGuideOverlayView: View {
    let onDismiss: () -> Void
    let onSelectTab: (CustomerRootTab) -> Void
    let onOpenOrders: () -> Void
    let onOpenWallet: () -> Void

    @State private var lang: String = AppAutoGuidePrefs.savedLanguage
    @State private var stepIndex: Int = 0

    private struct GuideSlide {
        let icon: String
        let badge: String
        let title: String
        let subtitle: String
        let ctaLabel: String
        let action: SlideAction
    }

    private enum SlideAction {
        case lipslayAi
        case wallet
        case orders
        case finish
    }

    private var isRTL: Bool { lang == "ur" || lang == "ar" }

    private var slides: [GuideSlide] {
        switch lang {
        case "ur":
            return [
                GuideSlide(
                    icon: "sparkles",
                    badge: "دبئی · شارجہ · عجمان",
                    title: "لیڈیز ہوم سیلون پیکجز (100–250 AED)",
                    subtitle: "تصدیق شدہ خواتین ماہرین (سمرن، نازیہ، مہک) کے ساتھ گھر بیٹھے فوری بکنگ کریں — لاگ ان کے بغیر بھی!",
                    ctaLabel: "✨ Lipslay AI کھولیں",
                    action: .lipslayAi
                ),
                GuideSlide(
                    icon: "gift.fill",
                    badge: "GIFT50 · 50 AED گفٹ والٹ",
                    title: "ہر بکنگ پر 12.5% فوری ڈسکاؤنٹ",
                    subtitle: "چیک آؤٹ پر GIFT50 لگائیں اور کیش آن ڈیلیوری یا کارڈ کے ساتھ فوری بچت حاصل کریں۔",
                    ctaLabel: "🎁 گفٹ والٹ دیکھیں",
                    action: .wallet
                ),
                GuideSlide(
                    icon: "calendar.badge.checkmark",
                    badge: "لائیو آرڈر ٹریکنگ",
                    title: "بکنگ اور چیٹ ایک ہی جگہ",
                    subtitle: "اپنے آرڈرز ٹریک کریں، ماہر سے براہِ راست چیٹ کریں اور محفوظ کالز کریں۔",
                    ctaLabel: "شروع کریں",
                    action: .finish
                )
            ]
        case "ar":
            return [
                GuideSlide(
                    icon: "sparkles",
                    badge: "دبي · الشارقة · عجمان",
                    title: "باقات صالون منزلي للسيدات (100–250 درهم)",
                    subtitle: "احجزي فوراً مع خبيرات معتمدات في منزلك — الحجز السريع متاح للضيوف مباشرة برقم الهاتف!",
                    ctaLabel: "✨ افتحي Lipslay AI",
                    action: .lipslayAi
                ),
                GuideSlide(
                    icon: "gift.fill",
                    badge: "GIFT50 · محفظة هدايا 50 درهم",
                    title: "خصم فوري 12.5% على كل حجز",
                    subtitle: "استخدمي كود GIFT50 عند الدفع مع خيار الدفع عند الاستلام أو البطاقة البنكية.",
                    ctaLabel: "🎁 عرض محفظة الهدايا",
                    action: .wallet
                ),
                GuideSlide(
                    icon: "calendar.badge.checkmark",
                    badge: "تتبع فوري للحجوزات",
                    title: "تتبعي طلباتك وتواصلي بسهولة",
                    subtitle: "تابعي مواعيدك مباشرة وتواصلي مع الخبيرات عبر الدردشة والمكالمات الآمنة.",
                    ctaLabel: "ابدئي الآن",
                    action: .finish
                )
            ]
        default:
            return [
                GuideSlide(
                    icon: "sparkles",
                    badge: "Dubai · Sharjah · Ajman",
                    title: "Ladies Home Salon Packages (100–250 AED)",
                    subtitle: "Book verified UAE female specialists (Simran, Nazia, Mahak) at your doorstep in 30 seconds — guest booking supported!",
                    ctaLabel: "✨ Explore Lipslay AI",
                    action: .lipslayAi
                ),
                GuideSlide(
                    icon: "gift.fill",
                    badge: "GIFT50 · AED 50 Gift Wallet",
                    title: "Instant 12.5% Off Every Booking",
                    subtitle: "Apply GIFT50 at checkout and pay via Cash at Doorstep, Lipslay Wallet, or Live Card.",
                    ctaLabel: "🎁 View Gift Wallet",
                    action: .wallet
                ),
                GuideSlide(
                    icon: "calendar.badge.checkmark",
                    badge: "Live Order Tracking & Chat",
                    title: "Track Bookings & Message Safely",
                    subtitle: "Track live specialist arrival, chat directly, and replay this ? Guide anytime from Calls & Me.",
                    ctaLabel: "Get Started",
                    action: .finish
                )
            ]
        }
    }

    var body: some View {
        let current = slides[min(stepIndex, slides.count - 1)]
        ZStack {
            Color.black.opacity(0.62)
                .ignoresSafeArea()
                .onTapGesture { completeAndClose() }

            VStack(spacing: 18) {
                HStack {
                    HStack(spacing: 6) {
                        langChip("en", "EN")
                        langChip("ur", "اردو")
                        langChip("ar", "العربية")
                    }
                    Spacer()
                    Button {
                        completeAndClose()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .foregroundColor(LipslayPalette.mute)
                    }
                }

                VStack(spacing: 12) {
                    Circle()
                        .fill(LipslayPalette.coral.opacity(0.14))
                        .frame(width: 64, height: 64)
                        .overlay(
                            Image(systemName: current.icon)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(LipslayPalette.coral)
                        )

                    Text(current.badge)
                        .font(.caption.weight(.bold))
                        .foregroundColor(LipslayPalette.coral)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(LipslayPalette.coral.opacity(0.12))
                        .clipShape(Capsule())

                    Text(current.title)
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                        .multilineTextAlignment(.center)

                    Text(current.subtitle)
                        .font(.bodyMedium)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 6) {
                    ForEach(0..<slides.count, id: \.self) { idx in
                        Capsule()
                            .fill(idx == stepIndex ? LipslayPalette.coral : LipslayPalette.border)
                            .frame(width: idx == stepIndex ? 22 : 8, height: 6)
                    }
                }

                HStack(spacing: 10) {
                    if stepIndex < slides.count - 1 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                stepIndex += 1
                            }
                        } label: {
                            Text(lang == "ur" ? "اگلا" : (lang == "ar" ? "التالي" : "Next"))
                                .font(.labelLarge)
                                .foregroundColor(LipslayPalette.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        handleAction(current.action)
                    } label: {
                        Text(current.ctaLabel)
                            .font(.labelLarge)
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(LipslayPalette.coral)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(22)
            .background(LipslayPalette.pageBg)
            .clipShape(RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                    .stroke(LipslayPalette.border, lineWidth: 1)
            )
            .padding(.horizontal, 24)
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
        }
    }

    private func langChip(_ code: String, _ label: String) -> some View {
        let active = lang == code
        return Button {
            lang = code
            AppAutoGuidePrefs.savedLanguage = code
        } label: {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundColor(active ? .white : LipslayPalette.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? LipslayPalette.coral : LipslayPalette.surface2)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func handleAction(_ action: SlideAction) {
        completeAndClose()
        switch action {
        case .lipslayAi:
            onSelectTab(.lipslayAi)
        case .wallet:
            onOpenWallet()
        case .orders:
            onOpenOrders()
        case .finish:
            break
        }
    }

    private func completeAndClose() {
        AppAutoGuidePrefs.markCompleted()
        onDismiss()
    }
}
