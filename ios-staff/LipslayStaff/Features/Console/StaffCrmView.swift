import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - 5-Tab Scoped Partner Omnichannel CRM, Zone Leads, Blind Chat, WhatsApp QR & RFQ Quotes

enum StaffCrmHubTab: String, CaseIterable, Identifiable {
    case zoneLeads = "Zone Leads"
    case assignedLeads = "Assigned Leads"
    case blindChat = "Blind Chat"
    case whatsappQr = "WhatsApp QR"
    case rfqQuotes = "RFQ Quotes"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .zoneLeads: return "flame.fill"
        case .assignedLeads: return "person.crop.rectangle.stack.fill"
        case .blindChat: return "lock.shield.fill"
        case .whatsappQr: return "qrcode"
        case .rfqQuotes: return "doc.text.fill"
        }
    }
}

struct StaffCrmLeadItem: Identifiable, Hashable {
    let id: Int
    let campaignId: Int
    let userId: Int
    let conversationId: Int
    let conversationUuid: String
    let displayName: String
    let blindCode: String
    let maskedPhone: String
    let channel: String
    let serviceInterest: String
    let emirateArea: String
    let status: String
    let estimatedAed: String
    let lastSnippet: String
    let updatedTime: String
    let aiHandled: Bool

    func matchesStage(_ filter: String) -> Bool {
        if filter == "All" { return true }
        let s = status.lowercased()
        switch filter {
        case "New":
            return s.contains("new") || s.contains("incoming") || s.contains("unassigned") || s.contains("inquiry") || s.contains("open") || s.contains("hot")
        case "Contacted":
            return s.contains("contact") || s.contains("replied") || s.contains("follow") || s.contains("qualif") || s.contains("progress")
        case "Quoted":
            return s.contains("quot") || s.contains("propos") || s.contains("slot") || s.contains("offer") || s.contains("estimate")
        case "Booked":
            return s.contains("book") || s.contains("confirm") || s.contains("won") || s.contains("complete") || s.contains("paid")
        default:
            return s.contains(filter.lowercased())
        }
    }

    static func parse(_ dict: [String: Any], indexFallback: Int = 1) -> StaffCrmLeadItem? {
        if dict.bool("is_demo") || dict.bool("is_fake") { return nil }
        let rawId = dict.int("id") > 0 ? dict.int("id") : (dict.int("lead_id") > 0 ? dict.int("lead_id") : indexFallback)
        let campId = dict.int("campaign_id")
        let uid = dict.int("user_id") > 0 ? dict.int("user_id") : dict.int("customer_id")
        let convId = dict.int("conversation_id")
        let convUuid = dict.string("conversation_uuid", fallback: dict.string("uuid"))

        let rawName = dict.string("masked_client_name", fallback: dict.string("client_display_name", fallback: dict.string("customer_name", fallback: dict.string("name", fallback: dict.string("lead_name", fallback: "VIP Salon Inquiry")))))
        let rawBlind = dict.string("masked_client_id", fallback: dict.string("blind_code", fallback: dict.string("proxy_code")))
        let blind = StaffPhoneMasker.blindClientCode(id: rawId, rawCode: rawBlind)
        let masked = StaffPhoneMasker.mask(dict.string("phone", fallback: dict.string("mobile")))

        let rawChannel = dict.string("channel", fallback: dict.string("source", fallback: dict.string("platform", fallback: "whatsapp"))).lowercased()
        let normalizedChannel: String
        if rawChannel.contains("whatsapp") || rawChannel == "wa" {
            normalizedChannel = "WhatsApp"
        } else if rawChannel.contains("comment") {
            normalizedChannel = "IG Comments"
        } else if rawChannel.contains("ig") || rawChannel.contains("instagram") {
            normalizedChannel = "IG DM"
        } else if rawChannel.contains("fb") || rawChannel.contains("facebook") || rawChannel.contains("messenger") {
            normalizedChannel = "FB Messenger"
        } else {
            normalizedChannel = "Lipslay Direct"
        }

        let interest = dict.string("service_interest", fallback: dict.string("service_name", fallback: dict.string("interest", fallback: dict.string("campaign_name", fallback: "Bridal & Salon Package"))))
        let area = dict.string("area", fallback: dict.string("emirate", fallback: dict.string("city", fallback: "Dubai, UAE")))
        let st = dict.string("pipeline_stage", fallback: dict.string("stage", fallback: dict.string("status", fallback: "New"))).capitalized
        let estNum = dict.double("estimated_aed", fallback: dict.double("estimated_amount_aed", fallback: dict.double("budget_aed")))
        let estLabel = estNum > 0 ? "AED \(Int(estNum.rounded()))" : ""
        let snippet = dict.string("last_message", fallback: dict.string("message", fallback: dict.string("notes", fallback: "Interested in booking an appointment")))
        let updated = dict.string("updated_at_human", fallback: dict.string("created_at_human", fallback: dict.string("created_at", fallback: "Today")))
        let aiFlag = dict.bool("ai_handled", fallback: dict.bool("ai_closer_active"))

        return StaffCrmLeadItem(
            id: rawId,
            campaignId: campId,
            userId: uid,
            conversationId: convId,
            conversationUuid: convUuid,
            displayName: rawName,
            blindCode: blind,
            maskedPhone: masked,
            channel: normalizedChannel,
            serviceInterest: interest,
            emirateArea: area,
            status: st,
            estimatedAed: estLabel,
            lastSnippet: snippet,
            updatedTime: String(updated.prefix(16)),
            aiHandled: aiFlag
        )
    }
}

private struct StaffCrmZoneLeadItem: Identifiable, Hashable {
    var id: Int { scrapedLeadId }
    let scrapedLeadId: Int
    let crmLeadId: Int
    let maskedZoneCode: String
    let city: String
    let subZone: String
    let verifiedBadge: String
    let serviceTitle: String
    let inquiryPreview: String
    let estimatedAed: Double
    let estimatedAedLabel: String
    let postedAgo: String
    let isConnected: Bool
    let offerTemplates: [String]

    var locationLabel: String {
        if !subZone.isEmpty && subZone.caseInsensitiveCompare(city) != .orderedSame {
            return "\(city) • \(subZone)"
        }
        return city
    }

    static func parse(_ dict: [String: Any], fallbackCity: String) -> StaffCrmZoneLeadItem? {
        if dict.bool("is_demo") || dict.bool("is_fake") { return nil }
        let scrapedId = dict.int("scraped_lead_id", fallback: dict.int("id", fallback: dict.int("lead_id")))
        guard scrapedId > 0 else { return nil }
        let crmId = dict.int("crm_lead_id", fallback: dict.int("connected_lead_id"))
        let code = dict.string("masked_code", fallback: dict.string("masked_zone_code", fallback: dict.string("masked_client_id", fallback: "LIP-ZONE-\(10000 + scrapedId)")))
            .replacingOccurrences(of: "#", with: "")
        let city = dict.string("city", fallback: dict.string("emirate", fallback: fallbackCity.isEmpty ? "UAE" : fallbackCity))
        let subZone = dict.string("sub_zone", fallback: dict.string("zone", fallback: dict.string("area", fallback: dict.string("district"))))
        let badgeZone = subZone.isEmpty ? city : subZone
        let verified = dict.string("source_badge", fallback: dict.string("verified_badge", fallback: "Lipslay Verified Inquiry • \(badgeZone)"))
        let serviceTitle = dict.string("service_title", fallback: dict.string("service_interest", fallback: dict.string("service_name", fallback: dict.string("category_label", fallback: "Home Salon & Wellness Inquiry"))))
        let rawPreview = dict.string("inquiry_preview", fallback: dict.string("sanitized_preview", fallback: dict.string("masked_text", fallback: dict.string("snippet", fallback: "Looking for verified \(serviceTitle) in \(badgeZone)."))))
        let est = dict.double("estimated_aed", fallback: dict.double("estimated_amount_aed", fallback: dict.double("budget_aed", fallback: 180)))
        let estVal = est > 0 ? est : 180
        let estLabel = "AED \(Int(estVal.rounded()))"
        let posted = dict.string("posted_ago", fallback: dict.string("created_at_human", fallback: dict.string("updated_at_human", fallback: "Recent")))
        let connected = dict.bool("is_connected", fallback: dict.bool("connected", fallback: crmId > 0))

        var templates: [String] = []
        if let rawArr = dict["offer_templates"] as? [Any] {
            for entry in rawArr {
                if let obj = entry as? [String: Any] {
                    let t = obj.string("text", fallback: obj.string("offer_text", fallback: obj.string("label")))
                    if !t.isEmpty { templates.append(t) }
                } else if let s = entry as? String, !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    templates.append(s.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        if templates.isEmpty {
            templates = [
                "Available today in \(badgeZone) with 100% sterile luxury salon kit!",
                "Special Home Service Offer (\(estLabel)) — ready for your preferred slot.",
                "Slot open today! Shall I share my official Lipslay booking link?"
            ]
        }

        return StaffCrmZoneLeadItem(
            scrapedLeadId: scrapedId,
            crmLeadId: crmId,
            maskedZoneCode: code,
            city: city,
            subZone: subZone,
            verifiedBadge: verified,
            serviceTitle: serviceTitle,
            inquiryPreview: StaffCrmSanitizer.redactContactDetails(rawPreview),
            estimatedAed: estVal,
            estimatedAedLabel: estLabel,
            postedAgo: posted,
            isConnected: connected,
            offerTemplates: templates
        )
    }
}

private struct StaffCrmBlindMessage: Identifiable, Hashable {
    let id: String
    let body: String
    let senderLabel: String
    let isStaff: Bool
    let timestamp: String
}

private struct StaffCrmBlindThread: Identifiable, Hashable {
    var id: Int { leadId }
    let leadId: Int
    let maskedClientId: String
    let clientLabel: String
    let city: String
    let serviceSummary: String
    let stage: String
    let lastSnippet: String
    let updatedTime: String
    let unreadCount: Int
    let messages: [StaffCrmBlindMessage]

    static func parse(_ dict: [String: Any]) -> StaffCrmBlindThread? {
        if dict.bool("is_demo") || dict.bool("is_fake") { return nil }
        let lid = dict.int("lead_id", fallback: dict.int("id"))
        guard lid > 0 else { return nil }
        let masked = dict.string("masked_client_id", fallback: dict.string("masked_id", fallback: "LIP-CUST-\(10000 + lid)"))
            .replacingOccurrences(of: "#", with: "")
        let name = dict.string("client_display_name", fallback: dict.string("masked_client_name", fallback: dict.string("customer_name", fallback: "Verified Client (\(masked))")))
        let city = dict.string("city", fallback: dict.string("sub_zone", fallback: dict.string("area", fallback: "UAE")))
        let service = dict.string("service_interest", fallback: dict.string("service_title", fallback: dict.string("service_name", fallback: "Home Salon & Spa Inquiry")))
        let stage = dict.string("pipeline_stage", fallback: dict.string("stage", fallback: "New"))

        let msgs: [StaffCrmBlindMessage] = dict.dictArray("messages").enumerated().compactMap { idx, m in
            let raw = m.string("masked_text", fallback: m.string("text", fallback: m.string("body", fallback: m.string("message"))))
            let clean = StaffCrmSanitizer.redactContactDetails(raw)
            guard !clean.isEmpty else { return nil }
            let role = m.string("sender", fallback: m.string("sender_type", fallback: m.string("direction"))).lowercased()
            let isStaff = m.bool("is_me") || m.bool("is_staff") || ["expert", "staff", "outbound", "agent", "partner", "reception"].contains(role)
            let sender = m.string("sender_name", fallback: isStaff ? "Lipslay Specialist" : "Client \(masked)")
            let ts = String(m.string("timestamp", fallback: m.string("created_at_human", fallback: m.string("created_at"))).prefix(16))
            return StaffCrmBlindMessage(id: m.string("id", fallback: "msg_\(lid)_\(idx)"), body: clean, senderLabel: sender, isStaff: isStaff, timestamp: ts)
        }

        let snippet = StaffCrmSanitizer.redactContactDetails(
            dict.string("last_message_preview", fallback: dict.string("last_message", fallback: dict.string("snippet", fallback: msgs.last?.body ?? service)))
        )
        let updated = String(dict.string("updated_at_human", fallback: dict.string("last_message_at", fallback: dict.string("updated_at", fallback: msgs.last?.timestamp ?? "Today"))).prefix(16))
        let unread = max(0, dict.int("unread_count", fallback: dict.int("unread", fallback: dict.bool("is_unanswered") ? 1 : 0)))

        return StaffCrmBlindThread(
            leadId: lid,
            maskedClientId: masked,
            clientLabel: name,
            city: city,
            serviceSummary: service,
            stage: stage,
            lastSnippet: snippet,
            updatedTime: updated,
            unreadCount: unread,
            messages: msgs
        )
    }
}

private enum StaffCrmSanitizer {
    static func redactContactDetails(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        var output = trimmed
        // Redact emails
        output = output.replacingOccurrences(
            of: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}",
            with: "[Protected]",
            options: .regularExpression
        )
        // Redact external chat links
        output = output.replacingOccurrences(
            of: "(?i)(?:https?://)?(?:www\\.)?(?:wa\\.me|api\\.whatsapp\\.com|t\\.me)/\\S+",
            with: "[Protected]",
            options: .regularExpression
        )
        // Redact raw phone numbers outside masked codes
        output = output.replacingOccurrences(
            of: "(?<!LIP-ZONE-)(?<!LIP-CUST-)\\+?\\d[\\d\\s().-]{6,}\\d",
            with: "[Protected]",
            options: .regularExpression
        )
        return output
    }
}

struct StaffCrmView: View {
    @ObservedObject private var session = StaffSessionStore.shared

    init() {}

    @State private var selectedTab: StaffCrmHubTab = .zoneLeads
    @State private var searchText: String = ""

    // Zone Leads Tab State
    @State private var zoneLeads: [StaffCrmZoneLeadItem] = []
    @State private var zoneCity: String = "UAE"
    @State private var zoneNames: [String] = []
    @State private var selectedZoneFilter: String = ""
    @State private var connectedToday: Int = 0
    @State private var dailyLimit: Int = 50
    @State private var offerDraftByScrapedId: [Int: String] = [:]
    @State private var claimingScrapedId: Int = 0
    @State private var whatsappSmartLink: String = ""
    @State private var officialBookingUrl: String = ""

    // Assigned Leads Tab State
    @State private var leads: [StaffCrmLeadItem] = []
    @State private var matrixSummary: [String: Any] = [:]
    @State private var aiCloserEnabled: Bool = true
    @State private var isTogglingAiCloser: Bool = false
    @State private var selectedStageFilter: String = "All"

    // Blind Chat Tab State
    @State private var blindThreads: [StaffCrmBlindThread] = []
    @State private var activeBlindSheetThread: StaffCrmBlindThread?

    // WhatsApp QR Tab State
    @State private var waLoading: Bool = false
    @State private var waRequestingQr: Bool = false
    @State private var waDisconnecting: Bool = false
    @State private var waConnected: Bool = false
    @State private var waQrReady: Bool = false
    @State private var waStatusMessage: String = "Connect your business WhatsApp line with Lipslay CRM."
    @State private var waPairingCode: String = ""
    @State private var waConnectedPhone: String = ""
    @State private var waPhoneInput: String = ""
    @State private var waQrImage: UIImage?

    // Shared State
    @State private var isLoading: Bool = true
    @State private var statusToast: String?
    @State private var errorBanner: String?

    @State private var replyingLead: StaffCrmLeadItem?
    @State private var quickReplyText: String = ""
    @State private var isSendingReply: Bool = false
    @State private var activeChatConversation: StaffChatConversationItem?
    @State private var quickBookLead: StaffCrmLeadItem?

    private let stageFilters = ["All", "New", "Contacted", "Quoted", "Booked"]

    private var filteredZoneLeads: [StaffCrmZoneLeadItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return zoneLeads.filter { item in
            if !selectedZoneFilter.isEmpty && !item.locationLabel.localizedCaseInsensitiveContains(selectedZoneFilter) {
                return false
            }
            if q.isEmpty { return true }
            return item.maskedZoneCode.localizedCaseInsensitiveContains(q)
                || item.serviceTitle.localizedCaseInsensitiveContains(q)
                || item.locationLabel.localizedCaseInsensitiveContains(q)
                || item.inquiryPreview.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredAssignedLeads: [StaffCrmLeadItem] {
        leads.filter { item in
            guard item.matchesStage(selectedStageFilter) else { return false }
            let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if q.isEmpty { return true }
            return item.displayName.localizedCaseInsensitiveContains(q)
                || item.blindCode.localizedCaseInsensitiveContains(q)
                || item.serviceInterest.localizedCaseInsensitiveContains(q)
                || item.emirateArea.localizedCaseInsensitiveContains(q)
                || item.lastSnippet.localizedCaseInsensitiveContains(q)
        }
    }

    private var filteredBlindThreads: [StaffCrmBlindThread] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return blindThreads }
        return blindThreads.filter { t in
            t.clientLabel.localizedCaseInsensitiveContains(q)
                || t.maskedClientId.localizedCaseInsensitiveContains(q)
                || t.serviceSummary.localizedCaseInsensitiveContains(q)
                || t.city.localizedCaseInsensitiveContains(q)
                || t.lastSnippet.localizedCaseInsensitiveContains(q)
        }
    }

    private var totalUnreadBlindCount: Int {
        blindThreads.reduce(0) { $0 + $1.unreadCount }
    }

    private var resolvedSmartLink: String {
        if !whatsappSmartLink.isEmpty { return whatsappSmartLink }
        let slug = session.userId > 0 ? "expert-\(session.userId)" : "lipslay"
        return "https://lipslay.ae/wa/book?ref=\(slug)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let toast = statusToast {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(.black)
                    Text(toast)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(StaffTheme.gold)
            }

            if let err = errorBanner {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.white)
                    Text(err)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Dismiss") { errorBanner = nil }
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white.opacity(0.85))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(Color.red.opacity(0.9))
            }

            // 5-Tab Horizontal Pill Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(StaffCrmHubTab.allCases) { tab in
                        let active = selectedTab == tab
                        let countBadge: Int = {
                            switch tab {
                            case .zoneLeads: return zoneLeads.count
                            case .assignedLeads: return leads.count
                            case .blindChat: return totalUnreadBlindCount > 0 ? totalUnreadBlindCount : blindThreads.count
                            case .whatsappQr: return waConnected ? 1 : 0
                            case .rfqQuotes: return 0
                            }
                        }()

                        Button {
                            selectedTab = tab
                            if tab == .whatsappQr {
                                Task { await loadWhatsappSession() }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: tab.icon)
                                    .font(.caption2)
                                Text(tab.rawValue)
                                    .font(.caption.weight(.bold))
                                if tab == .whatsappQr && waConnected {
                                    Text("LIVE")
                                        .font(.system(size: 8.5, weight: .black))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(StaffTheme.emerald)
                                        .clipShape(Capsule())
                                } else if countBadge > 0 {
                                    Text("\(min(countBadge, 99))")
                                        .font(.system(size: 9.5, weight: .black))
                                        .foregroundStyle(active ? StaffTheme.gold : StaffTheme.ink)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(active ? Color.black.opacity(0.25) : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                            }
                            .foregroundStyle(active ? .black : StaffTheme.ink)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(active ? StaffTheme.gold : StaffTheme.surface)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(active ? StaffTheme.gold : StaffTheme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(StaffTheme.surface.opacity(0.6))

            if selectedTab == .zoneLeads || selectedTab == .assignedLeads || selectedTab == .blindChat {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(StaffTheme.textMuted)
                    TextField("Search LIP-CUST code, client, service, or area...", text: $searchText)
                        .font(.subheadline)
                        .foregroundStyle(StaffTheme.ink)
                    if !searchText.isEmpty {
                        Button { searchText = "" } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(StaffTheme.surface)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(StaffTheme.border, lineWidth: 1))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }

            switch selectedTab {
            case .zoneLeads:
                zoneLeadsTabView
            case .assignedLeads:
                assignedLeadsTabView
            case .blindChat:
                blindChatTabView
            case .whatsappQr:
                whatsappQrTabView
            case .rfqQuotes:
                StaffLeadsQAView(hideCrmGatewayBanner: true)
            }
        }
        .background(StaffTheme.background.ignoresSafeArea())
        .navigationTitle("Partner Omnichannel CRM")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $activeChatConversation) { conv in
            StaffChatThreadView(conversation: conv)
        }
        .sheet(item: $activeBlindSheetThread) { thread in
            StaffCrmBlindReplySheet(
                thread: thread,
                officialBookingUrl: officialBookingUrl
            ) { updatedThread in
                if let idx = blindThreads.firstIndex(where: { $0.leadId == updatedThread.leadId }) {
                    blindThreads[idx] = updatedThread
                } else {
                    blindThreads.insert(updatedThread, at: 0)
                }
                activeBlindSheetThread = updatedThread
                showStatusToast("Encrypted Blind-Proxy reply sent to \(updatedThread.maskedClientId)!")
            }
        }
        .sheet(item: $replyingLead) { lead in
            NavigationStack {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        channelBadge(lead.channel)
                        Text(lead.blindCode)
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffTheme.gold)
                        Spacer()
                        Text(lead.emirateArea)
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }

                    Text("Replying to \(lead.displayName) • \(lead.serviceInterest)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)

                    TextEditor(text: $quickReplyText)
                        .frame(height: 120)
                        .padding(8)
                        .scrollContentBackground(.hidden)
                        .background(StaffTheme.surface)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Text("Delivered safely via Lipslay Messenger Bridge — client phone remains masked.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)

                    Button {
                        Task { await sendSafeMessengerReply(lead: lead) }
                    } label: {
                        HStack {
                            Spacer()
                            if isSendingReply {
                                ProgressView().tint(.white)
                            } else {
                                Label("Send Encrypted Reply", systemImage: "paperplane.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? StaffTheme.textMuted : .white)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 13)
                        .background(quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? StaffTheme.surfaceElevated : StaffTheme.rose)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .disabled(quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSendingReply)

                    Spacer()
                }
                .padding(18)
                .background(StaffTheme.background.ignoresSafeArea())
                .navigationTitle("Quick Lead Reply")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Cancel") { replyingLead = nil }
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $quickBookLead) { lead in
            StaffAddBookingSheet(
                prefillCustomerName: lead.displayName,
                prefillNotes: "CRM Lead \(lead.blindCode) (\(lead.channel)) • Interest: \(lead.serviceInterest) • Area: \(lead.emirateArea)"
            ) { _ in
                quickBookLead = nil
                showStatusToast("Booking created for \(lead.displayName) (\(lead.blindCode))!")
                Task { await loadAllCrmData() }
            }
        }
        .task {
            await loadAllCrmData()
        }
    }

    // MARK: - Tab 1: Zone Leads

    private var zoneLeadsTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Active Zone Coverage Header
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Label("Active Zone Feed • \(zoneCity)", systemImage: "mappin.and.ellipse")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Spacer()
                        Text("\(connectedToday) / \(dailyLimit) Connected")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StaffTheme.emerald)
                    }

                    Text("100% Zero-Leak Blind-Proxy Feed: Customer inquiries matching your UAE coverage zones appear here.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.textMuted)

                    GeometryReader { geo in
                        let pct = min(1.0, Double(connectedToday) / Double(max(1, dailyLimit)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(StaffTheme.surfaceElevated)
                            Capsule()
                                .fill(StaffTheme.emerald)
                                .frame(width: geo.size.width * CGFloat(pct))
                        }
                    }
                    .frame(height: 6)

                    if !zoneNames.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                Button {
                                    selectedZoneFilter = ""
                                } label: {
                                    Text("All My Zones")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(selectedZoneFilter.isEmpty ? .black : StaffTheme.ink)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(selectedZoneFilter.isEmpty ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)

                                ForEach(zoneNames, id: \.self) { zName in
                                    let active = selectedZoneFilter.caseInsensitiveCompare(zName) == .orderedSame
                                    Button {
                                        selectedZoneFilter = active ? "" : zName
                                    } label: {
                                        Text(zName)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(active ? .black : StaffTheme.ink)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(active ? StaffTheme.gold : StaffTheme.surfaceElevated)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffPalette.navBlue.opacity(0.4), lineWidth: 1))

                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView().tint(StaffTheme.gold).padding(.vertical, 36)
                        Spacer()
                    }
                } else if filteredZoneLeads.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(StaffTheme.gold.opacity(0.65))
                        Text("No Open Zone Leads Right Now")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("New verified beauty & wellness inquiries in \(zoneCity) and your active coverage zones appear here automatically.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredZoneLeads) { zLead in
                            zoneLeadCard(zLead)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await loadAllCrmData()
        }
    }

    @ViewBuilder
    private func zoneLeadCard(_ zLead: StaffCrmZoneLeadItem) -> some View {
        let selectedOffer = offerDraftByScrapedId[zLead.scrapedLeadId] ?? zLead.offerTemplates.first ?? ""
        let isClaiming = claimingScrapedId == zLead.scrapedLeadId

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("#\(zLead.maskedZoneCode)")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(StaffPalette.navBlue.opacity(0.75))
                    .clipShape(Capsule())

                Label(zLead.locationLabel, systemImage: "mappin.and.ellipse")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(StaffTheme.ink)
                    .lineLimit(1)

                Spacer()

                Text(zLead.estimatedAedLabel)
                    .font(.caption.weight(.black))
                    .foregroundStyle(StaffTheme.emerald)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(StaffTheme.emerald.opacity(0.15))
                    .clipShape(Capsule())
            }

            HStack {
                Text(zLead.serviceTitle)
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(StaffTheme.ink)
                Spacer()
                Text(zLead.postedAgo)
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)
            }

            Text(zLead.verifiedBadge)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(StaffTheme.emerald)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(StaffTheme.emerald.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 8))

            Text("\"\(zLead.inquiryPreview)\"")
                .font(.caption)
                .foregroundStyle(StaffTheme.ink.opacity(0.9))
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StaffTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            Text("1-Tap Connect Offer Pitch:")
                .font(.caption2.weight(.bold))
                .foregroundStyle(StaffTheme.textMuted)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(zLead.offerTemplates, id: \.self) { tpl in
                        let isTplActive = selectedOffer == tpl
                        Button {
                            offerDraftByScrapedId[zLead.scrapedLeadId] = tpl
                        } label: {
                            Text(tpl)
                                .font(.caption2.weight(isTplActive ? .bold : .medium))
                                .foregroundStyle(isTplActive ? StaffTheme.rose : StaffTheme.textMuted)
                                .lineLimit(1)
                                .frame(maxWidth: 220)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(isTplActive ? StaffTheme.rose.opacity(0.24) : StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(isTplActive ? StaffTheme.rose : StaffTheme.border, lineWidth: 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                if zLead.isConnected && zLead.crmLeadId > 0 {
                    openBlindChatForZoneLead(zLead, leadId: zLead.crmLeadId)
                } else {
                    Task { await claimZoneLead(zLead, offerText: selectedOffer) }
                }
            } label: {
                HStack(spacing: 8) {
                    Spacer()
                    if isClaiming {
                        ProgressView().tint(.white)
                        Text("Claiming & Connecting...")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(.white)
                    } else {
                        Image(systemName: zLead.isConnected ? "bubble.left.and.bubble.right.fill" : "bolt.fill")
                        Text(zLead.isConnected ? "Open Connected Blind Chat" : "Claim & Send Connect Offer")
                            .font(.caption.weight(.heavy))
                    }
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(.vertical, 11)
                .background(zLead.isConnected ? StaffTheme.emerald : StaffTheme.rose)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .disabled(isClaiming)
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16).stroke(
                zLead.isConnected ? StaffTheme.emerald.opacity(0.45) : StaffTheme.border,
                lineWidth: 1
            )
        )
    }

    // MARK: - Tab 2: Assigned Leads

    private var assignedLeadsTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Privacy & Blind-Proxy Compliance Banner
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.title3)
                        .foregroundStyle(StaffTheme.emerald)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Zero-Bypass Blind Proxy Active")
                            .font(.caption.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Omnichannel WhatsApp, FB & Instagram leads are routed via encrypted Lipslay Messenger (LIP-CUST-XXXX) to protect client privacy.")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.emerald.opacity(0.35), lineWidth: 1))

                // AI Sales Closer Toggle Card
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(StaffTheme.gold.opacity(0.18))
                            .frame(width: 42, height: 42)
                        Image(systemName: "sparkles")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.gold)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("24/7 AI Sales Closer")
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            Text(aiCloserEnabled ? "AUTO-CLOSING" : "MANUAL")
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(aiCloserEnabled ? .black : StaffTheme.ink)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(aiCloserEnabled ? StaffTheme.emerald : StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                        }
                        Text("Instantly qualifies WhatsApp, IG DM & FB ad leads and converts inquiries into confirmed salon/home bookings.")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { aiCloserEnabled },
                        set: { newVal in
                            Task { await toggleAiSalesCloser(enabled: newVal) }
                        }
                    ))
                    .labelsHidden()
                    .tint(StaffTheme.emerald)
                    .disabled(isTogglingAiCloser)
                }
                .padding(14)
                .background(
                    LinearGradient(
                        colors: [StaffTheme.gold.opacity(0.14), StaffTheme.surface],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold.opacity(0.45), lineWidth: 1))

                // 4 KPI Matrix Cards
                HStack(spacing: 8) {
                    crmKpiTile(
                        value: "\(matrixSummary.int("total_leads", fallback: leads.count))",
                        label: "Assigned",
                        color: StaffTheme.ink
                    )
                    crmKpiTile(
                        value: "\(matrixSummary.int("hot_leads", fallback: leads.filter { $0.matchesStage("New") }.count))",
                        label: "New / Hot",
                        color: StaffTheme.rose
                    )
                    crmKpiTile(
                        value: "\(matrixSummary.int("converted", fallback: leads.filter { $0.matchesStage("Booked") }.count))",
                        label: "Booked",
                        color: StaffTheme.emerald
                    )
                    crmKpiTile(
                        value: "\(matrixSummary.int("ai_replies", fallback: leads.filter { $0.aiHandled }.count))",
                        label: "AI Assisted",
                        color: StaffTheme.gold
                    )
                }

                // Stage Filter Pills: All | New | Contacted | Quoted | Booked
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(stageFilters, id: \.self) { stage in
                            let active = selectedStageFilter == stage
                            Button {
                                selectedStageFilter = stage
                            } label: {
                                Text(stage)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(active ? .black : StaffTheme.ink)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(active ? StaffTheme.gold : StaffTheme.surface)
                                    .clipShape(Capsule())
                                    .overlay(
                                        Capsule().stroke(active ? StaffTheme.gold : StaffTheme.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView().tint(StaffTheme.gold).padding(.vertical, 36)
                        Spacer()
                    }
                } else if filteredAssignedLeads.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "person.2.wave.2.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(StaffTheme.gold.opacity(0.65))
                        Text("No Assigned Leads in \(selectedStageFilter)")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("Claim Zone Leads or launch an Auto-Pilot Ads Plan in Grow Suite to receive live WhatsApp, Instagram & Facebook leads here.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    LazyVStack(spacing: 12) {
                        ForEach(filteredAssignedLeads) { lead in
                            leadCardView(lead)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await loadAllCrmData()
        }
    }

    // MARK: - Tab 3: Blind Chat Quick Launcher

    private var blindChatTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield.fill")
                        .font(.title3)
                        .foregroundStyle(StaffTheme.emerald)
                    Text("Blind-Proxy Relay Active: Customer & Bridge numbers stay hidden. Close bookings safely on Lipslay.")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.ink)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StaffTheme.emerald.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(StaffTheme.emerald.opacity(0.4), lineWidth: 1))

                if isLoading {
                    HStack {
                        Spacer()
                        ProgressView().tint(StaffTheme.gold).padding(.vertical, 36)
                        Spacer()
                    }
                } else if filteredBlindThreads.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "bubble.left.and.exclamationmark.bubble.right.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(StaffTheme.textMuted)
                        Text("No Blind-Proxy Chats Yet")
                            .font(.headline)
                            .foregroundStyle(StaffTheme.ink)
                        Text("Tap Claim & Send Connect Offer on any Zone Lead or wait for verified customer inquiries to start an encrypted Blind Chat.")
                            .font(.caption)
                            .foregroundStyle(StaffTheme.textMuted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 36)
                    .background(StaffTheme.surface)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(filteredBlindThreads) { thread in
                            Button {
                                activeBlindSheetThread = thread
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(thread.clientLabel)
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(StaffTheme.ink)
                                                .lineLimit(1)
                                            Text("\(thread.serviceSummary) • \(thread.city)")
                                                .font(.caption2)
                                                .foregroundStyle(StaffTheme.textMuted)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        if thread.unreadCount > 0 {
                                            Text("\(thread.unreadCount) new")
                                                .font(.system(size: 10, weight: .black))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(StaffTheme.rose)
                                                .clipShape(Capsule())
                                        } else {
                                            Text(thread.updatedTime)
                                                .font(.caption2)
                                                .foregroundStyle(StaffTheme.textMuted)
                                        }
                                    }

                                    Text(thread.lastSnippet)
                                        .font(.caption)
                                        .foregroundStyle(StaffTheme.ink.opacity(0.9))
                                        .lineLimit(2)

                                    HStack {
                                        Text(thread.maskedClientId)
                                            .font(.system(size: 10, weight: .heavy))
                                            .foregroundStyle(StaffTheme.gold)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(StaffTheme.gold.opacity(0.15))
                                            .clipShape(Capsule())
                                        Spacer()
                                        Label("Open Blind Chat", systemImage: "lock.fill")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(StaffPalette.navBlue)
                                            .clipShape(Capsule())
                                    }
                                }
                                .padding(14)
                                .background(StaffTheme.surface)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16).stroke(
                                        thread.unreadCount > 0 ? StaffTheme.rose.opacity(0.55) : StaffTheme.border,
                                        lineWidth: 1
                                    )
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
        .refreshable {
            await loadAllCrmData()
        }
    }

    // MARK: - Tab 4: WhatsApp QR Pairing & Mirror Poster

    private var whatsappQrTabView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Dual-Mode Privacy Card
                VStack(alignment: .leading, spacing: 8) {
                    Text("Dual-Mode WhatsApp & Zero-Leak CRM")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("1. Lipslay Zone Leads stay 100% Blind-Proxy masked so customer & bridge phone numbers never leak.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.emerald)
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Text("2. Your Linked Business WhatsApp connects with Lipslay CRM so you manage your own client chats seamlessly.")
                        .font(.caption2)
                        .foregroundStyle(StaffTheme.ink.opacity(0.9))
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffPalette.navBlue.opacity(0.4), lineWidth: 1))

                // Live WhatsApp Session & QR Pairing Card
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Live WhatsApp Business Link")
                                .font(.subheadline.weight(.heavy))
                                .foregroundStyle(StaffTheme.ink)
                            Text(waStatusMessage)
                                .font(.caption2)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                        Spacer()
                        Text(waConnected ? "CONNECTED" : (waQrReady ? "SCAN QR" : "NOT LINKED"))
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(waConnected ? .black : (waQrReady ? .white : StaffTheme.ink))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(waConnected ? StaffTheme.emerald : (waQrReady ? StaffTheme.rose : StaffTheme.surfaceElevated))
                            .clipShape(Capsule())
                    }

                    if waLoading {
                        HStack {
                            Spacer()
                            ProgressView().tint(StaffTheme.gold).padding(.vertical, 18)
                            Spacer()
                        }
                    } else if waConnected {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Connected to Lipslay CRM")
                                    .font(.caption.weight(.heavy))
                                    .foregroundStyle(StaffTheme.emerald)
                                if !waConnectedPhone.isEmpty {
                                    Text("Linked Line: \(waConnectedPhone)")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.ink)
                                }
                            }
                            Spacer()
                            Button {
                                Task { await disconnectWhatsappSession() }
                            } label: {
                                Text(waDisconnecting ? "Disconnecting..." : "Disconnect")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(StaffPalette.danger)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(StaffPalette.danger.opacity(0.14))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .disabled(waDisconnecting)
                        }
                        .padding(12)
                        .background(StaffTheme.emerald.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    } else {
                        TextField("Optional Business Phone for Pairing Code (+971 50...)", text: $waPhoneInput)
                            .keyboardType(.phonePad)
                            .padding(11)
                            .background(StaffTheme.surfaceElevated)
                            .foregroundStyle(StaffTheme.ink)
                            .clipShape(RoundedRectangle(cornerRadius: 10))

                        Button {
                            Task { await requestWhatsappQr() }
                        } label: {
                            HStack(spacing: 8) {
                                Spacer()
                                if waRequestingQr {
                                    ProgressView().tint(.white)
                                    Text("Requesting Live QR...")
                                } else {
                                    Image(systemName: "qrcode.viewfinder")
                                    Text("Generate Live WhatsApp QR")
                                }
                                Spacer()
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.vertical, 12)
                            .background(StaffTheme.emerald)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .disabled(waRequestingQr)

                        if let qrImg = waQrImage {
                            VStack(spacing: 8) {
                                Image(uiImage: qrImg)
                                    .interpolation(.none)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 210, height: 210)
                                    .padding(10)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                Text("Open WhatsApp → Linked Devices → Link a Device")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(StaffTheme.textMuted)
                            }
                            .frame(maxWidth: .infinity)
                        }

                        if !waPairingCode.isEmpty {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("8-Character Pairing Code")
                                        .font(.caption2)
                                        .foregroundStyle(StaffTheme.textMuted)
                                    Text(waPairingCode)
                                        .font(.title3.monospaced().weight(.black))
                                        .foregroundStyle(StaffTheme.gold)
                                }
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = waPairingCode
                                    showStatusToast("Pairing code copied!")
                                } label: {
                                    Label("Copy", systemImage: "doc.on.doc")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(StaffTheme.gold)
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(12)
                            .background(StaffTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(14)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(waConnected ? StaffTheme.emerald : StaffTheme.border, lineWidth: 1))

                // Branded Mirror Poster & Smart Link QR
                VStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Salon Mirror Poster & Branded Smart Link QR")
                            .font(.subheadline.weight(.heavy))
                            .foregroundStyle(StaffTheme.ink)
                        Text("Display on your salon mirror or share on Instagram bio so walk-in & social clients message you with full CRM attribution.")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let posterQr = generateQrImage(from: resolvedSmartLink) {
                        VStack(spacing: 8) {
                            Text("SCAN TO BOOK & CHAT")
                                .font(.system(size: 10, weight: .black))
                                .tracking(1.4)
                                .foregroundStyle(StaffPalette.coral)
                            Image(uiImage: posterQr)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 176, height: 176)
                            Text(session.name.isEmpty ? "Lipslay Verified Salon Partner" : session.name)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                        }
                        .padding(16)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.gold, lineWidth: 2))
                    }

                    Text(resolvedSmartLink)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffPalette.navBlue)
                        .lineLimit(1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 10))

                    HStack(spacing: 10) {
                        Button {
                            UIPasteboard.general.string = resolvedSmartLink
                            showStatusToast("Smart Link copied!")
                        } label: {
                            Label("Copy Link", systemImage: "doc.on.doc")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffTheme.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(StaffTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        if let url = URL(string: resolvedSmartLink) {
                            ShareLink(item: url, message: Text("Book or chat with me directly via Lipslay Official Concierge:")) {
                                Label("Share Poster Link", systemImage: "square.and.arrow.up")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(StaffTheme.gold)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                            }
                        }
                    }
                }
                .padding(16)
                .background(StaffTheme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
            }
            .padding(16)
        }
        .refreshable {
            await loadWhatsappSession()
        }
    }

    // MARK: - Shared Lead Card & Helpers

    private func crmKpiTile(value: String, label: String, color: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.headline.weight(.black))
                .foregroundStyle(color)
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(StaffTheme.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(StaffTheme.border, lineWidth: 1))
    }

    @ViewBuilder
    private func leadCardView(_ lead: StaffCrmLeadItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                channelBadge(lead.channel)
                Text(lead.blindCode)
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(StaffTheme.gold)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(StaffTheme.gold.opacity(0.15))
                    .clipShape(Capsule())
                if lead.aiHandled {
                    Label("AI Closer", systemImage: "sparkles")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(StaffTheme.emerald)
                }
                Spacer()
                Text(lead.updatedTime)
                    .font(.caption2)
                    .foregroundStyle(StaffTheme.textMuted)
            }

            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(lead.displayName)
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(StaffTheme.ink)
                    Text("\(lead.serviceInterest) • \(lead.emirateArea)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.gold)
                    if !lead.maskedPhone.isEmpty {
                        Text("Masked ID: \(lead.maskedPhone)")
                            .font(.caption2)
                            .foregroundStyle(StaffTheme.textMuted)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text(lead.status.uppercased())
                        .font(.system(size: 9.5, weight: .heavy))
                        .foregroundStyle(StaffTheme.ink)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Capsule())
                    if !lead.estimatedAed.isEmpty {
                        Text(lead.estimatedAed)
                            .font(.caption2.weight(.black))
                            .foregroundStyle(StaffTheme.emerald)
                    }
                }
            }

            if !lead.lastSnippet.isEmpty {
                Text("\"\(lead.lastSnippet)\"")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.ink.opacity(0.88))
                    .lineLimit(3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(StaffTheme.surfaceElevated.opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }

            HStack(spacing: 8) {
                Button {
                    quickReplyText = "Hi \(lead.displayName), thank you for reaching out on Lipslay! I have availability for \(lead.serviceInterest) today — what time works best for you?"
                    replyingLead = lead
                } label: {
                    Label("Quick Reply", systemImage: "arrowshape.turn.up.left.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(StaffTheme.rose)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    Task { await openSafeLeadThread(lead) }
                } label: {
                    Label("Open Chat", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffTheme.ink)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(StaffTheme.surfaceElevated)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    quickBookLead = lead
                } label: {
                    Label("Quick Book", systemImage: "calendar.badge.plus")
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(StaffTheme.gold)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(StaffTheme.border, lineWidth: 1))
    }

    private func channelIcon(_ channel: String) -> String {
        switch channel {
        case "WhatsApp": return "message.fill"
        case "IG DM": return "paperplane.fill"
        case "IG Comments": return "text.bubble.fill"
        case "FB Messenger": return "bolt.horizontal.circle.fill"
        default: return "sparkles"
        }
    }

    private func channelBadge(_ channel: String) -> some View {
        let color: Color
        switch channel {
        case "WhatsApp": color = Color(hex: 0x25D366)
        case "IG DM", "IG Comments": color = Color(hex: 0xE1306C)
        case "FB Messenger": color = Color(hex: 0x0084FF)
        default: color = StaffTheme.emerald
        }
        return HStack(spacing: 4) {
            Image(systemName: channelIcon(channel))
                .font(.system(size: 9, weight: .bold))
            Text(channel)
                .font(.system(size: 9.5, weight: .heavy))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(color.opacity(0.88))
        .clipShape(Capsule())
    }

    private func showStatusToast(_ message: String) {
        statusToast = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if statusToast == message { statusToast = nil }
        }
    }

    // MARK: - Networking

    private func loadAllCrmData() async {
        isLoading = true
        defer { isLoading = false }

        async let zoneTask: Void = loadZoneLeadsFeed()
        async let assignedTask: Void = loadAssignedLeads()
        async let blindTask: Void = loadBlindChats()
        _ = await (zoneTask, assignedTask, blindTask)
    }

    private func loadZoneLeadsFeed() async {
        let res = try? await StaffAPIClient.shared.get("v1/partner-zone-leads/feed")

        guard let feed = res else { return }
        let root = feed.dict("data") ?? feed
        let provider = feed.dict("provider") ?? root.dict("provider")
        let cov = feed.dict("zone_coverage") ?? root.dict("zone_coverage") ?? feed.dict("coverage") ?? root.dict("coverage")

        let city = cov?.string("city") ?? provider?.string("city") ?? root.string("city")
        if !city.isEmpty { zoneCity = city }

        connectedToday = cov?.int("connected_today") ?? root.int("connected_today")
        let limitVal = cov?.int("daily_limit") ?? root.int("daily_limit")
        if limitVal > 0 { dailyLimit = limitVal }

        if let link = provider?.string("whatsapp_smart_link"), !link.isEmpty {
            whatsappSmartLink = link
        } else if let link = root.string("whatsapp_smart_link") as String?, !link.isEmpty {
            whatsappSmartLink = link
        }
        if let bUrl = provider?.string("booking_url"), !bUrl.isEmpty {
            officialBookingUrl = bUrl
        }

        var zNames: [String] = []
        let rawZones = cov?.dictArray("zones") ?? cov?.dictArray("active_zones") ?? provider?.dictArray("zones") ?? root.dictArray("active_zones")
        for z in rawZones {
            let n = z.string("name", fallback: z.string("zone_name", fallback: z.string("title")))
            if !n.isEmpty { zNames.append(n) }
        }
        if zNames.isEmpty, let strZones = (cov?["zones"] as? [String]) ?? (root["active_zones"] as? [String]) {
            zNames = strZones.filter { !$0.isEmpty }
        }
        zoneNames = Array(Set(zNames)).sorted()

        let rawHot = feed.dictArray("hot_zone_leads").isEmpty
            ? (root.dictArray("hot_zone_leads").isEmpty
                ? (feed.dictArray("zone_leads").isEmpty ? root.dictArray("zone_leads") : feed.dictArray("zone_leads"))
                : root.dictArray("hot_zone_leads"))
            : feed.dictArray("hot_zone_leads")

        let parsedHot = rawHot.compactMap { StaffCrmZoneLeadItem.parse($0, fallbackCity: zoneCity) }
        zoneLeads = parsedHot
        for hz in parsedHot {
            if offerDraftByScrapedId[hz.scrapedLeadId] == nil, let first = hz.offerTemplates.first {
                offerDraftByScrapedId[hz.scrapedLeadId] = first
            }
        }

        let feedThreads = (feed.dictArray("blind_threads").isEmpty ? root.dictArray("blind_threads") : feed.dictArray("blind_threads"))
            .compactMap { StaffCrmBlindThread.parse($0) }
        if !feedThreads.isEmpty {
            mergeBlindThreads(feedThreads)
        }
    }

    private func claimZoneLead(_ zLead: StaffCrmZoneLeadItem, offerText: String) async {
        claimingScrapedId = zLead.scrapedLeadId
        errorBanner = nil
        defer { claimingScrapedId = 0 }

        let pitch = offerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Available in \(zLead.locationLabel) — happy to confirm your booking!"
            : offerText.trimmingCharacters(in: .whitespacesAndNewlines)

        let body: [String: Any] = [
            "scraped_lead_id": zLead.scrapedLeadId,
            "lead_id": zLead.scrapedLeadId,
            "offer_text": pitch,
            "estimated_aed": zLead.estimatedAed
        ]

        var response: [String: Any]?
        do {
            response = try await StaffAPIClient.shared.post("v1/partner-zone-leads/connect", body: body)
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not claim zone lead right now."
            return
        }

        guard let res = response else {
            errorBanner = "Could not claim zone lead right now."
            return
        }

        let dataNode = res.dict("data") ?? res
        let resolvedLeadId = dataNode.int("lead_id", fallback: res.int("lead_id", fallback: zLead.crmLeadId > 0 ? zLead.crmLeadId : zLead.scrapedLeadId))

        if let idx = zoneLeads.firstIndex(where: { $0.scrapedLeadId == zLead.scrapedLeadId }) {
            let old = zoneLeads[idx]
            zoneLeads[idx] = StaffCrmZoneLeadItem(
                scrapedLeadId: old.scrapedLeadId,
                crmLeadId: resolvedLeadId,
                maskedZoneCode: old.maskedZoneCode,
                city: old.city,
                subZone: old.subZone,
                verifiedBadge: old.verifiedBadge,
                serviceTitle: old.serviceTitle,
                inquiryPreview: old.inquiryPreview,
                estimatedAed: old.estimatedAed,
                estimatedAedLabel: old.estimatedAedLabel,
                postedAgo: old.postedAgo,
                isConnected: true,
                offerTemplates: old.offerTemplates
            )
        }

        connectedToday += 1
        showStatusToast("Connected via Lipslay Concierge! Opening Blind Chat...")
        openBlindChatForZoneLead(zLead, leadId: resolvedLeadId, sentOffer: pitch)
    }

    private func openBlindChatForZoneLead(_ zLead: StaffCrmZoneLeadItem, leadId: Int, sentOffer: String? = nil) {
        if let existing = blindThreads.first(where: { $0.leadId == leadId }) {
            selectedTab = .blindChat
            activeBlindSheetThread = existing
            return
        }
        var msgs: [StaffCrmBlindMessage] = [
            StaffCrmBlindMessage(
                id: "inq_\(zLead.scrapedLeadId)",
                body: zLead.inquiryPreview,
                senderLabel: "Client \(zLead.maskedZoneCode)",
                isStaff: false,
                timestamp: zLead.postedAgo
            )
        ]
        if let pitch = sentOffer, !pitch.isEmpty {
            msgs.append(StaffCrmBlindMessage(
                id: "offer_\(Int(Date().timeIntervalSince1970))",
                body: pitch,
                senderLabel: session.name.isEmpty ? "Specialist" : session.name,
                isStaff: true,
                timestamp: "Just now"
            ))
        }
        let thread = StaffCrmBlindThread(
            leadId: leadId,
            maskedClientId: zLead.maskedZoneCode,
            clientLabel: "Verified Client (\(zLead.maskedZoneCode))",
            city: zLead.locationLabel,
            serviceSummary: zLead.serviceTitle,
            stage: "Contacted",
            lastSnippet: sentOffer ?? zLead.inquiryPreview,
            updatedTime: "Just now",
            unreadCount: 0,
            messages: msgs
        )
        mergeBlindThreads([thread])
        selectedTab = .blindChat
        activeBlindSheetThread = thread
    }

    private func loadBlindChats() async {
        guard let res = try? await StaffAPIClient.shared.get("v1/blind-proxy/chats") else { return }
        let root = res.dict("data") ?? res
        let raw = res.dictArray("threads").isEmpty
            ? (res.dictArray("chats").isEmpty ? root.dictArray("threads") : res.dictArray("chats"))
            : res.dictArray("threads")
        let parsed = raw.compactMap { StaffCrmBlindThread.parse($0) }
        mergeBlindThreads(parsed)
    }

    private func mergeBlindThreads(_ incoming: [StaffCrmBlindThread]) {
        var map: [Int: StaffCrmBlindThread] = [:]
        for t in blindThreads + incoming {
            if let existing = map[t.leadId] {
                if existing.messages.isEmpty && !t.messages.isEmpty {
                    map[t.leadId] = t
                }
            } else {
                map[t.leadId] = t
            }
        }
        blindThreads = Array(map.values).sorted { $0.unreadCount > $1.unreadCount }
    }

    private func loadWhatsappSession() async {
        waLoading = true
        defer { waLoading = false }

        var res: [String: Any]?
        do {
            res = try await StaffAPIClient.shared.get("whatsapp/session/status")
        } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
            res = try? await StaffAPIClient.shared.get("v1/partner-zone-leads/whatsapp-session", query: ["action": "status"])
        } catch {
            res = try? await StaffAPIClient.shared.get("v1/partner-zone-leads/whatsapp-session", query: ["action": "status"])
        }

        if let payload = res {
            applyWhatsappSessionPayload(payload)
        }
    }

    private func requestWhatsappQr() async {
        waRequestingQr = true
        errorBanner = nil
        defer { waRequestingQr = false }

        var body: [String: Any] = ["action": "qr"]
        let cleanPhone = waPhoneInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPhone.isEmpty {
            body["phone_number"] = cleanPhone
        }

        var res: [String: Any]?
        do {
            res = try await StaffAPIClient.shared.post("whatsapp/session/qr", body: body)
        } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
            res = try? await StaffAPIClient.shared.post("v1/partner-zone-leads/whatsapp-session", body: body)
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not request WhatsApp QR right now. Please try again."
            return
        }

        if let payload = res {
            applyWhatsappSessionPayload(payload)
        } else {
            errorBanner = "Could not request WhatsApp QR right now. Please try again."
        }
    }

    private func disconnectWhatsappSession() async {
        waDisconnecting = true
        errorBanner = nil
        defer { waDisconnecting = false }

        var res: [String: Any]?
        do {
            res = try await StaffAPIClient.shared.post("whatsapp/session/disconnect", body: [:])
        } catch let err as StaffApiError where err.code == 404 || err.code == 405 {
            res = try? await StaffAPIClient.shared.post("v1/partner-zone-leads/whatsapp-session", body: ["action": "disconnect"])
        } catch {
            errorBanner = (error as? StaffApiError)?.message ?? "Could not disconnect WhatsApp session."
            return
        }

        if res != nil {
            waConnected = false
            waQrReady = false
            waQrImage = nil
            waPairingCode = ""
            showStatusToast("WhatsApp session disconnected.")
            await loadWhatsappSession()
        } else {
            errorBanner = "Could not disconnect WhatsApp session."
        }
    }

    private func applyWhatsappSessionPayload(_ payload: [String: Any]) {
        let dataNode = payload.dict("data") ?? payload
        let statusStr = payload.string("status", fallback: dataNode.string("status")).lowercased()
        let isConn = payload.bool("connected") || dataNode.bool("connected") || statusStr == "connected"
        waConnected = isConn

        let qrDataUrl = payload.string("qr_data_url", fallback: payload.string("qr_data", fallback: dataNode.string("qr_data_url")))
        let qrRaw = payload.string("qr_code", fallback: payload.string("qr_string", fallback: payload.string("qr", fallback: dataNode.string("qr_code"))))

        if !isConn {
            waQrImage = decodeQrImage(dataUrl: qrDataUrl, rawString: qrRaw)
        } else {
            waQrImage = nil
        }

        waQrReady = !isConn && (payload.bool("qr_ready") || waQrImage != nil)
        let pCode = payload.string("pairing_code", fallback: dataNode.string("pairing_code"))
        if !pCode.isEmpty { waPairingCode = pCode }

        let accounts = payload.dictArray("accounts").isEmpty ? dataNode.dictArray("accounts") : payload.dictArray("accounts")
        let linkedPhone = accounts.first(where: { $0.string("status").lowercased() == "connected" })?.string("phone_number")
            ?? payload.dict("session")?.string("wa_number")
            ?? ""
        waConnectedPhone = linkedPhone

        let serverMsg = payload.string("message", fallback: dataNode.string("message"))
        if !serverMsg.isEmpty {
            waStatusMessage = serverMsg
        } else {
            waStatusMessage = isConn
                ? "WhatsApp Business line is live with Lipslay CRM."
                : "Tap 'Generate Live WhatsApp QR' to link your business WhatsApp."
        }
    }

    private func decodeQrImage(dataUrl: String, rawString: String) -> UIImage? {
        let cleanUrl = dataUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanUrl.lowercased().hasPrefix("data:image/"),
           let range = cleanUrl.range(of: ";base64,", options: .caseInsensitive) {
            let b64 = String(cleanUrl[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
               let img = UIImage(data: data) {
                return img
            }
        }
        let raw = rawString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            return generateQrImage(from: raw)
        }
        if !cleanUrl.isEmpty && !cleanUrl.lowercased().hasPrefix("data:") && !cleanUrl.lowercased().hasPrefix("<svg") {
            return generateQrImage(from: cleanUrl)
        }
        return nil
    }

    private func generateQrImage(from string: String) -> UIImage? {
        guard let data = string.data(using: .utf8) else { return nil }
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func toggleAiSalesCloser(enabled: Bool) async {
        let previous = aiCloserEnabled
        aiCloserEnabled = enabled
        isTogglingAiCloser = true
        defer { isTogglingAiCloser = false }

        do {
            let res = try await StaffAPIClient.shared.post("staff/profile", body: [
                "user_id": session.userId,
                "ai_closer_enabled": enabled,
                "ai_sales_closer": enabled
            ])
            let root = res.dict("data") ?? res
            let serverVal = root.bool("ai_closer_enabled", fallback: enabled)
            aiCloserEnabled = serverVal
            showStatusToast(serverVal ? "24/7 AI Sales Closer enabled!" : "AI Sales Closer switched to manual mode.")
        } catch {
            aiCloserEnabled = previous
            errorBanner = (error as? StaffApiError)?.message ?? "Could not update AI Sales Closer right now. Please check connection."
        }
    }

    private func loadAssignedLeads() async {
        var rawItems: [[String: Any]] = []
        var seenIds = Set<Int>()

        if let res = try? await StaffAPIClient.shared.get("v1/campaigns/assigned-leads") {
            let root = res.dict("data") ?? res
            if let mat = root.dict("matrix") {
                matrixSummary = mat
                for (_, val) in mat {
                    if let bucketArr = val as? [[String: Any]] {
                        for item in bucketArr {
                            let lid = item.int("id", fallback: item.int("lead_id"))
                            if lid == 0 || !seenIds.contains(lid) {
                                if lid > 0 { seenIds.insert(lid) }
                                rawItems.append(item)
                            }
                        }
                    }
                }
            } else {
                let matList = root.dictArray("matrix")
                for item in matList {
                    let lid = item.int("id", fallback: item.int("lead_id"))
                    if lid == 0 || !seenIds.contains(lid) {
                        if lid > 0 { seenIds.insert(lid) }
                        rawItems.append(item)
                    }
                }
            }

            let directLeads = root.dictArray("leads").isEmpty ? res.dictArray("leads") : root.dictArray("leads")
            for item in directLeads {
                let lid = item.int("id", fallback: item.int("lead_id"))
                if lid == 0 || !seenIds.contains(lid) {
                    if lid > 0 { seenIds.insert(lid) }
                    rawItems.append(item)
                }
            }

            if root["ai_closer_enabled"] != nil || root["ai_sales_closer"] != nil {
                aiCloserEnabled = root.bool("ai_closer_enabled", fallback: root.bool("ai_sales_closer", fallback: true))
            }
        }

        if rawItems.isEmpty, let fallbackRes = try? await StaffAPIClient.shared.get("staff/crm/leads") {
            let root = fallbackRes.dict("data") ?? fallbackRes
            rawItems = root.dictArray("leads").isEmpty ? fallbackRes.dictArray("data") : root.dictArray("leads")
        }

        if let profRes = try? await StaffAPIClient.shared.get("staff/profile", query: ["user_id": "\(session.userId)"]) {
            let p = profRes.dict("data") ?? profRes.dict("staff") ?? profRes
            if p["ai_closer_enabled"] != nil || p["ai_sales_closer"] != nil {
                aiCloserEnabled = p.bool("ai_closer_enabled", fallback: p.bool("ai_sales_closer", fallback: aiCloserEnabled))
            }
        }

        leads = rawItems.enumerated().compactMap { idx, dict in
            StaffCrmLeadItem.parse(dict, indexFallback: idx + 1)
        }
    }

    private func resolveSafeLeadConversation(_ lead: StaffCrmLeadItem) async -> StaffChatConversationItem? {
        if lead.conversationId > 0 || !lead.conversationUuid.isEmpty {
            return StaffChatConversationItem(
                id: lead.conversationId > 0 ? "conv_\(lead.conversationId)" : "uuid_\(lead.conversationUuid)",
                conversationId: lead.conversationId,
                uuid: lead.conversationUuid.isEmpty ? "\(lead.conversationId)" : lead.conversationUuid,
                title: "\(lead.displayName) (\(lead.blindCode))",
                subtitle: lead.serviceInterest,
                avatar: "",
                time: "Now",
                unread: 0,
                isGroup: false,
                isBroadcast: false,
                isOnline: false,
                peerPhone: lead.maskedPhone,
                peerRole: "customer",
                bookingId: 0,
                isPinned: false,
                isMuted: false,
                customTag: lead.channel,
                peerUserId: lead.userId
            )
        }

        var openBody: [String: Any] = [
            "lead_id": lead.id,
            "blind_code": lead.blindCode
        ]
        if lead.campaignId > 0 { openBody["campaign_id"] = lead.campaignId }
        if lead.userId > 0 { openBody["user_id"] = lead.userId }

        if let res = try? await StaffAPIClient.shared.post("messenger/open-lead", body: openBody) {
            let d = res.dict("conversation") ?? res.dict("data") ?? res
            let cid = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
            let uuid = d.string("uuid", fallback: d.string("conversation_uuid"))
            if cid > 0 || !uuid.isEmpty {
                return StaffChatConversationItem(
                    id: cid > 0 ? "conv_\(cid)" : "uuid_\(uuid)",
                    conversationId: cid,
                    uuid: uuid.isEmpty ? "\(cid)" : uuid,
                    title: "\(lead.displayName) (\(lead.blindCode))",
                    subtitle: lead.serviceInterest,
                    avatar: d.string("avatar"),
                    time: "Now",
                    unread: 0,
                    isGroup: false,
                    isBroadcast: false,
                    isOnline: d.bool("is_online"),
                    peerPhone: lead.maskedPhone,
                    peerRole: "customer",
                    bookingId: 0,
                    isPinned: false,
                    isMuted: false,
                    customTag: lead.channel,
                    peerUserId: lead.userId
                )
            }
        }

        if lead.userId > 0 {
            return await StaffChatResolution.openDirectChat(
                targetUserId: lead.userId,
                fallbackTitle: "\(lead.displayName) (\(lead.blindCode))",
                fallbackPhone: lead.maskedPhone,
                role: "customer"
            )
        }

        if let res = try? await StaffAPIClient.shared.post("v1/chat/conversations", body: openBody) {
            let d = res.dict("conversation") ?? res.dict("data") ?? res
            let cid = d.int("id") > 0 ? d.int("id") : d.int("conversation_id")
            let uuid = d.string("uuid", fallback: cid > 0 ? "\(cid)" : "")
            if cid > 0 || !uuid.isEmpty {
                return StaffChatConversationItem(
                    id: cid > 0 ? "conv_\(cid)" : "uuid_\(uuid)",
                    conversationId: cid,
                    uuid: uuid,
                    title: "\(lead.displayName) (\(lead.blindCode))",
                    subtitle: lead.serviceInterest,
                    avatar: "",
                    time: "Now",
                    unread: 0,
                    isGroup: false,
                    isBroadcast: false,
                    isOnline: false,
                    peerPhone: lead.maskedPhone,
                    peerRole: "customer",
                    bookingId: 0,
                    isPinned: false,
                    isMuted: false,
                    customTag: lead.channel,
                    peerUserId: lead.userId
                )
            }
        }
        return nil
    }

    private func openSafeLeadThread(_ lead: StaffCrmLeadItem) async {
        if let conv = await resolveSafeLeadConversation(lead) {
            activeChatConversation = conv
        } else {
            errorBanner = "Unable to open Messenger bridge for \(lead.blindCode) right now."
        }
    }

    private func sendSafeMessengerReply(lead: StaffCrmLeadItem) async {
        let text = quickReplyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        isSendingReply = true
        defer { isSendingReply = false }

        guard let conv = await resolveSafeLeadConversation(lead) else {
            errorBanner = "Could not connect encrypted Messenger channel for \(lead.blindCode)."
            return
        }

        let payload: [String: Any] = [
            "message": text,
            "body": text,
            "type": "text",
            "lead_id": lead.id
        ]

        var delivered = false
        if conv.conversationId > 0 {
            if let _ = try? await StaffAPIClient.shared.post("v1/chat/conversations/\(conv.conversationId)/messages", body: payload) {
                delivered = true
            }
        }
        if !delivered && !conv.uuid.isEmpty {
            if let _ = try? await StaffAPIClient.shared.post("messenger/conversations/\(conv.uuid)/messages", body: payload) {
                delivered = true
            }
        }

        if delivered {
            replyingLead = nil
            quickReplyText = ""
            showStatusToast("Encrypted reply delivered to \(lead.blindCode)!")
        } else {
            errorBanner = "Failed to deliver message. Please try opening the chat thread."
        }
    }
}

// MARK: - Inline Zero-Leak Blind-Proxy Reply Sheet

private struct StaffCrmBlindReplySheet: View {
    @Environment(\.dismiss) private var dismiss
    let thread: StaffCrmBlindThread
    let officialBookingUrl: String
    let onSent: (StaffCrmBlindThread) -> Void

    @State private var replyText: String = ""
    @State private var includeBookingLink: Bool = false
    @State private var isSending: Bool = false
    @State private var errorText: String?

    private let quickTemplates: [String] = [
        "Hello! I am available for your requested slot with a 100% sealed sterile hygiene kit.",
        "I can arrive at your preferred time. Shall I confirm your appointment?",
        "Thank you for your inquiry! Let me know your preferred time window today."
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                        .foregroundStyle(StaffTheme.emerald)
                    Text("Blind-Proxy Relay Active: Customer & Bridge numbers stay hidden.")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(StaffTheme.emerald)
                    Spacer()
                }
                .padding(10)
                .background(StaffTheme.emerald.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                ScrollView {
                    LazyVStack(spacing: 8) {
                        if thread.messages.isEmpty {
                            Text("Send a secure Blind-Proxy reply below. Client contact details remain protected.")
                                .font(.caption)
                                .foregroundStyle(StaffTheme.textMuted)
                                .padding(.vertical, 32)
                        } else {
                            ForEach(thread.messages) { msg in
                                HStack {
                                    if msg.isStaff { Spacer(minLength: 40) }
                                    VStack(alignment: msg.isStaff ? .trailing : .leading, spacing: 3) {
                                        Text(msg.body)
                                            .font(.caption)
                                            .foregroundStyle(msg.isStaff ? .white : StaffTheme.ink)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(msg.isStaff ? StaffTheme.rose : StaffTheme.surfaceElevated)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                        Text("\(msg.senderLabel) • \(msg.timestamp)")
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(StaffTheme.textMuted)
                                    }
                                    if !msg.isStaff { Spacer(minLength: 40) }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }

                if let err = errorText {
                    Text(err)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(StaffPalette.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Button {
                            includeBookingLink.toggle()
                        } label: {
                            Label(includeBookingLink ? "Booking Link Attached" : "+ Official Booking Link", systemImage: "link")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(includeBookingLink ? .black : StaffPalette.navBlue)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(includeBookingLink ? StaffTheme.emerald : StaffTheme.surfaceElevated)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        ForEach(quickTemplates, id: \.self) { tpl in
                            Button {
                                replyText = tpl
                            } label: {
                                Text(tpl)
                                    .font(.caption2)
                                    .foregroundStyle(StaffTheme.ink)
                                    .lineLimit(1)
                                    .frame(maxWidth: 200)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(StaffTheme.surfaceElevated)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                HStack(spacing: 8) {
                    TextField("Reply via Lipslay Blind-Proxy...", text: $replyText, axis: .vertical)
                        .lineLimit(1...3)
                        .padding(10)
                        .background(StaffTheme.surface)
                        .foregroundStyle(StaffTheme.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Button {
                        Task { await sendReply() }
                    } label: {
                        if isSending {
                            ProgressView().tint(.white)
                                .frame(width: 42, height: 42)
                                .background(StaffTheme.rose)
                                .clipShape(Circle())
                        } else {
                            Image(systemName: "paperplane.fill")
                                .foregroundStyle(.white)
                                .frame(width: 42, height: 42)
                                .background(StaffTheme.rose)
                                .clipShape(Circle())
                        }
                    }
                    .disabled(isSending)
                }
            }
            .padding(16)
            .background(StaffTheme.background.ignoresSafeArea())
            .navigationTitle(thread.clientLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func sendReply() async {
        errorText = nil
        let clean = replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && includeBookingLink
            ? "Here is my official Lipslay booking link to confirm your preferred slot:"
            : replyText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !clean.isEmpty else { return }
        if let violation = StaffContentSafetyFilter.validatePublicText(clean) {
            errorText = violation
            return
        }

        isSending = true
        defer { isSending = false }

        var sent = false
        let msgBody = includeBookingLink
            ? "\(clean)\nOfficial Booking Link: \(officialBookingUrl.isEmpty ? "https://lipslay.ae" : officialBookingUrl)"
            : clean
        var renderedBody = includeBookingLink ? "\(clean)\n[Official Lipslay Booking Link Included]" : clean

        if let res = try? await StaffAPIClient.shared.post("v1/blind-proxy/send", body: [
            "lead_id": thread.leadId,
            "masked_client_id": thread.maskedClientId,
            "message": msgBody,
            "reply_text": msgBody,
            "include_booking_link": includeBookingLink,
            "expert_name": StaffSessionStore.shared.name.isEmpty ? "Specialist" : StaffSessionStore.shared.name
        ]) {
            sent = true
            let srvMsg = res.string("rendered_message", fallback: res.dict("data")?.string("rendered_message") ?? "")
            renderedBody = srvMsg.isEmpty ? msgBody : srvMsg
        }

        if sent {
            let newMsg = StaffCrmBlindMessage(
                id: "local_\(Int(Date().timeIntervalSince1970))",
                body: renderedBody,
                senderLabel: StaffSessionStore.shared.name.isEmpty ? "Specialist" : StaffSessionStore.shared.name,
                isStaff: true,
                timestamp: "Just now"
            )
            let updated = StaffCrmBlindThread(
                leadId: thread.leadId,
                maskedClientId: thread.maskedClientId,
                clientLabel: thread.clientLabel,
                city: thread.city,
                serviceSummary: thread.serviceSummary,
                stage: thread.stage,
                lastSnippet: renderedBody,
                updatedTime: "Just now",
                unreadCount: 0,
                messages: thread.messages + [newMsg]
            )
            replyText = ""
            includeBookingLink = false
            onSent(updated)
        } else {
            errorText = "Could not deliver reply. Please try again."
        }
    }
}
