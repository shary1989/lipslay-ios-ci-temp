import SwiftUI
import UIKit

struct StaffCareerCvStudioView: View {
    @State private var profile: [String: Any] = [:]
    @State private var plans: [[String: Any]] = []
    @State private var loyaltyLabel: String = ""
    @State private var loyaltyPct: Int = 0
    @State private var isLoading = true
    @State private var loadError: String?

    private var bio: String {
        let raw = profile.string("about", fallback: profile.string("bio", fallback: profile.string("summary")))
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var designation: String {
        let raw = profile.string("designation", fallback: profile.string("sub_title", fallback: profile.string("specialty", fallback: profile.string("title"))))
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var storefrontURL: URL? {
        firstValidURL(in: ["public_url", "public_profile_url", "storefront_url"])
    }

    private var atsURL: URL? {
        firstValidURL(in: ["ats_pdf_url", "ats_resume_url", "resume_pdf_url"])
    }

    private var posterURL: URL? {
        firstValidURL(in: ["social_poster_url", "poster_url", "share_poster_url"])
    }

    private func firstValidURL(in keys: [String]) -> URL? {
        for key in keys {
            let raw = profile.string(key).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty,
               let url = URL(string: raw),
               let scheme = url.scheme?.lowercased(),
               scheme == "https" || scheme == "http" {
                return url
            }
        }
        return nil
    }

    var body: some View {
        ZStack {
            StaffTheme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Career & CV Studio")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .foregroundStyle(StaffTheme.gold)

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(StaffTheme.gold)
                            Text("Loading your studio…")
                                .font(.footnote)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    } else if let loadError {
                        panel {
                            Text(loadError)
                                .font(.footnote)
                                .foregroundStyle(StaffTheme.textMuted)
                            Button("Retry") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                                .tint(StaffTheme.emerald)
                        }
                    } else {
                        readinessSection
                        exportSection
                        plansSection
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await load() }
        }
        .navigationTitle("Career & CV Studio")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var readinessSection: some View {
        panel {
            Text("Profile readiness")
                .font(.headline)
                .foregroundStyle(StaffTheme.gold)
            readinessRow(
                title: "Bio",
                value: bio.isEmpty ? nil : bio,
                hint: "Add a professional bio so coordinators can review your background."
            )
            readinessRow(
                title: "Designation",
                value: designation.isEmpty ? nil : designation,
                hint: "Set your specialist designation to appear in published recruitment plans."
            )
            if !loyaltyLabel.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(loyaltyLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StaffTheme.emerald)
                    ProgressView(value: Double(max(0, min(100, loyaltyPct))), total: 100.0)
                        .tint(StaffTheme.emerald)
                }
                .padding(.top, 4)
            }
        }
    }

    private func readinessRow(title: String, value: String?, hint: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: value == nil ? "circle.dashed" : "checkmark.seal.fill")
                .foregroundStyle(value == nil ? StaffTheme.textMuted : StaffTheme.emerald)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StaffTheme.gold)
                if let value {
                    Text(value)
                        .font(.footnote)
                        .foregroundStyle(StaffTheme.ink)
                } else {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(StaffTheme.textMuted)
                }
            }
        }
    }

    private var exportSection: some View {
        panel {
            Text("Export & share")
                .font(.headline)
                .foregroundStyle(StaffTheme.gold)
            exportRow(title: "Public Storefront Card", systemImage: "person.crop.rectangle.fill", url: storefrontURL, usesSystemBrowser: true)
            exportRow(title: "ATS PDF preview", systemImage: "doc.richtext", url: atsURL, usesSystemBrowser: false)
            exportRow(title: "Social poster preview", systemImage: "photo.on.rectangle.angled", url: posterURL, usesSystemBrowser: true)
        }
    }

    private func exportRow(title: String, systemImage: String, url: URL?, usesSystemBrowser: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(StaffTheme.emerald)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(StaffTheme.ink)
            Spacer()
            if let url {
                if usesSystemBrowser {
                    Button { UIApplication.shared.open(url) } label: { openLabel }
                } else {
                    Link(destination: url) { openLabel }
                }
            } else {
                Text("Not generated")
                    .font(.caption)
                    .foregroundStyle(StaffTheme.textMuted)
            }
        }
    }

    private var openLabel: some View {
        Label("Open", systemImage: "arrow.up.right.square")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(StaffTheme.gold, in: Capsule())
    }

    private var plansSection: some View {
        panel {
            Text("Published recruitment plans")
                .font(.headline)
                .foregroundStyle(StaffTheme.gold)
            if plans.isEmpty {
                Text("No recruitment plans are published for your designation yet.")
                    .font(.footnote)
                    .foregroundStyle(StaffTheme.textMuted)
            } else {
                ForEach(Array(plans.enumerated()), id: \.offset) { _, plan in
                    planRow(plan)
                }
            }
        }
    }

    private func planRow(_ plan: [String: Any]) -> some View {
        let title = plan.string("title", fallback: plan.string("name", fallback: plan.string("role")))
        let badge = plan.string("badge")
        let track = plan.string("track")
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
        let priceAed = plan.double("price_aed", fallback: -1)
        let meta = [track, badge].filter { !$0.isEmpty }
        let applyRaw = plan.string("apply_url", fallback: plan.string("apply_link", fallback: plan.string("url")))
        let applyURL = (!applyRaw.isEmpty ? URL(string: applyRaw) : nil)

        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StaffTheme.ink)
                if !meta.isEmpty {
                    Text(meta.joined(separator: " • "))
                        .font(.caption)
                        .foregroundStyle(StaffTheme.textMuted)
                }
            }
            Spacer()
            if let applyURL {
                Link(destination: applyURL) { openLabel }
            } else if priceAed >= 0 {
                Text(priceAed == 0 ? "Free" : "AED \(Int(priceAed))")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(StaffTheme.gold, in: Capsule())
            }
        }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(StaffTheme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(StaffTheme.gold.opacity(0.22), lineWidth: 1)
            )
    }

    @MainActor
    private func load() async {
        isLoading = true
        loadError = nil
        do {
            async let profileReq = StaffAPIClient.shared.get("staff/profile")
            async let plansReq = StaffAPIClient.shared.get("v1/recruitment/plans")
            let (profileDict, plansDict) = try await (profileReq, plansReq)

            profile = profileDict.dict("data") ?? profileDict
            let plansRoot = plansDict.dict("data") ?? plansDict

            var collected: [[String: Any]] = []
            for key in ["job_seeker", "employer", "recruitment_agency", "plans"] {
                collected.append(contentsOf: plansRoot.dictArray(key))
            }
            plans = collected.filter {
                !$0.string("title", fallback: $0.string("name", fallback: $0.string("role"))).isEmpty
            }

            if let loyalty = plansRoot.dict("free_loyalty_unlock_progress") {
                loyaltyLabel = loyalty.string("label")
                loyaltyPct = loyalty.int("progress_pct")
            } else {
                loyaltyLabel = ""
                loyaltyPct = 0
            }
        } catch {
            loadError = "Could not load your career studio. \((error as? StaffApiError)?.message ?? error.localizedDescription)"
        }
        isLoading = false
    }
}

private struct StaffOnboardingStep: Identifiable {
    let id: String
    let title: String
    let detail: String
    let isComplete: Bool
}

struct StaffOnboardingWizardView: View {
    @State private var steps: [StaffOnboardingStep] = []
    @State private var isLoading = true
    @State private var loadError: String?

    private var completedCount: Int { steps.filter(\.isComplete).count }

    var body: some View {
        ZStack {
            StaffTheme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Specialist activation")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                    Text("Three steps confirm your account, profile and documents before scheduling opens.")
                        .font(.footnote)
                        .foregroundStyle(StaffTheme.textMuted)

                    if isLoading {
                        HStack(spacing: 10) {
                            ProgressView().tint(StaffTheme.gold)
                            Text("Loading activation checklist…")
                                .font(.footnote)
                                .foregroundStyle(StaffTheme.textMuted)
                        }
                    } else if let loadError {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(loadError)
                                .font(.footnote)
                                .foregroundStyle(StaffTheme.textMuted)
                            Button("Retry") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                                .tint(StaffTheme.emerald)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(StaffTheme.surface)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else {
                        progressPanel
                        ForEach(Array(steps.enumerated()), id: \.element.id) { item in
                            stepRow(index: item.offset, step: item.element)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .refreshable { await load() }
        }
        .navigationTitle("Specialist Activation")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(completedCount) of \(steps.count) steps complete")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(StaffTheme.gold)
            ProgressView(value: Double(completedCount), total: Double(max(steps.count, 1)))
                .tint(StaffTheme.emerald)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(StaffTheme.border, lineWidth: 1)
        )
    }

    private func stepRow(index: Int, step: StaffOnboardingStep) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle()
                    .fill(step.isComplete ? StaffTheme.emerald.opacity(0.2) : StaffTheme.surfaceElevated)
                    .frame(width: 32, height: 32)
                if step.isComplete {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.emerald)
                } else {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StaffTheme.gold)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(StaffTheme.ink)
                Text(step.detail)
                    .font(.footnote)
                    .foregroundStyle(StaffTheme.textMuted)
            }
            Spacer()
            Text(step.isComplete ? "Complete" : "Action needed")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(step.isComplete ? StaffTheme.emerald : StaffTheme.gold)
                .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(StaffTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(StaffTheme.gold.opacity(0.22), lineWidth: 1)
        )
    }

    @MainActor
    private func load() async {
        isLoading = true
        loadError = nil
        do {
            async let profileReq = StaffAPIClient.shared.get("staff/profile")
            async let statusReq = StaffAPIClient.shared.get("staff/storefront-status")
            async let legalReq = StaffAPIClient.shared.get("staff/legal-policy/status")
            let (profileDict, statusDict, legalDict) = try await (profileReq, statusReq, legalReq)

            let profileRoot = profileDict.dict("data") ?? profileDict
            let statusRoot = statusDict.dict("data") ?? statusDict
            let legalRoot = legalDict.dict("data") ?? legalDict

            let emailVerified = profileRoot.bool("email_verified")
            let needsPersonalEmail = profileRoot.bool("needs_personal_email")
            let email = profileRoot.string("email").trimmingCharacters(in: .whitespacesAndNewlines)
            let phone = profileRoot.string("phone").trimmingCharacters(in: .whitespacesAndNewlines)
            let accountComplete = emailVerified || (!email.isEmpty && !needsPersonalEmail) || !phone.isEmpty

            let designation = profileRoot.string("designation", fallback: profileRoot.string("sub_title"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let about = profileRoot.string("about").trimmingCharacters(in: .whitespacesAndNewlines)
            let hasZones = !(profileRoot["staffZones"] as? [Any] ?? []).isEmpty || statusRoot.bool("has_zones")
            let hasServices = !(profileRoot["service_ids"] as? [Any] ?? []).isEmpty || statusRoot.bool("has_services")
            let profileComplete = statusRoot.bool("has_profile", fallback: !designation.isEmpty && !about.isEmpty) && (hasZones || hasServices)

            let kycDict = profileRoot.dict("kyc")
            let hasKycPaths = !(kycDict?.string("emirates_id_path") ?? "").isEmpty
                || !(kycDict?.string("license_path") ?? "").isEmpty
                || !(kycDict?.string("owner_id_path") ?? "").isEmpty
                || !profileRoot.string("freelancer_kyc_path").isEmpty
                || !(profileRoot.dict("document")?.isEmpty ?? true)
            let legalAccepted = legalRoot.bool("accepted", fallback: StaffLegalPolicyStore.hasAcceptedLocally())
            let documentsComplete = (statusRoot.bool("has_kyc") || hasKycPaths) && legalAccepted

            steps = [
                StaffOnboardingStep(
                    id: "account",
                    title: "Practitioner account",
                    detail: "Email address and practitioner credentials confirmed with the roster desk.",
                    isComplete: accountComplete
                ),
                StaffOnboardingStep(
                    id: "profile",
                    title: "Specialist profile",
                    detail: "Bio, designation and service areas published to the specialist directory.",
                    isComplete: profileComplete
                ),
                StaffOnboardingStep(
                    id: "documents",
                    title: "Documents & consent",
                    detail: "Credentials uploaded and data-processing consent recorded for scheduling.",
                    isComplete: documentsComplete
                )
            ]
        } catch {
            loadError = "Could not load your activation checklist. \((error as? StaffApiError)?.message ?? error.localizedDescription)"
        }
        isLoading = false
    }
}
