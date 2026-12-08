import SwiftUI
import UIKit

/// Combined wrapper & individual Studio views for:
/// 1) **12-Tool Creator Marketing Arsenal (`CreatorToolkitStudioView`)**
/// 2) **5-Layer In-App Creator Training Academy & 24/7 AI Coach (`CreatorAcademyStudioView`)**
/// 3) **Contextual `?` Help & AI Coach Sheet (`CreatorContextualHelpSheet`)**
struct CreatorToolkitAndAcademyView: View {
    var initialSection: Int = 0
    @State private var selectedMode: Int = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $selectedMode) {
                Text("🧰 12-Tool Arsenal").tag(0)
                Text("🎓 Creator Academy").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            if selectedMode == 0 {
                CreatorToolkitStudioView()
            } else {
                CreatorAcademyStudioView()
            }
        }
        .onAppear {
            selectedMode = initialSection
        }
    }
}

// MARK: - 1. Creator Toolkit (`12-Tool Creator Marketing Arsenal`)

struct CreatorToolkitStudioView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    // Bio-Shop Editor State
    @State private var handleInput: String = ""
    @State private var displayNameInput: String = ""
    @State private var headlineInput: String = ""
    @State private var bioTextInput: String = ""
    @State private var selectedTheme: String = "royal_navy"
    @State private var whatsappCtaEnabled: Bool = true

    // Named Promo Code State
    @State private var promoCodeInput: String = ""

    // AI Viral Script Writer State
    @State private var scriptTopicInput: String = "Dubai At-Home Salon & Bridal Glam"
    @State private var scriptPlatform: AutoPostPlatform = .tiktok
    @State private var scriptLanguage: CreatorContentLanguage = .en

    // Smart Digital QR Standee State
    @State private var showFullStandeeSheet: Bool = false
    @State private var standeeSaveStatus: String?
    @State private var photoSaver = PhotoLibraryImageSaver()

    private static let bioThemes: [(key: String, label: String)] = [
        ("royal_navy", "Royal Navy"),
        ("emerald_luxe", "Emerald Luxe"),
        ("desert_gold", "Desert Gold"),
        ("pearl_light", "Pearl Minimal")
    ]

    private static let quickScriptTopics: [String] = [
        "Dubai Salon at Home",
        "Bridal Makeup Specialist",
        "Pro Skincare Kit Unboxing",
        "Hamsafar Family Matchmaking"
    ]

    private var activeStandeeUrl: String {
        let trimmedHandle = handleInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHandle.isEmpty {
            let slug = trimmedHandle
                .replacingOccurrences(of: "@", with: "")
                .replacingOccurrences(of: " ", with: "")
                .lowercased()
            return "https://lipslay.ae/partner-hub/u/\(slug)"
        }
        if let standeeBio = PartnerURLNormalizer.cleanNonNullString(viewModel.toolkitStandeeInfo.bioShopUrl) {
            return PartnerHubApiClient.sanitizePublicUrl(standeeBio)
        }
        return viewModel.resolvedBioShopUrl
    }

    private var activePromoCode: String? {
        PartnerURLNormalizer.cleanNonNullString(viewModel.toolkitStandeeInfo.promoCode)
            ?? viewModel.namedPromoCodes.first?.code
            ?? PartnerURLNormalizer.cleanNonNullString(viewModel.currentUser?.partnerCode)
    }

    private var standeeQrImage: UIImage {
        QRCodeGenerator.generate(from: activeStandeeUrl, targetDimension: 960)
    }

    private var standeePosterImage: UIImage {
        let displayTitle = displayNameInput.isEmpty
            ? (viewModel.currentUser?.name ?? "Lipslay Verified Creator")
            : displayNameInput
        return QRCodeGenerator.renderBrandedCard(
            urlString: activeStandeeUrl,
            title: displayTitle,
            promoCode: activePromoCode
        )
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    toolkitHeroBanner

                    arsenalTwelveToolsGrid(scrollProxy: scrollProxy)

                    bioShopBuilderCard
                        .id("toolkit_bio_shop")

                    namedPromoCodeBuilderCard
                        .id("toolkit_promo_code")

                    aiViralScriptWriterCard
                        .id("toolkit_ai_script")

                    smartDigitalQrStandeeCard
                        .id("toolkit_qr_standee")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .refreshable {
                await viewModel.loadCreatorToolkit()
                syncBioInputsFromModel()
            }
            .onAppear {
                syncBioInputsFromModel()
            }
            .sheet(isPresented: $showFullStandeeSheet) {
                PartnerQRCodeSheet(
                    title: displayNameInput.isEmpty ? "Lipslay Creator Bio-Shop" : displayNameInput,
                    subtitle: headlineInput.isEmpty ? "Scan to Book Verified Specialists" : headlineInput,
                    urlString: activeStandeeUrl,
                    promoCode: activePromoCode
                )
            }
        }
    }

    private func syncBioInputsFromModel() {
        let bio = viewModel.bioProfile
        if handleInput.isEmpty && !bio.handle.isEmpty {
            handleInput = bio.handle
        }
        if displayNameInput.isEmpty {
            displayNameInput = bio.displayName.isEmpty ? (viewModel.currentUser?.name ?? "") : bio.displayName
        }
        if headlineInput.isEmpty {
            headlineInput = bio.headline
        }
        if bioTextInput.isEmpty {
            bioTextInput = bio.bioText
        }
        selectedTheme = bio.theme
        whatsappCtaEnabled = bio.whatsappCtaEnabled
    }

    private var toolkitHeroBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "briefcase.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("12-TOOL CREATOR MARKETING ARSENAL")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.gold)
                }
                Spacer()
                Button {
                    viewModel.openContextualHelp(context: "toolkit")
                } label: {
                    Image(systemName: "questionmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }

            Text("Bio-Shop, Vanity Codes, AI Scripts & QR Standees")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            Text("Everything you need to convert TikTok, Instagram, YouTube, WhatsApp, and offline salon visitors into 180-day attributed commissions.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.84))
        }
        .padding(18)
        .background(PartnerHubTheme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 12-Tool Arsenal Quick Launcher

    private func arsenalTwelveToolsGrid(scrollProxy: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("All 12 Creator Growth Tools")
                    .font(.headline)
                Spacer()
                PartnerBadgePill(title: "12 Active", icon: "sparkles", tint: PartnerHubTheme.royalBlue)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(viewModel.arsenalTools) { tool in
                    Button {
                        handleArsenalToolTap(tool, scrollProxy: scrollProxy)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: tool.systemIcon)
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(PartnerHubTheme.royalBlue)
                                    .frame(width: 26, height: 26)
                                    .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                                Spacer()
                                Text("#\(tool.number)")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(.secondary)
                            }

                            Text(tool.title)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Text(tool.subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)

                            Text(tool.badge)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.emerald)
                        }
                        .padding(11)
                        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                        .background(PartnerHubTheme.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func handleArsenalToolTap(_ tool: CreatorArsenalToolItem, scrollProxy: ScrollViewProxy) {
        PartnerHaptics.lightImpact()
        switch tool.actionKey {
        case "bio_shop":
            withAnimation { scrollProxy.scrollTo("toolkit_bio_shop", anchor: .top) }
        case "promo_code":
            withAnimation { scrollProxy.scrollTo("toolkit_promo_code", anchor: .top) }
        case "ai_script":
            withAnimation { scrollProxy.scrollTo("toolkit_ai_script", anchor: .top) }
        case "qr_standee":
            withAnimation { scrollProxy.scrollTo("toolkit_qr_standee", anchor: .top) }
        case "open_link_studio":
            viewModel.selectedStudioSegment = .linkStudio
            viewModel.isStudioShowingSubTool = true
        case "open_marketplace":
            viewModel.selectedTab = .marketplace
        default:
            if let template = tool.readyCopyTemplate {
                let code = activePromoCode ?? "PARTNER"
                let personalized = template.replacingOccurrences(of: "PARTNER", with: code)
                viewModel.copyTextToClipboard(
                    personalized,
                    confirmation: "Copied \(tool.title) template!"
                )
            }
        }
    }

    // MARK: - Tool 1: `@handle` Link-in-Bio Mini-Shop Editor

    private var bioShopBuilderCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("@handle Link-in-Bio Mini-Shop", systemImage: "storefront.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Live URL", icon: "globe", tint: PartnerHubTheme.emerald)
                }

                Text(activeStandeeUrl)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(PartnerHubTheme.royalBlue)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PartnerHubTheme.royalBlue.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .textSelection(.enabled)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("@handle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("zoyaglam", text: $handleInput)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.subheadline)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Display Name")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("Zoya Picks", text: $displayNameInput)
                            .font(.subheadline)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Storefront Headline")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Verified Lipslay Beauty & Lifestyle Curator", text: $headlineInput)
                        .font(.subheadline)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Bio Welcome Note")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    TextField("Book my top-rated UAE specialists…", text: $bioTextInput, axis: .vertical)
                        .lineLimit(2...3)
                        .font(.subheadline)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                // Theme Selector
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.bioThemes, id: \.key) { theme in
                            let selected = (selectedTheme == theme.key)
                            Button {
                                selectedTheme = theme.key
                                PartnerHaptics.lightImpact()
                            } label: {
                                Text(theme.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? .white : PartnerHubTheme.textPrimary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(selected ? PartnerHubTheme.navy : PartnerHubTheme.inputBackground)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(selected ? PartnerHubTheme.champagneGold.opacity(0.85) : PartnerHubTheme.cardBorder, lineWidth: selected ? 1.2 : 0.8)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Toggle("Show Direct Concierge / WhatsApp Inquiry CTA", isOn: $whatsappCtaEnabled)
                    .font(.caption.weight(.semibold))
                    .tint(PartnerHubTheme.emerald)

                HStack(spacing: 8) {
                    Button {
                        Task {
                            _ = await viewModel.saveBioShopProfile(
                                handle: handleInput,
                                displayName: displayNameInput,
                                headline: headlineInput,
                                bioText: bioTextInput,
                                theme: selectedTheme,
                                whatsappCtaEnabled: whatsappCtaEnabled
                            )
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if viewModel.isSavingBioProfile {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "checkmark.circle.fill")
                            }
                            Text(viewModel.isSavingBioProfile ? "Publishing…" : "Publish Bio-Shop")
                                .font(.footnote.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(PartnerHubTheme.royalBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                    .disabled(viewModel.isSavingBioProfile)

                    if viewModel.isAuthenticated, let shareURL = URL(string: activeStandeeUrl) {
                        ShareLink(item: shareURL) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .frame(width: 44, height: 44)
                                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share your @handle Bio-Shop!")
                        } label: {
                            Image(systemName: "person.badge.plus")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .frame(width: 44, height: 44)
                                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Tool 2: Named Promo Code (`ZOYA15`) Builder

    private var namedPromoCodeBuilderCard: some View {
        let cleanPromoCount = promoCodeInput.filter { $0.isLetter || $0.isNumber }.count
        let isPromoValidLength = cleanPromoCount >= 4

        return PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Named Vanity Promo Code", systemImage: "tag.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Verbal & Podcast Ready", tint: PartnerHubTheme.atelierGoldAccent)
                }

                Text("Create an easy-to-say code (min 4 letters/numbers, e.g. ZOYA15, MAHAKVIP) so followers who type your code at checkout credit your wallet even without clicking a link.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField("ZOYA15 (min 4 chars)", text: $promoCodeInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(size: 15, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        Task {
                            if await viewModel.createPromoCode(promoCodeInput) {
                                promoCodeInput = ""
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            if viewModel.isCreatingPromoCode {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "plus.circle.fill")
                            }
                            Text("Claim Code")
                                .font(.footnote.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(isPromoValidLength ? PartnerHubTheme.emerald : PartnerHubTheme.emerald.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .disabled(viewModel.isCreatingPromoCode || !isPromoValidLength)
                }

                if !promoCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isPromoValidLength {
                    Text("Promo code must be at least 4 letters or numbers.")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.crimson)
                }

                if !viewModel.namedPromoCodes.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(viewModel.namedPromoCodes) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.code)
                                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                                        .foregroundStyle(PartnerHubTheme.textPrimary)
                                    Text("\(item.usesCount) uses • \(viewModel.formattedWalletAmount(item.attributedEarnedAed)) earned")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    viewModel.copyTextToClipboard(
                                        item.code,
                                        confirmation: "Copied promo code \(item.code)!"
                                    )
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(PartnerHubTheme.royalBlue)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(PartnerHubTheme.royalBlue.opacity(0.10))
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(10)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    // MARK: - Tool 3: AI Viral Hook & Faceless Reel Script Writer (`UR | AR | EN | TL`)

    private var aiViralScriptWriterCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("AI Viral Hook & Faceless Script Writer", systemImage: "wand.and.stars.inverse")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "Camera-Shy Friendly", tint: PartnerHubTheme.royalBlue)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.quickScriptTopics, id: \.self) { preset in
                            Button {
                                scriptTopicInput = preset
                                PartnerHaptics.lightImpact()
                            } label: {
                                Text(preset)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(scriptTopicInput == preset ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(scriptTopicInput == preset ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                TextField("Enter Reel topic or beauty service…", text: $scriptTopicInput)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                HStack(spacing: 8) {
                    Picker("Language", selection: $scriptLanguage) {
                        ForEach(CreatorContentLanguage.allCases) { lang in
                            Text(lang.shortBadge).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)

                    Menu {
                        ForEach(AutoPostPlatform.instantSharePlatforms) { plat in
                            Button(plat.shortName) { scriptPlatform = plat }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: scriptPlatform.systemImage)
                            Text(scriptPlatform.shortName)
                        }
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(PartnerHubTheme.royalBlue.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }

                Button {
                    Task {
                        _ = await viewModel.generateViralScript(
                            topic: scriptTopicInput,
                            platform: scriptPlatform,
                            language: scriptLanguage
                        )
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isGeneratingAiScript {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(viewModel.isGeneratingAiScript ? "Writing Viral Script…" : "Generate 3 Hooks + Faceless Shot List")
                            .font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                    .background(PartnerHubTheme.navy)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
                .disabled(viewModel.isGeneratingAiScript)

                if let latestScript = viewModel.aiGeneratedScripts.first {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("🔥 3 Scroll-Stopping Hooks:")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)

                        ForEach(Array(latestScript.hooks.enumerated()), id: \.offset) { idx, hook in
                            Text("\(idx + 1). \(hook)")
                                .font(.caption)
                                .foregroundStyle(.primary)
                        }

                        Divider()

                        Text("🎬 Faceless Overlay Steps:")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.emerald)

                        ForEach(latestScript.facelessOverlaySteps, id: \.self) { shot in
                            Text("• \(shot)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Divider()

                        Text("🎙️ 30s Talking Script & #ad Caption:")
                            .font(.caption.weight(.bold))
                        Text(latestScript.talkingScript30s)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Text(latestScript.captionWithCta)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        Button {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to copy your AI script & tracked #ad caption!") else { return }
                            let bundle = """
                            HOOK:
                            \(latestScript.hooks.first ?? "")

                            30S SCRIPT:
                            \(latestScript.talkingScript30s)

                            CAPTION:
                            \(latestScript.captionWithCta)
                            """
                            viewModel.copyTextToClipboard(
                                bundle,
                                confirmation: "Copied full AI Hook + 30s Script + #ad Caption!"
                            )
                        } label: {
                            Label("Copy Full Script & #ad Caption", systemImage: "doc.on.doc.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(PartnerHubTheme.royalBlue.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(12)
                    .background(PartnerHubTheme.inputBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    // MARK: - Tool 4: Smart Digital QR Standee (`CIQRCodeGenerator`)

    private var smartDigitalQrStandeeCard: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Smart Digital QR Standee", systemImage: "qrcode.viewfinder")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(title: "CoreImage 960px", tint: PartnerHubTheme.emerald)
                }

                Text("Display on your phone, salon mirror, bridal booth, or event table card for instant camera-scan attribution.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 14) {
                    Image(uiImage: standeeQrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 112, height: 112)
                        .padding(10)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)

                    VStack(alignment: .leading, spacing: 8) {
                        if let code = activePromoCode {
                            PartnerBadgePill(
                                title: "Code: \(code.uppercased())",
                                icon: "tag.fill",
                                tint: PartnerHubTheme.atelierGoldAccent
                            )
                        }
                        Text(activeStandeeUrl)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)

                        Button {
                            guard viewModel.requireAuthForCreatorShare("Sign in free to open your personal QR Standee!") else { return }
                            showFullStandeeSheet = true
                        } label: {
                            Label("Full-Screen Standee", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(PartnerHubTheme.navy)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                if let standeeSaveStatus {
                    Text(standeeSaveStatus)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }

                HStack(spacing: 8) {
                    if viewModel.isAuthenticated {
                        let shareItem = ShareableQRImage(
                            uiImage: standeePosterImage,
                            filename: "lipslay-creator-standee.png"
                        )
                        ShareLink(
                            item: shareItem,
                            preview: SharePreview("Lipslay Creator Standee", image: Image(uiImage: standeePosterImage))
                        ) {
                            Label("Share Standee", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    } else {
                        Button {
                            _ = viewModel.requireAuthForCreatorShare("Sign in free to share your personal QR Standee!")
                        } label: {
                            Label("Sign In to Share", systemImage: "person.badge.plus")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background(PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        guard viewModel.requireAuthForCreatorShare("Sign in free to download your personal QR Standee!") else { return }
                        photoSaver.save(standeePosterImage) { err in
                            if let err {
                                standeeSaveStatus = "Save failed: \(err.localizedDescription)"
                            } else {
                                standeeSaveStatus = "Saved printable QR Standee to Photos!"
                                PartnerHaptics.success()
                            }
                        }
                    } label: {
                        Label("Save PNG", systemImage: "photo.badge.arrow.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .background(PartnerHubTheme.royalBlue.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - 2. 5-Layer Creator Training Academy & 24/7 AI Marketing Coach

struct CreatorAcademyStudioView: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @State private var expandedLessonId: String? = "l1"
    @State private var selectedQuizAnswers: [Int: Int] = [:]
    @State private var hasSubmittedQuizAttempt: Bool = false
    @State private var lastQuizScorePct: Int?
    @State private var showIgTroubleshooter: Bool = false
    @State private var coachQuestionInput: String = ""

    private var isRTL: Bool {
        viewModel.academyLanguage.isRightToLeft
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    academyHeroHeader

                    languageSwitcherBar

                    layerOneQuickStartChecklist(scrollProxy: scrollProxy)

                    layerTwoInteractiveLessonsSection

                    layerThreeCertificationQuizSection
                        .id("academy_quiz_section")

                    layerFourPlaybooksAndTroubleshooterSection

                    layerFiveAiMarketingCoachSection
                        .id("academy_ai_coach")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
            .refreshable {
                await viewModel.loadCreatorAcademy()
            }
        }
    }

    // MARK: - Header & Language Switcher (`Roman Urdu / اردو` | `العربية` | `English` | `Tagalog`)

    private var academyHeroHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "graduationcap.fill")
                        .foregroundStyle(PartnerHubTheme.gold)
                    Text("5-LAYER CREATOR ACADEMY")
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundStyle(PartnerHubTheme.gold)
                }
                Spacer()
                if viewModel.academyData.isCertifiedCreator {
                    Text("✅ Certified Creator")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(PartnerHubTheme.goldButtonInk)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(PartnerHubTheme.goldGradient)
                        .clipShape(Capsule())
                } else {
                    Text("\(viewModel.academyData.completionPct)% Complete")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.16))
                        .clipShape(Capsule())
                }
            }

            Text("Zero-to-First-Booking Creator Playbook")
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)

            ProgressView(value: Double(viewModel.academyData.completionPct) / 100.0)
                .tint(PartnerHubTheme.gold)

            Text("Learn in 60-second micro-lessons, unlock your ✅ Certified Creator badge, copy proven scripts, and ask your 24/7 AI Coach in Urdu, Arabic, English, or Tagalog.")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.84))
        }
        .padding(18)
        .background(PartnerHubTheme.heroGradient)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var languageSwitcherBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CreatorContentLanguage.allCases) { lang in
                    let active = (viewModel.academyLanguage == lang)
                    Button {
                        viewModel.setAcademyLanguage(lang)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .semibold))
                            Text(lang.label)
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(active ? .white : PartnerHubTheme.textPrimary)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(active ? PartnerHubTheme.royalBlue : PartnerHubTheme.cardBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(active ? PartnerHubTheme.champagneGold.opacity(0.75) : PartnerHubTheme.subtleBorder, lineWidth: active ? 1.2 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Layer 1: 4-Step Quick-Start Progress Checklist (`0% -> 100%`)

    private func layerOneQuickStartChecklist(scrollProxy: ScrollViewProxy) -> some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Quick-Start Checklist (0% → 100%)", systemImage: "checklist.checked")
                        .font(.headline)
                    Spacer()
                    Text("\(viewModel.academyData.checklist.filter(\.isCompleted).count)/\(max(4, viewModel.academyData.checklist.count))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(PartnerHubTheme.emerald)
                }

                ForEach(viewModel.academyData.checklist) { step in
                    HStack(spacing: 10) {
                        Image(systemName: step.isCompleted ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(step.isCompleted ? PartnerHubTheme.emerald : .secondary)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title)
                                .font(.subheadline.weight(.semibold))
                                .strikethrough(step.isCompleted, color: .secondary)
                            Text(step.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Button {
                            PartnerHaptics.lightImpact()
                            switch step.targetAction {
                            case "autopost":
                                viewModel.selectedStudioSegment = .autoPost
                                viewModel.isStudioShowingSubTool = true
                            case "toolkit":
                                viewModel.selectedStudioSegment = .toolkit
                                viewModel.isStudioShowingSubTool = true
                            default:
                                withAnimation {
                                    scrollProxy.scrollTo("academy_quiz_section", anchor: .top)
                                }
                            }
                        } label: {
                            Text(step.isCompleted ? "Done" : step.ctaLabel)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(step.isCompleted ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background((step.isCompleted ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue).opacity(0.12))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    // MARK: - Layer 2: 6 Interactive 60-Second Lessons

    private var layerTwoInteractiveLessonsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("6 Interactive 60-Second Lessons", systemImage: "play.square.stack.fill")
                    .font(.headline)
                Spacer()
                Text("\(viewModel.academyData.completedLessonIds.count)/\(viewModel.academyData.lessons.count) Read")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach(viewModel.academyData.lessons) { lesson in
                let isOpen = (expandedLessonId == lesson.id)
                PartnerSectionCard {
                    VStack(alignment: .leading, spacing: 10) {
                        Button {
                            PartnerHaptics.lightImpact()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                expandedLessonId = isOpen ? nil : lesson.id
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Text("\(lesson.number)")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(lesson.isCompleted ? PartnerHubTheme.emerald : PartnerHubTheme.navy)
                                    .clipShape(Circle())

                                Text(lesson.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)

                                Spacer()

                                PartnerBadgePill(
                                    title: lesson.isCompleted ? "Done" : lesson.durationLabel,
                                    icon: lesson.isCompleted ? "checkmark" : "clock",
                                    tint: lesson.isCompleted ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue
                                )
                            }
                        }
                        .buttonStyle(.plain)

                        if isOpen {
                            Divider()

                            Text(lesson.summary)
                                .font(.footnote)
                                .foregroundStyle(.primary)

                            ForEach(lesson.keyPoints, id: \.self) { bullet in
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "checkmark.seal.fill")
                                        .font(.caption2)
                                        .foregroundStyle(PartnerHubTheme.emerald)
                                        .padding(.top, 2)
                                    Text(bullet)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if !lesson.proTip.isEmpty {
                                HStack(alignment: .top, spacing: 6) {
                                    Image(systemName: "lightbulb.fill")
                                        .font(.caption)
                                        .foregroundStyle(PartnerHubTheme.atelierGoldAccent)
                                    Text("Pro Tip: \(lesson.proTip)")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(PartnerHubTheme.atelierGoldAccent.opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            Button {
                                Task {
                                    await viewModel.completeAcademyLesson(lesson.id)
                                }
                            } label: {
                                Label(
                                    lesson.isCompleted ? "Completed ✓" : "Mark 60s Lesson Complete",
                                    systemImage: "checkmark.circle.fill"
                                )
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(lesson.isCompleted ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Layer 3: 5-Question `✅ Certified Creator` Quiz

    private var layerThreeCertificationQuizSection: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("5-Question Certified Creator Quiz", systemImage: "rosette")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: viewModel.academyData.isCertifiedCreator ? "✅ Certified" : "Score 80%+ to Unlock",
                        tint: viewModel.academyData.isCertifiedCreator ? PartnerHubTheme.emerald : PartnerHubTheme.atelierGoldAccent
                    )
                }

                ForEach(Array(viewModel.academyData.quizQuestions.enumerated()), id: \.element.id) { qIndex, question in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Q\(qIndex + 1). \(question.question)")
                            .font(.subheadline.weight(.semibold))

                        ForEach(Array(question.options.enumerated()), id: \.offset) { optIndex, optionText in
                            let chosen = (selectedQuizAnswers[qIndex] == optIndex)
                            Button {
                                selectedQuizAnswers[qIndex] = optIndex
                                PartnerHaptics.lightImpact()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: chosen ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(chosen ? PartnerHubTheme.royalBlue : .secondary)
                                    Text(optionText)
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                }
                                .padding(10)
                                .background(chosen ? PartnerHubTheme.royalBlue.opacity(0.11) : PartnerHubTheme.inputBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }

                        if hasSubmittedQuizAttempt && !question.explanation.isEmpty {
                            let isCorrect = (selectedQuizAnswers[qIndex] == question.correctIndex)
                            Text("\(isCorrect ? "✓ Correct:" : "💡 Tip:") \(question.explanation)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(isCorrect ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                        }
                    }
                    .padding(.vertical, 4)
                }

                if let lastQuizScorePct {
                    Text("Latest Quiz Score: \(lastQuizScorePct)%")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(lastQuizScorePct >= 80 ? PartnerHubTheme.emerald : PartnerHubTheme.amber)
                }

                Button {
                    let totalQ = viewModel.academyData.quizQuestions.count
                    let orderedAnswers = (0..<totalQ).map { selectedQuizAnswers[$0] ?? -1 }
                    Task {
                        let outcome = await viewModel.submitAcademyCertificationQuiz(answers: orderedAnswers)
                        hasSubmittedQuizAttempt = true
                        lastQuizScorePct = outcome.scorePct
                    }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isSavingAcademyProgress {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "checkmark.seal.fill")
                        }
                        Text(
                            viewModel.academyData.isCertifiedCreator
                                ? "✅ Certified Lipslay Creator (Retake Quiz)"
                                : "Submit Answers & Unlock ✅ Certified Badge"
                        )
                        .font(.footnote.weight(.bold))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                    .background(viewModel.academyData.isCertifiedCreator ? PartnerHubTheme.emerald : PartnerHubTheme.royalBlue)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(selectedQuizAnswers.count < viewModel.academyData.quizQuestions.count || viewModel.isSavingAcademyProgress)
            }
        }
    }

    // MARK: - Layer 4: Copy-Paste Playbooks & Visual IG Personal -> Creator Troubleshooter

    private var layerFourPlaybooksAndTroubleshooterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Copy-Paste Playbooks & IG Setup Guide")
                .font(.headline)

            ForEach(viewModel.academyData.playbooks) { pb in
                PartnerSectionCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(pb.title)
                                .font(.subheadline.weight(.bold))
                            Spacer()
                            PartnerBadgePill(title: pb.channelBadge, tint: PartnerHubTheme.royalBlue)
                        }
                        Text(pb.scenario)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(pb.copyPasteScript)
                            .font(.caption)
                            .foregroundStyle(.primary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PartnerHubTheme.inputBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        Button {
                            let code = viewModel.currentUser?.partnerCode ?? "PARTNER"
                            let personalized = pb.copyPasteScript.replacingOccurrences(of: "PARTNER", with: code)
                            viewModel.copyTextToClipboard(personalized, confirmation: "Copied '\(pb.title)' playbook!")
                        } label: {
                            Label("1-Tap Copy Playbook", systemImage: "doc.on.doc")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.royalBlue)
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                                .background(PartnerHubTheme.royalBlue.opacity(0.11))
                                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // Visual Instagram Personal -> Creator Troubleshooter
            PartnerSectionCard {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        PartnerHaptics.lightImpact()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            showIgTroubleshooter.toggle()
                        }
                    } label: {
                        HStack {
                            Label("Visual Guide: Instagram Personal → Creator", systemImage: "camera.aperture")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: showIgTroubleshooter ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.plain)

                    if showIgTroubleshooter {
                        Divider()
                        ForEach(viewModel.academyData.igTroubleshooterSteps) { step in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: step.systemIcon)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(PartnerHubTheme.royalBlue)
                                    .clipShape(Circle())

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Step \(step.stepNumber): \(step.title)")
                                        .font(.caption.weight(.bold))
                                    Text(step.instruction)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Layer 5: 24/7 Multilingual AI Marketing Coach

    private var layerFiveAiMarketingCoachSection: some View {
        AiMarketingCoachCardView(
            screenContext: "academy",
            questionInput: $coachQuestionInput
        )
    }
}

// MARK: - Reusable 24/7 Multilingual AI Marketing Coach Card & Contextual `?` Help Sheet

struct AiMarketingCoachCardView: View {
    let screenContext: String
    @Binding var questionInput: String
    @EnvironmentObject private var viewModel: PartnerHubViewModel

    var body: some View {
        PartnerSectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("24/7 Multilingual AI Marketing Coach", systemImage: "sparkles.rectangle.stack.fill")
                        .font(.headline)
                    Spacer()
                    PartnerBadgePill(
                        title: viewModel.academyLanguage.shortBadge,
                        icon: "bubble.left.and.text.bubble.right.fill",
                        tint: PartnerHubTheme.emerald
                    )
                }

                // Quick Question Suggestions
                let suggestions = viewModel.aiCoachMessages.last?.suggestedPrompts.isEmpty == false
                    ? (viewModel.aiCoachMessages.last?.suggestedPrompts ?? [])
                    : PartnerHubViewModel.defaultCoachSuggestions(for: viewModel.academyLanguage)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions, id: \.self) { prompt in
                            Button {
                                Task {
                                    await viewModel.askAiCoach(question: prompt, screenContext: screenContext)
                                }
                            } label: {
                                Text(prompt)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(PartnerHubTheme.royalBlue)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(PartnerHubTheme.royalBlue.opacity(0.11))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                // Conversation Stream
                VStack(spacing: 8) {
                    ForEach(viewModel.aiCoachMessages.suffix(6)) { turn in
                        HStack {
                            if turn.isUser { Spacer(minLength: 28) }
                            Text(turn.message)
                                .font(.caption)
                                .foregroundStyle(turn.isUser ? .white : .primary)
                                .padding(11)
                                .background(turn.isUser ? PartnerHubTheme.royalBlue : PartnerHubTheme.inputBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .textSelection(.enabled)
                            if !turn.isUser { Spacer(minLength: 16) }
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Ask in Urdu, Arabic, English, or Tagalog…", text: $questionInput)
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(PartnerHubTheme.inputBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                    Button {
                        let q = questionInput
                        questionInput = ""
                        Task {
                            await viewModel.askAiCoach(question: q, screenContext: screenContext)
                        }
                    } label: {
                        Group {
                            if viewModel.isAskingAiCoach {
                                ProgressView().tint(.white)
                            } else {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.system(size: 20, weight: .bold))
                            }
                        }
                        .foregroundStyle(.white)
                        .frame(width: 42, height: 42)
                        .background(PartnerHubTheme.royalBlue)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .disabled(questionInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.isAskingAiCoach)
                }
            }
        }
    }
}

struct CreatorContextualHelpSheet: View {
    let contextTopic: String
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var coachQuestion: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Language Switcher inside Contextual Help Sheet
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CreatorContentLanguage.allCases) { lang in
                                let selected = (viewModel.academyLanguage == lang)
                                Button {
                                    viewModel.setAcademyLanguage(lang)
                                } label: {
                                    Text(lang.label)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(selected ? .white : PartnerHubTheme.textPrimary)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 7)
                                        .background(selected ? PartnerHubTheme.royalBlue : PartnerHubTheme.cardBackground)
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(selected ? PartnerHubTheme.champagneGold.opacity(0.75) : PartnerHubTheme.subtleBorder, lineWidth: selected ? 1.2 : 0.8)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    PartnerSectionCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Fastest Way to Earn on This Screen", systemImage: "bolt.shield.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(PartnerHubTheme.textPrimary)
                            Text(Self.contextualTip(for: contextTopic))
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Button {
                                dismiss()
                                viewModel.selectedStudioSegment = .academy
                                viewModel.isStudioShowingSubTool = true
                                viewModel.selectedTab = .studio
                            } label: {
                                Label("Open Full 5-Layer Creator Academy", systemImage: "graduationcap.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 38)
                                    .background(PartnerHubTheme.navy)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    AiMarketingCoachCardView(
                        screenContext: contextTopic,
                        questionInput: $coachQuestion
                    )
                }
                .padding(16)
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .navigationTitle("Creator Help & AI Coach")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private static func contextualTip(for rawTopic: String) -> String {
        let lower = rawTopic.lowercased()
        if lower.contains("quick") {
            return "1) Copy a warm WhatsApp/DM inquiry and tap 📋 Smart Paste to auto-fill Name, Phone, City & Category.\n2) Confirm customer callback consent and tap ⚡ Submit 10-Second Lead.\n3) Lipslay's Reception Closer calls & books the slot while you earn 50% Commission tracked on Live Lead Status!"
        }
        if lower.contains("live") {
            return "1) Arm Lipslay Live FREE + YouTube/Facebook OAuth or TikTok/IG RTMPS keys.\n2) Pin a high-converting salon, bridal, or Hamsafar offer + Flash Promo Banner.\n3) Tap 🔴 Go Multi-Live — viewers who comment BOOK automatically get your booking DM!"
        }
        if lower.contains("comment") {
            return "1) Create a rule for keywords like BOOK, PRICE, LINK with 3 rotating human public replies.\n2) Enable ⚡ Auto-Capture Phone -> 50% Quick Lead.\n3) Test everything safely in the 🧪 1-Tap Simulator before going live!"
        }
        return "1) Tap ⚡ Quick Lead for 10-second assisted closing (50% Commission) or ShareLink for 100% self-checkout Commission.\n2) Activate Comment-to-DM ('BOOK') & Multi-Live Studio in Partner Studio.\n3) Open Studio → Academy for 60s lessons & the ✅ Certified Creator badge."
    }
}
