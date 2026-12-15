import SwiftUI
import Foundation

// MARK: - Messenger Slide-Over Profile Sheet & Report Account Dialog
// Parity with `UserProfileSlideSheet.kt` & `ReportUserDialog.kt` (LOCK-140 Privacy Safe)

struct UserProfileSlideSheetView: View {
    let userId: Int
    var fallbackName: String = "Contact"
    var fallbackAvatar: String = ""

    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""
    @State private var avatar: String = ""
    @State private var bio: String = ""
    @State private var designationTitle: String = ""
    @State private var isVip: Bool = false
    @State private var isPrivate: Bool = false
    @State private var rating: String = ""
    @State private var reviewCount: Int = 0
    @State private var staffSlug: String = ""
    @State private var services: [LipslayJSON] = []
    @State private var showReportSheet = false
    @State private var statusBanner: String?
    @State private var isErrorBanner = false

    private let api = AppEnvironment.shared.api

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    LipslayAsyncImage(path: avatar.isEmpty ? fallbackAvatar : avatar)
                        .frame(width: 84, height: 84)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(LipslayPalette.luxeGold, lineWidth: 2))

                    VStack(spacing: 4) {
                        HStack(spacing: 6) {
                            Text(name.isEmpty ? fallbackName : name)
                                .font(.headlineSmall)
                                .foregroundStyle(LipslayPalette.ink)
                            if isVip {
                                Image(systemName: "crown.fill")
                                    .foregroundStyle(LipslayPalette.luxeGold)
                            }
                            if !designationTitle.isEmpty {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(LipslayPalette.navBlue)
                            }
                        }

                        if !designationTitle.isEmpty {
                            Text(designationTitle)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(LipslayPalette.coral)
                        }

                        if !rating.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "star.fill").foregroundStyle(LipslayPalette.starGold)
                                Text("\(rating) (\(reviewCount) reviews)")
                            }
                            .font(.caption)
                            .foregroundStyle(LipslayPalette.mute)
                        }
                    }

                    if isPrivate {
                        HStack(spacing: 10) {
                            Image(systemName: "lock.shield.fill")
                                .foregroundStyle(LipslayPalette.mute)
                            Text("This account has Private Profile protection enabled.")
                                .font(.caption)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    } else if !bio.isEmpty {
                        Text(bio)
                            .font(.bodySmall)
                            .foregroundStyle(LipslayPalette.body)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }

                    if let msg = statusBanner {
                        Text(msg)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isErrorBanner ? LipslayPalette.danger : LipslayPalette.emerald)
                    }

                    HStack(spacing: 10) {
                        NavigationLink {
                            UserSocialProfileView(userId: userId, initialName: name.isEmpty ? fallbackName : name)
                        } label: {
                            Label("Social Profile", systemImage: "person.crop.square.fill")
                                .font(.labelLarge)
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                                .background(LipslayGradients.coralCta)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        if userId > 0 {
                            Button {
                                Task {
                                    if let openRes = try? await api.post("/messenger/open-user", ["user_id": userId]) {
                                        let conv = openRes.json("conversation").object != nil ? openRes.json("conversation") : openRes
                                        let cuuid = conv.string("uuid").isEmpty ? conv.string("id") : conv.string("uuid")
                                        if !cuuid.isEmpty {
                                            await MainActor.run {
                                                dismiss()
                                                CallCenter.shared.startOutgoingCall(
                                                    chatUuid: cuuid,
                                                    peerName: name.isEmpty ? fallbackName : name,
                                                    peerAvatar: avatar,
                                                    video: false
                                                )
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "phone.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 42, height: 42)
                                    .background(LipslayPalette.emerald)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                Task {
                                    if let openRes = try? await api.post("/messenger/open-user", ["user_id": userId]) {
                                        let conv = openRes.json("conversation").object != nil ? openRes.json("conversation") : openRes
                                        let cuuid = conv.string("uuid").isEmpty ? conv.string("id") : conv.string("uuid")
                                        if !cuuid.isEmpty {
                                            await MainActor.run {
                                                dismiss()
                                                CallCenter.shared.startOutgoingCall(
                                                    chatUuid: cuuid,
                                                    peerName: name.isEmpty ? fallbackName : name,
                                                    peerAvatar: avatar,
                                                    video: true
                                                )
                                            }
                                        }
                                    }
                                }
                            } label: {
                                Image(systemName: "video.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 42, height: 42)
                                    .background(LipslayPalette.navBlue)
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                        }

                        if !staffSlug.isEmpty {
                            NavigationLink {
                                ExpertProfileView(
                                    expertSummary: LipslayJSON([
                                        "id": userId,
                                        "user_id": userId,
                                        "name": name.isEmpty ? fallbackName : name,
                                        "slug": staffSlug,
                                        "avatar": avatar
                                    ])
                                )
                            } label: {
                                Label("Book Appointment", systemImage: "calendar.badge.plus")
                                    .font(.labelLarge)
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 42)
                                    .background(LipslayPalette.navBlue)
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !services.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Featured Services")
                                .font(.titleSmall)
                                .foregroundStyle(LipslayPalette.ink)
                            ForEach(Array(services.prefix(4).enumerated()), id: \.offset) { _, svc in
                                HStack {
                                    Text(svc.string("name", default: svc.string("title")))
                                        .font(.bodySmall.weight(.medium))
                                        .foregroundStyle(LipslayPalette.ink)
                                    Spacer()
                                    Text("AED \(Int(svc.double("price", default: 99)))")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.coral)
                                }
                                .padding(10)
                                .background(LipslayPalette.pageBg)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md))
                    }
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Profile Overview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            showReportSheet = true
                        } label: {
                            Label("Report Account", systemImage: "flag.fill")
                        }
                        Button(role: .destructive) {
                            Task {
                                do {
                                    _ = try await api.post("/messenger/senders/\(userId)/block", [:])
                                    isErrorBanner = false
                                    statusBanner = "User has been blocked."
                                } catch {
                                    isErrorBanner = true
                                    statusBanner = (error as? ApiError)?.message ?? error.localizedDescription
                                }
                            }
                        } label: {
                            Label("Block Contact", systemImage: "hand.raised.fill")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showReportSheet) {
                ReportUserSheetView(reportedUserId: userId, reportedName: name.isEmpty ? fallbackName : name)
            }
            .task {
                guard userId > 0, let res = try? await api.get("/messenger/profile/\(userId)") else { return }
                let p = res.json("profile").object != nil ? res.json("profile") : res
                name = p.string("name", default: fallbackName)
                avatar = p.string("avatar", default: fallbackAvatar)
                bio = ApiClient.stripHTML(p.string("bio"))
                let badge = p.json("entity_badge")
                isVip = badge.bool("is_vip")
                designationTitle = badge.string("designation_title")
                isPrivate = p.bool("is_private") || p.string("profile_privacy").lowercased() == "private"
                let ratings = p.json("ratings")
                rating = ratings.string("rating")
                reviewCount = ratings.int("review_count")
                staffSlug = p.string("staff_slug")
                services = p.jsonArray("services")
            }
        }
    }
}

struct ReportUserSheetView: View {
    let reportedUserId: Int
    let reportedName: String

    @Environment(\.dismiss) private var dismiss
    @State private var selectedCategory = "spam"
    @State private var reasonNotes = ""
    @State private var isSubmitting = false
    @State private var submitted = false
    @State private var errorMessage: String?

    private let api = AppEnvironment.shared.api
    private let categories: [(id: String, label: String)] = [
        ("spam", "Spam or Unwanted Commercial Messages"),
        ("fake_badge", "Impersonation or Unverified Profession Claim"),
        ("harassment", "Harassment or Abusive Conduct"),
        ("fraud", "Off-Platform Payment or Scam Attempt"),
        ("other", "Other Safety Concern")
    ]

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if submitted {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(LipslayPalette.emerald)
                        Text("Report Submitted")
                            .font(.headlineSmall)
                        Text("Thank you. Our UAE Trust & Safety team reviews every report within 24 hours.")
                            .font(.bodySmall)
                            .foregroundStyle(LipslayPalette.mute)
                            .multilineTextAlignment(.center)
                        LipslayPrimaryButton(title: "Close") { dismiss() }
                    }
                    .padding(24)
                } else {
                    Text("Why are you reporting \(reportedName)?")
                        .font(.titleMedium)
                        .foregroundStyle(LipslayPalette.ink)

                    ForEach(categories, id: \.id) { cat in
                        Button {
                            selectedCategory = cat.id
                        } label: {
                            HStack {
                                Text(cat.label)
                                    .font(.bodySmall)
                                    .foregroundStyle(LipslayPalette.ink)
                                Spacer()
                                Image(systemName: selectedCategory == cat.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selectedCategory == cat.id ? LipslayPalette.coral : LipslayPalette.subtle)
                            }
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                        }
                        .buttonStyle(.plain)
                    }

                    TextField("Additional details (optional)…", text: $reasonNotes, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(12)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    Spacer()

                    if let err = errorMessage, !err.isEmpty {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(LipslayPalette.danger)
                    }

                    LipslayPrimaryButton(
                        title: "Submit Safety Report",
                        icon: "flag.fill",
                        busy: isSubmitting
                    ) {
                        Task {
                            isSubmitting = true
                            errorMessage = nil
                            defer { isSubmitting = false }
                            do {
                                _ = try await api.post("/user/report", [
                                    "reported_user_id": reportedUserId,
                                    "category": selectedCategory,
                                    "reason_notes": reasonNotes
                                ])
                                submitted = true
                            } catch {
                                errorMessage = (error as? ApiError)?.message ?? error.localizedDescription
                            }
                        }
                    }
                }
            }
            .padding(20)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Report Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
