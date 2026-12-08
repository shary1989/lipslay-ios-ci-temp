import SwiftUI
import UIKit
import WebKit

// MARK: - Routing Target

enum CustomerSduiSheetTarget: Identifiable {
    case dynamicPage(slug: String, title: String)
    case webFlow(url: URL, title: String)

    var id: String {
        switch self {
        case .dynamicPage(let slug, _): return "page_\(slug)"
        case .webFlow(let url, _): return "web_\(url.absoluteString)"
        }
    }
}

// MARK: - Models

private struct CustomerSduiBannerModel {
    let text: String
    let ctaLabel: String
    let targetRoute: String
    let bgHex: String
    let textHex: String
}

private struct CustomerSduiOfferCardModel {
    let id: String
    let badge: String
    let title: String
    let subtitle: String
    let imageURL: String
    let ctaText: String
    let targetRoute: String
}

private struct CustomerSduiActionTileModel: Identifiable {
    let id: String
    let title: String
    let targetRoute: String
}

private struct CustomerSduiFaqModel: Identifiable {
    let id: String
    let question: String
    let answer: String
}

private struct CustomerSduiBlockModel: Identifiable {
    let id: String
    let type: String
    let badge: String
    let title: String
    let subtitle: String
    let bgHex: String
    let ctaText: String
    let targetRoute: String
    let imageURL: String
    let tiles: [CustomerSduiActionTileModel]
    let faqs: [CustomerSduiFaqModel]
}

// MARK: - Parsing & Route Helpers

@MainActor
private enum CustomerSduiConfigCache {
    private static var cachedSdui: LipslayJSON?
    private static var cachedAt: Date?

    static func fetch(api: ApiClient) async -> LipslayJSON? {
        if let cachedSdui, let cachedAt, Date().timeIntervalSince(cachedAt) < 120 {
            return cachedSdui
        }
        guard let res = try? await api.get("/app-config", ttlSeconds: 120) else {
            return cachedSdui
        }
        let data = res.json("data").object != nil ? res.json("data") : res
        let sdui: LipslayJSON
        if res.json("customer_sdui").object != nil {
            sdui = res.json("customer_sdui")
        } else if data.json("customer_sdui").object != nil {
            sdui = data.json("customer_sdui")
        } else if res.json("sdui").object != nil {
            sdui = res.json("sdui")
        } else if data.json("sdui").object != nil {
            sdui = data.json("sdui")
        } else {
            return cachedSdui
        }
        cachedSdui = sdui
        cachedAt = Date()
        return sdui
    }
}

private enum CustomerSduiParser {
    static func parseBanner(from root: LipslayJSON) -> CustomerSduiBannerModel? {
        let candidates = [
            root.json("announcement_banner"),
            root.json("top_banner"),
            root.json("theme_tokens").json("top_banner")
        ]
        for b in candidates where b.object != nil {
            if b.object?["enabled"] != nil && !b.bool("enabled", default: true) {
                continue
            }
            let text = firstNonEmpty(in: b, keys: ["text", "text_en", "title", "title_en", "message"])
            guard !text.isEmpty else { continue }
            let cta = firstNonEmpty(in: b, keys: ["cta_label", "cta_text", "cta"])
            let route = firstNonEmpty(in: b, keys: ["target_route", "route", "url", "href", "page_slug", "slug"])
            return CustomerSduiBannerModel(
                text: text,
                ctaLabel: cta,
                targetRoute: route,
                bgHex: firstNonEmpty(in: b, keys: ["bg_hex", "background_hex"]),
                textHex: firstNonEmpty(in: b, keys: ["text_hex", "foreground_hex"])
            )
        }
        return nil
    }

    static func parseOfferCard(from root: LipslayJSON) -> CustomerSduiOfferCardModel? {
        let candidates = [
            root.json("offer_card"),
            root.json("offer_popup")
        ]
        for o in candidates where o.object != nil {
            if o.object?["enabled"] != nil && !o.bool("enabled", default: true) {
                continue
            }
            if o.object?["is_active"] != nil && !o.bool("is_active", default: true) {
                continue
            }
            let title = firstNonEmpty(in: o, keys: ["title", "title_en"])
            let subtitle = firstNonEmpty(in: o, keys: ["subtitle", "subtitle_en", "description"])
            let image = firstNonEmpty(in: o, keys: ["image_url", "image"])
            guard !title.isEmpty || !image.isEmpty else { continue }
            let route = firstNonEmpty(in: o, keys: ["target_route", "route", "url", "href", "page_slug", "slug"])
            return CustomerSduiOfferCardModel(
                id: firstNonEmpty(in: o, keys: ["campaign_id", "id"]).isEmpty ? title : firstNonEmpty(in: o, keys: ["campaign_id", "id"]),
                badge: firstNonEmpty(in: o, keys: ["badge"]),
                title: title,
                subtitle: subtitle,
                imageURL: image,
                ctaText: firstNonEmpty(in: o, keys: ["cta_text", "cta_text_en", "cta_label", "cta"]),
                targetRoute: route
            )
        }
        return nil
    }

    static func parseBlocks(from root: LipslayJSON) -> [CustomerSduiBlockModel] {
        let keys = ["dynamic_sections", "home_injected_blocks", "blocks", "sections"]
        var rawBlocks: [LipslayJSON] = []
        for k in keys {
            let arr = root.jsonArray(k)
            if !arr.isEmpty {
                rawBlocks = arr
                break
            }
        }
        return rawBlocks.enumerated().compactMap { idx, b in
            let title = firstNonEmpty(in: b, keys: ["title", "title_en", "name"])
            let subtitle = firstNonEmpty(in: b, keys: ["subtitle", "subtitle_en", "description"])
            let tiles = b.jsonArray("tiles").enumerated().compactMap { tIdx, t -> CustomerSduiActionTileModel? in
                let tTitle = firstNonEmpty(in: t, keys: ["title", "title_en", "label"])
                guard !tTitle.isEmpty else { return nil }
                let tRoute = firstNonEmpty(in: t, keys: ["target_route", "route", "url", "href"])
                return CustomerSduiActionTileModel(id: "tile_\(idx)_\(tIdx)", title: tTitle, targetRoute: tRoute)
            }
            let faqs = b.jsonArray("items").enumerated().compactMap { fIdx, f -> CustomerSduiFaqModel? in
                let q = firstNonEmpty(in: f, keys: ["q", "question", "title"])
                let a = firstNonEmpty(in: f, keys: ["a", "answer", "body"])
                guard !q.isEmpty else { return nil }
                return CustomerSduiFaqModel(id: "faq_\(idx)_\(fIdx)", question: q, answer: a)
            }
            guard !title.isEmpty || !subtitle.isEmpty || !tiles.isEmpty || !faqs.isEmpty else {
                return nil
            }
            let bid = firstNonEmpty(in: b, keys: ["id", "key"])
            return CustomerSduiBlockModel(
                id: bid.isEmpty ? "sdui_blk_\(idx)" : bid,
                type: firstNonEmpty(in: b, keys: ["type"]).lowercased(),
                badge: firstNonEmpty(in: b, keys: ["badge"]),
                title: title,
                subtitle: subtitle,
                bgHex: firstNonEmpty(in: b, keys: ["bg_hex"]),
                ctaText: firstNonEmpty(in: b, keys: ["cta_text", "cta_label", "cta"]),
                targetRoute: firstNonEmpty(in: b, keys: ["target_route", "route", "url", "href", "page_slug", "slug"]),
                imageURL: firstNonEmpty(in: b, keys: ["image_url", "image"]),
                tiles: tiles,
                faqs: faqs
            )
        }
    }

    static func resolveRouteTarget(_ rawRoute: String, title: String) -> CustomerSduiSheetTarget? {
        let trimmed = rawRoute.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != "#" else { return nil }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("https://") {
            if let url = validatedLipslayHTTPSURL(trimmed) {
                return .webFlow(url: url, title: title.isEmpty ? "Lipslay" : title)
            }
            return nil
        }

        if lower.hasPrefix("page:") || lower.hasPrefix("sdui:") {
            let slug = String(trimmed.dropFirst(5)).trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            if !slug.isEmpty {
                return .dynamicPage(slug: slug, title: title)
            }
        }

        if lower.hasPrefix("sdui/") || lower.hasPrefix("/sdui/") || lower.hasPrefix("page/") || lower.hasPrefix("pages/") {
            let clean = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let parts = clean.split(separator: "/").map(String.init)
            if let slug = parts.last, !slug.isEmpty {
                return .dynamicPage(slug: slug, title: title)
            }
        }

        if trimmed.hasPrefix("/") {
            if let url = validatedLipslayHTTPSURL("https://lipslay.ae" + trimmed) {
                return .webFlow(url: url, title: title.isEmpty ? "Lipslay" : title)
            }
            return nil
        }

        // Plain slug routes to dynamic SDUI page
        return .dynamicPage(slug: trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/")), title: title)
    }

    static func validatedLipslayHTTPSURL(_ raw: String) -> URL? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        guard let comps = URLComponents(string: clean),
              comps.scheme?.lowercased() == "https",
              let host = comps.host?.lowercased(),
              isAllowedLipslayHost(host),
              let url = comps.url else {
            return nil
        }
        return url
    }

    static func isAllowedLipslayHost(_ host: String) -> Bool {
        let h = host.lowercased()
        return h == "lipslay.ae"
            || h.hasSuffix(".lipslay.ae")
            || h == "lipslay.com"
            || h.hasSuffix(".lipslay.com")
    }

    static func firstNonEmpty(in json: LipslayJSON, keys: [String]) -> String {
        for k in keys {
            let v = json.string(k).trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty && v.caseInsensitiveCompare("null") != .orderedSame {
                return v
            }
        }
        return ""
    }

    static func colorFromHex(_ rawHex: String, fallback: Color) -> Color {
        var clean = rawHex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return fallback }
        if clean.hasPrefix("#") { clean.removeFirst() }
        guard clean.count == 6, let val = UInt32(clean, radix: 16) else {
            return fallback
        }
        return Color(hex: val)
    }
}

// MARK: - 1. Customer SDUI Home Header View (`/v1/sdui/home`)

struct CustomerSduiHomeHeaderView: View {
    @State private var didFetch = false
    @State private var banner: CustomerSduiBannerModel?
    @State private var bannerDismissed = false
    @State private var offerCard: CustomerSduiOfferCardModel?
    @State private var offerDismissed = false
    @State private var dynamicSections: [CustomerSduiBlockModel] = []
    @State private var activeTarget: CustomerSduiSheetTarget?

    private let api = AppEnvironment.shared.api

    var body: some View {
        let showBanner = banner != nil && !bannerDismissed
        let showOffer = offerCard != nil && !offerDismissed
        let hasSections = !dynamicSections.isEmpty

        Group {
            if showBanner || showOffer || hasSections {
                VStack(spacing: 12) {
                    if let b = banner, !bannerDismissed {
                        announcementBannerView(b)
                    }
                    if let o = offerCard, !offerDismissed {
                        offerCardView(o)
                    }
                    ForEach(dynamicSections) { block in
                        CustomerSduiBlockCardView(block: block) { route, title in
                            activeTarget = CustomerSduiParser.resolveRouteTarget(route, title: title)
                        }
                        .padding(.horizontal, 20)
                    }
                }
            } else {
                EmptyView()
            }
        }
        .task {
            guard !didFetch else { return }
            didFetch = true
            await loadSduiHome()
        }
        .sheet(item: $activeTarget) { target in
            switch target {
            case .dynamicPage(let slug, let title):
                CustomerSduiDynamicPageSheet(slug: slug, initialTitle: title)
            case .webFlow(let url, let title):
                CustomerHybridWebFlowSheet(url: url, title: title)
            }
        }
    }

    @MainActor
    private func loadSduiHome() async {
        guard let sdui = await CustomerSduiConfigCache.fetch(api: api) else {
            return
        }
        let root = sdui.json("home").object != nil ? sdui.json("home") : sdui
        banner = CustomerSduiParser.parseBanner(from: root)
        offerCard = CustomerSduiParser.parseOfferCard(from: root)
        dynamicSections = CustomerSduiParser.parseBlocks(from: root)
    }

    private func announcementBannerView(_ b: CustomerSduiBannerModel) -> some View {
        let bg = CustomerSduiParser.colorFromHex(b.bgHex, fallback: Color(hex: 0x0F2A43))
        let fg = CustomerSduiParser.colorFromHex(b.textHex, fallback: LipslayPalette.luxeGoldChampagne)
        return HStack(spacing: 10) {
            Button {
                if let t = CustomerSduiParser.resolveRouteTarget(b.targetRoute, title: b.ctaLabel.isEmpty ? "Lipslay" : b.ctaLabel) {
                    activeTarget = t
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "megaphone.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(fg)
                    Text(b.text)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(fg)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    if !b.ctaLabel.isEmpty {
                        Text(b.ctaLabel)
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(fg)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(fg.opacity(0.18))
                            .clipShape(Capsule())
                    }
                }
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    bannerDismissed = true
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(fg.opacity(0.85))
                    .frame(width: 24, height: 24)
                    .background(fg.opacity(0.14))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, 20)
    }

    private func offerCardView(_ o: CustomerSduiOfferCardModel) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                if !o.imageURL.isEmpty {
                    LipslayAsyncImage(path: o.imageURL)
                        .frame(height: 132)
                        .frame(maxWidth: .infinity)
                        .clipped()
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        offerDismissed = true
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 26, height: 26)
                        .background(Color.black.opacity(0.55))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(10)
            }

            VStack(alignment: .leading, spacing: 6) {
                if !o.badge.isEmpty {
                    Text(o.badge.uppercased())
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(LipslayPalette.luxeGold.opacity(0.18))
                        .clipShape(Capsule())
                }
                if !o.title.isEmpty {
                    Text(o.title)
                        .font(.titleMedium)
                        .foregroundColor(LipslayPalette.ink)
                }
                if !o.subtitle.isEmpty {
                    Text(o.subtitle)
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(3)
                }
                if !o.ctaText.isEmpty || !o.targetRoute.isEmpty {
                    Button {
                        if let t = CustomerSduiParser.resolveRouteTarget(o.targetRoute, title: o.title) {
                            activeTarget = t
                        }
                    } label: {
                        Text(o.ctaText.isEmpty ? "Explore Offer" : o.ctaText)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(LipslayGradients.coralCta)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .padding(14)
        }
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        .padding(.horizontal, 20)
    }
}

// MARK: - Shared SDUI Block Card Renderer

private struct CustomerSduiBlockCardView: View {
    let block: CustomerSduiBlockModel
    let onTapRoute: (String, String) -> Void

    @State private var expandedFaqId: String?

    var body: some View {
        switch block.type {
        case "action_grid":
            if !block.tiles.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if !block.title.isEmpty {
                        Text(block.title)
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(block.tiles) { tile in
                            Button {
                                onTapRoute(tile.targetRoute, tile.title)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "sparkles")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(LipslayPalette.coral)
                                    Text(tile.title)
                                        .font(.labelLarge)
                                        .foregroundColor(LipslayPalette.ink)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(12)
                                .background(LipslayPalette.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                        .stroke(LipslayPalette.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

        case "faq_list":
            if !block.faqs.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if !block.title.isEmpty {
                        Text(block.title)
                            .font(.titleMedium)
                            .foregroundColor(LipslayPalette.ink)
                    }
                    ForEach(block.faqs) { faq in
                        let isOpen = expandedFaqId == faq.id
                        VStack(alignment: .leading, spacing: 6) {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    expandedFaqId = isOpen ? nil : faq.id
                                }
                            } label: {
                                HStack {
                                    Text(faq.question)
                                        .font(.bodySmall.weight(.bold))
                                        .foregroundColor(LipslayPalette.ink)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                                        .font(.caption)
                                        .foregroundColor(LipslayPalette.mute)
                                }
                            }
                            .buttonStyle(.plain)

                            if isOpen && !faq.answer.isEmpty {
                                Text(faq.answer)
                                    .font(.caption)
                                    .foregroundColor(LipslayPalette.mute)
                            }
                        }
                        .padding(.vertical, 4)
                        if faq.id != block.faqs.last?.id {
                            Divider()
                        }
                    }
                }
                .padding(14)
                .background(LipslayPalette.surface2)
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(LipslayPalette.border, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            }

        default:
            let bg = CustomerSduiParser.colorFromHex(block.bgHex, fallback: Color(hex: 0x0F2A43))
            VStack(alignment: .leading, spacing: 8) {
                if !block.badge.isEmpty {
                    Text(block.badge.uppercased())
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundColor(LipslayPalette.luxeGoldChampagne)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(LipslayPalette.luxeGold.opacity(0.22))
                        .clipShape(Capsule())
                }
                if !block.title.isEmpty {
                    Text(block.title)
                        .font(.titleMedium)
                        .foregroundColor(.white)
                }
                if !block.subtitle.isEmpty {
                    Text(block.subtitle)
                        .font(.bodySmall)
                        .foregroundColor(.white.opacity(0.85))
                }
                if !block.ctaText.isEmpty && !block.targetRoute.isEmpty {
                    Button {
                        onTapRoute(block.targetRoute, block.title)
                    } label: {
                        Text(block.ctaText)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(LipslayPalette.luxeGoldChampagne)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(bg)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                if !block.targetRoute.isEmpty {
                    onTapRoute(block.targetRoute, block.title)
                }
            }
        }
    }
}

// MARK: - 2. Customer Ladies TV Editorial Rails (hydrated from `/home` payload)

struct CustomerLadiesTvRailsSection: View {
    var apiPayload: LipslayJSON? = nil

    @State private var activeWebTarget: CustomerSduiSheetTarget?
    @State private var copiedDealCode: String?

    private var effectiveRoot: LipslayJSON? {
        guard let passed = apiPayload else { return nil }
        if hasEditorialContent(passed) {
            return passed
        }
        let data = passed.json("data")
        if data.object != nil && hasEditorialContent(data) {
            return data
        }
        let tv = passed.json("ladies_tv")
        if tv.object != nil && hasEditorialContent(tv) {
            return tv
        }
        return nil
    }

    var body: some View {
        Group {
            if let root = effectiveRoot {
                editorialContent(root)
            } else {
                EmptyView()
            }
        }
        .sheet(item: $activeWebTarget) { target in
            switch target {
            case .dynamicPage(let slug, let title):
                CustomerSduiDynamicPageSheet(slug: slug, initialTitle: title)
            case .webFlow(let url, let title):
                CustomerHybridWebFlowSheet(url: url, title: title)
            }
        }
    }

    private func hasEditorialContent(_ root: LipslayJSON) -> Bool {
        let glow = root.jsonArray("glow_tv")
        let tips = root.jsonArray("tips")
        let look = root.json("look_of_day")
        let deal = root.json("deal_clock")
        let circle = root.json("ladies_circle")
        let story = root.json("beautician_story")
        return !glow.isEmpty
            || !tips.isEmpty
            || (look.object != nil && !look.string("title").isEmpty)
            || (deal.object != nil && !deal.string("label").isEmpty)
            || (circle.object != nil && !circle.string("label").isEmpty)
            || (story.object != nil && !story.string("name").isEmpty)
    }

    @ViewBuilder
    private func editorialContent(_ root: LipslayJSON) -> some View {
        let glowClips = root.jsonArray("glow_tv")
        let look = root.json("look_of_day")
        let tips = root.jsonArray("tips")
        let deal = root.json("deal_clock")
        let circle = root.json("ladies_circle")
        let story = root.json("beautician_story")

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ladies Glow TV & Editorial")
                    .font(.titleLarge)
                    .foregroundColor(LipslayPalette.ink)
                Text("Curated looks, beauty tips & specialist stories")
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
            }
            .padding(.horizontal, 20)

            // 1. glow_tv horizontal rail
            if !glowClips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Array(glowClips.enumerated()), id: \.offset) { _, clip in
                            glowTvCard(clip)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            // 2. look_of_day + deal_clock + ladies_circle + beautician_story horizontal rail
            let hasHighlights = (look.object != nil && !look.string("title").isEmpty)
                || (deal.object != nil && !deal.string("label").isEmpty)
                || (circle.object != nil && !circle.string("label").isEmpty)
                || (story.object != nil && !story.string("name").isEmpty)

            if hasHighlights {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        if look.object != nil && !look.string("title").isEmpty {
                            lookOfDayCard(look)
                        }
                        if deal.object != nil && !deal.string("label").isEmpty {
                            dealClockCard(deal)
                        }
                        if circle.object != nil && !circle.string("label").isEmpty {
                            ladiesCircleCard(circle)
                        }
                        if story.object != nil && !story.string("name").isEmpty {
                            beauticianStoryCard(story)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }

            // 3. tips horizontal rail
            if !tips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(tips.enumerated()), id: \.offset) { _, tip in
                            tipCard(tip)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private func glowTvCard(_ clip: LipslayJSON) -> some View {
        let title = clip.string("title")
        let brand = clip.json("brand").string("label")
        let duration = clip.int("duration_sec", default: 18)
        let cta = clip.string("cta", default: "Book this look")
        let href = clip.string("href")
        let slug = clip.string("service_slug")

        return VStack(alignment: .leading, spacing: 8) {
            if !brand.isEmpty {
                Text(brand.uppercased())
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(LipslayPalette.luxeGold)
            }
            HStack(spacing: 6) {
                LipslayAsyncImage(path: clip.string("before"))
                    .frame(width: 94, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                LipslayAsyncImage(path: clip.string("after"))
                    .frame(width: 94, height: 74)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Text(title)
                .font(.labelLarge)
                .foregroundColor(LipslayPalette.ink)
                .lineLimit(2)
            Text("\(duration)s • Verified Look")
                .font(.caption2)
                .foregroundColor(LipslayPalette.mute)
            Button {
                openEditorialTarget(href: href, serviceSlug: slug, title: title)
            } label: {
                Text(cta)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(LipslayPalette.luxeGoldChampagne)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 218)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func lookOfDayCard(_ row: LipslayJSON) -> some View {
        let title = row.string("title")
        let blurb = row.string("blurb")
        let price = row.double("price_aed", default: 0)
        let cta = row.string("cta", default: "Book this look")
        let href = row.string("href")
        let slug = row.string("service_slug")

        return VStack(alignment: .leading, spacing: 8) {
            Text("LOOK OF THE DAY")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundColor(LipslayPalette.coral)
            if !row.string("image").isEmpty {
                LipslayAsyncImage(path: row.string("image"))
                    .frame(height: 92)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text(title)
                .font(.titleSmall.weight(.bold))
                .foregroundColor(LipslayPalette.ink)
                .lineLimit(2)
            if !blurb.isEmpty {
                Text(blurb)
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button {
                openEditorialTarget(href: href, serviceSlug: slug, title: title)
            } label: {
                Text(price > 0 ? "\(cta) • AED \(Money.format(price))" : cta)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(LipslayGradients.coralCta)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 240)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func dealClockCard(_ d: LipslayJSON) -> some View {
        let label = d.string("label")
        let offAed = d.int("off_aed", default: 0)
        let slotsLeft = d.int("slots_left", default: 0)
        let slotCap = d.int("slot_cap", default: 0)
        let code = d.string("code")
        let cta = d.string("cta", default: "Book Deal")
        let href = d.string("href")
        let slug = d.string("service_slug")

        return VStack(alignment: .leading, spacing: 8) {
            Text("DEAL CLOCK")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundColor(LipslayPalette.luxeGold)
            Text(label)
                .font(.titleSmall.weight(.bold))
                .foregroundColor(LipslayPalette.ink)
                .lineLimit(2)
            Text("AED \(offAed) off • \(slotsLeft)/\(slotCap) slots\(code.isEmpty ? "" : " • \(code)")")
                .font(.caption)
                .foregroundColor(LipslayPalette.mute)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                if !code.isEmpty {
                    Button {
                        UIPasteboard.general.string = code
                        copiedDealCode = code
                    } label: {
                        Text(copiedDealCode == code ? "Copied" : code)
                            .font(.system(size: 11, weight: .heavy, design: .monospaced))
                            .foregroundColor(LipslayPalette.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(LipslayPalette.pageBg)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Button {
                    openEditorialTarget(href: href, serviceSlug: slug, title: label)
                } label: {
                    Text(cta)
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(LipslayPalette.luxeGoldChampagne)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 236)
        .background(LipslayPalette.luxeGold.opacity(0.14))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.luxeGold.opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func ladiesCircleCard(_ c: LipslayJSON) -> some View {
        let label = c.string("label")
        let blurb = c.string("blurb")
        let href = c.string("href")

        return VStack(alignment: .leading, spacing: 8) {
            Text("LADIES CIRCLE")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundColor(LipslayPalette.emerald)
            Text(label)
                .font(.titleSmall.weight(.bold))
                .foregroundColor(LipslayPalette.ink)
                .lineLimit(2)
            if !blurb.isEmpty {
                Text(blurb)
                    .font(.caption)
                    .foregroundColor(LipslayPalette.mute)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            if !href.isEmpty {
                Button {
                    openEditorialTarget(href: href, serviceSlug: "", title: label)
                } label: {
                    Text("Explore Circle")
                        .font(.system(size: 11.5, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(LipslayPalette.emerald)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(width: 224)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func beauticianStoryCard(_ s: LipslayJSON) -> some View {
        let name = s.string("name")
        let blurb = s.string("blurb")
        let cta = s.string("cta", default: "View profile")
        let href = s.string("href")
        let city = s.string("city", default: "dubai")
        let slug = s.string("slug")

        return VStack(alignment: .leading, spacing: 8) {
            Text("BEAUTICIAN STORY")
                .font(.system(size: 9.5, weight: .heavy))
                .foregroundColor(LipslayPalette.luxeGold)
            HStack(spacing: 10) {
                LipslayAsyncImage(path: s.string("photo"))
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.titleSmall.weight(.bold))
                        .foregroundColor(LipslayPalette.ink)
                        .lineLimit(1)
                    if !blurb.isEmpty {
                        Text(blurb)
                            .font(.caption)
                            .foregroundColor(LipslayPalette.mute)
                            .lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                let fallbackHref = slug.isEmpty ? "" : "/\(city)/\(slug)"
                openEditorialTarget(href: href.isEmpty ? fallbackHref : href, serviceSlug: "", title: name)
            } label: {
                Text(cta)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(LipslayPalette.luxeGoldChampagne)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .frame(width: 236)
        .background(LipslayPalette.surface2)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(LipslayPalette.border, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
    }

    private func tipCard(_ tip: LipslayJSON) -> some View {
        let lang = tip.string("lang", default: "EN").uppercased()
        let title = tip.string("title")
        let bodyText = tip.string("body")
        let href = tip.string("href")
        let slug = tip.string("service_slug")

        return Button {
            openEditorialTarget(href: href, serviceSlug: slug, title: title)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text(lang)
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundColor(LipslayPalette.luxeGold)
                Text(title)
                    .font(.labelLarge)
                    .foregroundColor(LipslayPalette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !bodyText.isEmpty {
                    Text(bodyText)
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(12)
            .frame(width: 204, alignment: .leading)
            .background(LipslayPalette.surface2)
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(LipslayPalette.border, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func openEditorialTarget(href: String, serviceSlug: String, title: String) {
        let raw = !href.isEmpty ? href : (serviceSlug.isEmpty ? "" : "/beauty/dubai/s/\(serviceSlug)")
        guard !raw.isEmpty else { return }
        if let target = CustomerSduiParser.resolveRouteTarget(raw, title: title) {
            activeWebTarget = target
        }
    }
}

// MARK: - 3. Customer SDUI Dynamic Page Sheet (`/v1/sdui/page/{slug}`)

struct CustomerSduiDynamicPageSheet: View {
    let slug: String
    var initialTitle: String = ""

    @Environment(\.dismiss) private var dismiss
    @State private var pageTitle: String = ""
    @State private var blocks: [CustomerSduiBlockModel] = []
    @State private var isLoading = true
    @State private var nestedTarget: CustomerSduiSheetTarget?

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && blocks.isEmpty {
                    ProgressView("Loading…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if blocks.isEmpty {
                    LipslayEmptyState(
                        icon: "sparkles",
                        title: pageTitle.isEmpty ? "Page Unavailable" : pageTitle,
                        subtitle: "No published sections were returned for this page."
                    )
                } else {
                    ScrollView {
                        VStack(spacing: 12) {
                            ForEach(blocks) { block in
                                CustomerSduiBlockCardView(block: block) { route, title in
                                    nestedTarget = CustomerSduiParser.resolveRouteTarget(route, title: title)
                                }
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(pageTitle.isEmpty ? (initialTitle.isEmpty ? "Lipslay" : initialTitle) : pageTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .task(id: slug) {
                await loadPage()
            }
            .sheet(item: $nestedTarget) { target in
                switch target {
                case .dynamicPage(let nextSlug, let title):
                    CustomerSduiDynamicPageSheet(slug: nextSlug, initialTitle: title)
                case .webFlow(let url, let title):
                    CustomerHybridWebFlowSheet(url: url, title: title)
                }
            }
        }
    }

    @MainActor
    private func loadPage() async {
        isLoading = true
        defer { isLoading = false }
        guard let sdui = await CustomerSduiConfigCache.fetch(api: api) else {
            return
        }
        let pagesObj = sdui.json("pages")
        var matched: LipslayJSON?
        if pagesObj.json(slug).object != nil {
            matched = pagesObj.json(slug)
        } else if !sdui.jsonArray("pages").isEmpty {
            matched = sdui.jsonArray("pages").first {
                $0.string("slug").caseInsensitiveCompare(slug) == .orderedSame
            }
        } else if sdui.json(slug).object != nil {
            matched = sdui.json(slug)
        }
        guard let root = matched else { return }
        let title = CustomerSduiParser.firstNonEmpty(in: root, keys: ["title_en", "title"])
        if !title.isEmpty {
            pageTitle = title
        }
        blocks = CustomerSduiParser.parseBlocks(from: root)
    }
}

// MARK: - 4. Customer Hybrid Web Flow Sheet (`WKWebView` restricted to `https://lipslay.ae` / valid HTTPS URLs)

struct CustomerHybridWebFlowSheet: View {
    let url: URL
    var title: String = "Lipslay"

    @Environment(\.dismiss) private var dismiss
    @State private var isLoading = true

    private var isAuthorizedHTTPS: Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return CustomerSduiParser.isAllowedLipslayHost(host)
    }

    var body: some View {
        NavigationStack {
            Group {
                if isAuthorizedHTTPS {
                    ZStack(alignment: .top) {
                        CustomerRestrictedWKWebView(url: url, isLoading: $isLoading)
                            .ignoresSafeArea(edges: .bottom)
                        if isLoading {
                            ProgressView()
                                .progressViewStyle(.linear)
                                .tint(LipslayPalette.coral)
                        }
                    }
                } else {
                    LipslayEmptyState(
                        icon: "lock.shield",
                        title: "Restricted URL",
                        subtitle: "Hybrid flows only open verified HTTPS Lipslay URLs."
                    )
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

private struct CustomerRestrictedWKWebView: UIViewRepresentable {
    let url: URL
    @Binding var isLoading: Bool

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool
        var loadedURL: URL?

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let targetURL = navigationAction.request.url,
                  targetURL.scheme?.lowercased() == "https",
                  let host = targetURL.host?.lowercased(),
                  CustomerSduiParser.isAllowedLipslayHost(host) else {
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        loadIfNeeded(webView, coordinator: context.coordinator)
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        loadIfNeeded(uiView, coordinator: context.coordinator)
    }

    private func loadIfNeeded(_ webView: WKWebView, coordinator: Coordinator) {
        guard coordinator.loadedURL != url else { return }
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              CustomerSduiParser.isAllowedLipslayHost(host) else {
            return
        }
        coordinator.loadedURL = url
        var req = URLRequest(url: url)
        if let token = SessionStore.shared.token, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        webView.load(req)
    }
}
