import SwiftUI
import UIKit
import AuthenticationServices

@MainActor
final class StaffAuthViewModel: ObservableObject {
    @Published var isRegisterMode = false
    @Published var usernameOrEmail = ""
    @Published var password = ""
    @Published var fullName = ""
    @Published var phone = "+971 "
    @Published var partyType = "freelancer"
    @Published var emirate = "Dubai"
    @Published var companyName = ""
    @Published var tradeLicenseNo = ""
    @Published var categoriesInterest = "Hair, Nails & Bridal Glam"
    @Published var referralCodeInput = ""
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var infoMessage: String?

    private let api = StaffApiClient.shared
    private let session = StaffSessionStore.shared

    func signIn() async {
        let u = usernameOrEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !password.isEmpty else {
            errorMessage = "Please enter your email/username and password."
            return
        }
        isLoading = true
        errorMessage = nil
        infoMessage = nil
        do {
            let res = try await api.post("/login", [
                "username": u,
                "email": u,
                "password": password
            ])
            let token = res.string("access_token").isEmpty ? res.string("token") : res.string("access_token")
            let user = res.json("user")
            guard !token.isEmpty else {
                errorMessage = res.string("message", default: "Invalid credentials.")
                isLoading = false
                return
            }
            let primaryRole = user.string("role", default: res.string("role"))
            UserDefaults.standard.set(primaryRole, forKey: "staff_role")
            let refCode = user.string("referral_code", default: res.string("referral_code"))
            // LOCK-14: NEVER auto-post `/staff/register` for non-staff roles!
            // Receptionists (`aqsa1@lipslay.ae`, `Saman`, `Ayesha`, `Zainab`, `Nadia`), Coordinators,
            // and Agency Managers retain their exact assigned role without conversion.
            session.save(
                token: token,
                userId: user.int("id", default: res.int("user_id", default: 1)),
                name: user.string("name", default: u),
                email: user.string("email", default: u),
                phone: user.string("phone"),
                avatar: user.string("avatar_url", default: user.string("image")),
                referralCode: refCode
            )
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
        isLoading = false
    }

    func handleAppleSignInResult(_ result: Result<ASAuthorization, Error>) async {
        errorMessage = nil
        switch result {
        case .failure(let error):
            let nsErr = error as NSError
            if nsErr.domain == ASAuthorizationError.errorDomain,
               nsErr.code == ASAuthorizationError.canceled.rawValue {
                return
            }
            errorMessage = error.localizedDescription

        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential else {
                errorMessage = "Unable to read Apple ID credential."
                return
            }
            let identityToken = credential.identityToken.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let authCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            guard !identityToken.isEmpty else {
                errorMessage = "Apple identity token was missing. Please try again."
                return
            }

            let given = credential.fullName?.givenName ?? ""
            let family = credential.fullName?.familyName ?? ""
            let combinedName = "\(given) \(family)".trimmingCharacters(in: .whitespacesAndNewlines)
            let appleEmail = credential.email ?? ""

            isLoading = true
            defer { isLoading = false }

            var payload: [String: Any] = [
                "identity_token": identityToken,
                "id_token": identityToken,
                "authorization_code": authCode,
                "apple_id": credential.user,
                "app_type": "staff",
                "platform": "ios"
            ]
            if !combinedName.isEmpty { payload["name"] = combinedName }
            if !appleEmail.isEmpty { payload["email"] = appleEmail }

            do {
                let res: StaffJSON
                do {
                    res = try await api.post("/v1/auth/apple", payload)
                } catch {
                    res = try await api.post("/auth/apple", payload)
                }
                let dataNode = res.json("data").raw != nil ? res.json("data") : res
                let token = !dataNode.string("access_token").isEmpty
                    ? dataNode.string("access_token")
                    : (!dataNode.string("token").isEmpty ? dataNode.string("token") : res.string("token"))
                let user = dataNode.json("user").raw != nil ? dataNode.json("user") : res.json("user")

                guard !token.isEmpty else {
                    errorMessage = res.string("message", default: "Apple Sign-In could not issue an active session.")
                    return
                }
                let primaryRole = user.string("role", default: dataNode.string("role"))
                UserDefaults.standard.set(primaryRole, forKey: "staff_role")
                session.save(
                    token: token,
                    userId: user.int("id", default: dataNode.int("user_id", default: 1)),
                    name: user.string("name", default: combinedName.isEmpty ? "Lipslay Partner" : combinedName),
                    email: user.string("email", default: appleEmail),
                    phone: user.string("phone"),
                    avatar: user.string("avatar_url", default: user.string("image")),
                    referralCode: user.string("referral_code", default: dataNode.string("referral_code"))
                )
            } catch {
                errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
            }
        }
    }

    func registerSpecialist() async {
        let n = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = usernameOrEmail.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !e.isEmpty, !password.isEmpty else {
            errorMessage = "Please complete your name, email, and password."
            return
        }
        if !StaffBeautyCatalog.isBeautyOnly(categoriesInterest) {
            errorMessage = "Lipslay Staff & Partner exclusively onboards Salon, Beauty, Spa, Bridal, Nails, Lashes, Skincare & Grooming specialists."
            return
        }
        isLoading = true
        errorMessage = nil
        infoMessage = nil
        do {
            var payload: [String: Any] = [
                "name": n,
                "email": e,
                "username": e,
                "password": password,
                "phone": phone,
                "party": partyType,
                "emirate": emirate,
                "city": emirate,
                "company_name": companyName,
                "trade_license_no": tradeLicenseNo,
                "categories_interest": categoriesInterest
            ]
            let cleanRef = referralCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanRef.isEmpty {
                payload["referral_code"] = cleanRef
            }
            let res = try await api.post("/staff/register", payload)
            let token = res.string("access_token").isEmpty ? res.string("token") : res.string("access_token")
            let user = res.json("user")
            if !token.isEmpty {
                let refCode = user.string("referral_code", default: res.string("referral_code"))
                session.save(
                    token: token,
                    userId: user.int("id", default: 1),
                    name: user.string("name", default: n),
                    email: e,
                    phone: phone,
                    referralCode: refCode
                )
            } else {
                errorMessage = res.string("message", default: "Application submitted! Please sign in once approved.")
                isRegisterMode = false
            }
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
        isLoading = false
    }
}

struct StaffLoginView: View {
    @Environment(\.colorScheme) private var colorScheme
    @StateObject private var vm = StaffAuthViewModel()
    @State private var showForgotPasswordSheet = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 10) {
                    Circle()
                        .fill(StaffPalette.coral)
                        .frame(width: 68, height: 68)
                        .overlay(
                            Image(systemName: "sparkles")
                                .font(.title)
                                .foregroundStyle(.white)
                        )
                        .shadow(color: StaffPalette.coral.opacity(0.35), radius: 12, y: 5)

                    Text("Lipslay Staff & Partner")
                        .font(.title.weight(.heavy))
                        .foregroundStyle(StaffPalette.ink)

                    Text("7 UAE Emirates Luxury Salon, Beauty & Spa Specialist Console")
                        .font(.caption)
                        .foregroundStyle(StaffPalette.mute)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 32)

                Picker("Mode", selection: $vm.isRegisterMode) {
                    Text("Specialist Sign In").tag(false)
                    Text("Join as Partner").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)

                VStack(alignment: .leading, spacing: 14) {
                    if vm.isRegisterMode {
                        TextField("Full Name / Specialist Name", text: $vm.fullName)
                            .padding(14)
                            .background(StaffPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        TextField("UAE Mobile (+971 50 ...)", text: $vm.phone)
                            .keyboardType(.phonePad)
                            .padding(14)
                            .background(StaffPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        HStack {
                            Text("Primary UAE Emirate")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffPalette.mute)
                            Spacer()
                            Picker("Emirate", selection: $vm.emirate) {
                                ForEach(StaffConfig.uaeEmirates, id: \.self) { em in
                                    Text(em).tag(em)
                                }
                            }
                            .tint(StaffPalette.gold)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(StaffPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                        Picker("Partner Type", selection: $vm.partyType) {
                            Text("Independent Freelancer").tag("freelancer")
                            Text("Salon / Agency Partner").tag("company")
                        }
                        .pickerStyle(.segmented)

                        if vm.partyType == "company" {
                            TextField("Salon / Company Name", text: $vm.companyName)
                                .padding(14)
                                .background(StaffPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                            TextField("UAE DED Trade License No.", text: $vm.tradeLicenseNo)
                                .padding(14)
                                .background(StaffPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        TextField("Specialties (e.g. Nails, Hair, Facial, Bridal, Men's Grooming)", text: $vm.categoriesInterest)
                            .padding(14)
                            .background(StaffPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        TextField("Invite / Referral Code (optional)", text: $vm.referralCodeInput)
                            .textInputAutocapitalization(.characters)
                            .padding(14)
                            .background(StaffPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    TextField("Email or Username", text: $vm.usernameOrEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(14)
                        .background(StaffPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    SecureField("Password", text: $vm.password)
                        .padding(14)
                        .background(StaffPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    if !vm.isRegisterMode {
                        HStack {
                            Spacer()
                            Button("Forgot Password?") {
                                showForgotPasswordSheet = true
                            }
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StaffPalette.coral)
                        }
                    }

                    if let info = vm.infoMessage {
                        Text(info)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.emerald)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffPalette.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let err = vm.errorMessage {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.danger)
                    }

                    StaffPrimaryButton(
                        title: vm.isRegisterMode ? "Create Specialist Account" : "Sign In to Pro Hub",
                        icon: "arrow.right.circle.fill",
                        busy: vm.isLoading
                    ) {
                        Task {
                            if vm.isRegisterMode {
                                await vm.registerSpecialist()
                            } else {
                                await vm.signIn()
                            }
                        }
                    }

                    SignInWithAppleButton(.signIn) { request in
                        request.requestedScopes = [.fullName, .email]
                    } onCompletion: { result in
                        Task {
                            await vm.handleAppleSignInResult(result)
                        }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Button {
                        vm.isRegisterMode.toggle()
                        vm.errorMessage = nil
                        vm.infoMessage = nil
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "person.badge.plus")
                            Text(vm.isRegisterMode ? "Already registered? Specialist Sign In" : "Apply to Join as Lipslay Partner")
                                .fontWeight(.semibold)
                        }
                        .font(.subheadline)
                        .foregroundStyle(StaffPalette.ink)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(StaffPalette.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: 12)
                                .stroke(StaffPalette.border, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.horizontal, 20)

                HStack(spacing: 6) {
                    Image(systemName: "key.shield.fill")
                        .foregroundStyle(StaffPalette.gold)
                    Text("iOS Keychain Encrypted • Lipslay Staff v\(StaffConfig.versionName) (\(StaffConfig.versionCode))")
                }
                .font(.caption2)
                .foregroundStyle(StaffPalette.subtle)
                .padding(.top, 12)
            }
            .padding(.bottom, 32)
        }
        .background(StaffPalette.pageBg.ignoresSafeArea())
        .sheet(isPresented: $showForgotPasswordSheet) {
            StaffForgotPasswordSheet(initialIdentifier: vm.usernameOrEmail) { resolvedIdentifier in
                vm.usernameOrEmail = resolvedIdentifier
                vm.password = ""
                vm.errorMessage = nil
                vm.infoMessage = "Password updated. Please sign in."
            }
        }
    }
}

// MARK: - 2-Step Forgot / Reset Password Sheet

private struct StaffForgotPasswordSheet: View {
    @Environment(\.dismiss) private var dismiss

    let initialIdentifier: String
    let onPasswordResetSuccess: (String) -> Void

    @State private var step = 1
    @State private var identifier = ""
    @State private var maskedEmail = ""
    @State private var ttlMinutes = 0
    @State private var otpCode = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var isBusy = false
    @State private var errorMessage: String?
    @State private var successMessage: String?
    @State private var resendCountdown = 0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: step == 1 ? "lock.rotation" : "checkmark.shield.fill")
                                .font(.title2)
                                .foregroundStyle(StaffPalette.coral)
                            Text(step == 1 ? "Reset Your Password" : "Enter Verification Code")
                                .font(.title3.weight(.heavy))
                                .foregroundStyle(StaffPalette.ink)
                        }
                        Text(
                            step == 1
                                ? "Enter your registered email address or mobile number to receive a 6-digit password reset code."
                                : "Enter the 6-digit code sent to \(maskedEmail.isEmpty ? "your email" : maskedEmail) and choose a new password."
                        )
                        .font(.caption)
                        .foregroundStyle(StaffPalette.mute)
                    }

                    if step == 1 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Email or Mobile Number")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(StaffPalette.mute)
                            TextField("e.g. name@example.com or +971 50 ...", text: $identifier)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(14)
                                .background(StaffPalette.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(StaffPalette.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    } else {
                        if !maskedEmail.isEmpty || ttlMinutes > 0 {
                            HStack(spacing: 8) {
                                Image(systemName: "envelope.badge.shield.half.filled")
                                    .foregroundStyle(StaffPalette.gold)
                                VStack(alignment: .leading, spacing: 2) {
                                    if !maskedEmail.isEmpty {
                                        Text("Code sent to \(maskedEmail)")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(StaffPalette.ink)
                                    }
                                    if ttlMinutes > 0 {
                                        Text("Code valid for \(ttlMinutes) minutes")
                                            .font(.caption2)
                                            .foregroundStyle(StaffPalette.mute)
                                    }
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffPalette.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(StaffPalette.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            TextField("6-Digit Verification Code", text: Binding(
                                get: { otpCode },
                                set: { newVal in
                                    let digits = newVal.filter(\.isNumber)
                                    otpCode = String(digits.prefix(6))
                                }
                            ))
                            .keyboardType(.numberPad)
                            .padding(14)
                            .background(StaffPalette.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(StaffPalette.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                            SecureField("New Password (min. 6 characters)", text: $newPassword)
                                .padding(14)
                                .background(StaffPalette.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(StaffPalette.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12))

                            SecureField("Confirm New Password", text: $confirmPassword)
                                .padding(14)
                                .background(StaffPalette.surface2)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(StaffPalette.border, lineWidth: 1)
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }

                    if let success = successMessage {
                        Text(success)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.emerald)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffPalette.emerald.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.danger)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(StaffPalette.danger.opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    StaffPrimaryButton(
                        title: step == 1 ? "Send 6-Digit Reset Code" : "Verify & Update Password",
                        icon: step == 1 ? "paperplane.fill" : "checkmark.circle.fill",
                        busy: isBusy
                    ) {
                        Task {
                            if step == 1 {
                                await requestResetCode(isResend: false)
                            } else {
                                await confirmReset()
                            }
                        }
                    }

                    if step == 2 {
                        HStack {
                            Button("Change Email / Phone") {
                                step = 1
                                errorMessage = nil
                                successMessage = nil
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(StaffPalette.mute)
                            .disabled(isBusy)

                            Spacer()

                            Button {
                                Task { await requestResetCode(isResend: true) }
                            } label: {
                                Text(resendCountdown > 0 ? "Resend in \(resendCountdown)s" : "Resend 6-Digit Code")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(resendCountdown > 0 || isBusy ? StaffPalette.mute : StaffPalette.coral)
                            }
                            .disabled(resendCountdown > 0 || isBusy)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(20)
            }
            .background(StaffPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Forgot Password")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                        .disabled(isBusy)
                }
            }
            .onAppear {
                if identifier.isEmpty {
                    identifier = initialIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            .task(id: resendCountdown > 0 && step == 2) {
                guard resendCountdown > 0 && step == 2 else { return }
                while resendCountdown > 0 && !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if Task.isCancelled { break }
                    if resendCountdown > 0 {
                        resendCountdown -= 1
                    }
                }
            }
        }
    }

    private func normalizedIdentifierPayload() -> (identifier: String, payload: [String: Any]) {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("@") {
            let cleanEmail = trimmed.replacingOccurrences(of: " ", with: "")
            return (cleanEmail, [
                "identifier": cleanEmail,
                "email": cleanEmail
            ])
        }

        let cleanedPhone = trimmed
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: ")", with: "")
        let isPhone = cleanedPhone.hasPrefix("+") || (cleanedPhone.count >= 7 && cleanedPhone.allSatisfy(\.isNumber))
        if isPhone {
            let e164: String
            if cleanedPhone.hasPrefix("+") {
                e164 = cleanedPhone
            } else if cleanedPhone.hasPrefix("00") {
                e164 = "+" + String(cleanedPhone.dropFirst(2))
            } else if cleanedPhone.hasPrefix("05") && cleanedPhone.count == 10 {
                e164 = "+971" + String(cleanedPhone.dropFirst(1))
            } else if cleanedPhone.hasPrefix("5") && cleanedPhone.count == 9 {
                e164 = "+971" + cleanedPhone
            } else if cleanedPhone.hasPrefix("0") {
                e164 = "+971" + String(cleanedPhone.drop(while: { $0 == "0" }))
            } else {
                e164 = "+971" + cleanedPhone
            }
            return (e164, [
                "identifier": e164,
                "phone": e164,
                "number_e164": e164
            ])
        }

        return (trimmed, ["identifier": trimmed])
    }

    private func requestResetCode(isResend: Bool) async {
        errorMessage = nil
        successMessage = nil
        let (cleanId, payload) = normalizedIdentifierPayload()
        guard cleanId.count >= 4 else {
            errorMessage = "Please enter your registered email address or mobile number."
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            let res = try await StaffApiClient.shared.post("passwordReset", payload)
            let needsPersonalEmail = res.bool("needs_personal_email")
                || (res.object?["otp_sent"] != nil && !res.bool("otp_sent", default: true))
            if needsPersonalEmail {
                step = 1
                errorMessage = res.string("message", default: "No verified personal email is linked to this account yet.")
                return
            }

            let masked = res.string("masked_email")
            if !masked.isEmpty {
                maskedEmail = masked
            }
            let ttl = res.int("ttl_minutes")
            if ttl > 0 {
                ttlMinutes = ttl
            }
            let msg = res.string("message")
            successMessage = !msg.isEmpty
                ? msg
                : (isResend ? "A fresh 6-digit reset code has been sent." : "6-digit reset code sent to your email.")
            step = 2
            resendCountdown = 60
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }

    private func confirmReset() async {
        errorMessage = nil
        successMessage = nil
        let (cleanId, _) = normalizedIdentifierPayload()
        let cleanCode = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)

        guard cleanCode.count == 6 else {
            errorMessage = "Please enter the 6-digit verification code."
            return
        }
        guard newPassword.count >= 6 else {
            errorMessage = "New password must be at least 6 characters."
            return
        }
        guard newPassword == confirmPassword else {
            errorMessage = "Passwords do not match."
            return
        }

        isBusy = true
        defer { isBusy = false }

        do {
            _ = try await StaffApiClient.shared.post("passwordReset/confirm", [
                "identifier": cleanId,
                "code": cleanCode,
                "new_password": newPassword
            ])
            onPasswordResetSuccess(cleanId)
            dismiss()
        } catch {
            errorMessage = (error as? StaffApiError)?.message ?? error.localizedDescription
        }
    }
}
