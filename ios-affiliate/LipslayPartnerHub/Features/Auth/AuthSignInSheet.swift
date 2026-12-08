import SwiftUI
import UIKit
import AuthenticationServices

typealias AuthSignInView = AuthSignInSheet

/// Native SwiftUI Sign-In, OTP Verification, Password Recovery & Free Starter Creator Registration sheet
/// compliant with Apple App Store Guidelines `4.8`, `3.1.1`, and `3.1.2`.
struct AuthSignInSheet: View {
    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    enum Mode: String, CaseIterable {
        case signIn = "Sign In"
        case register = "Create Free Account"
    }

    enum LoginMethod: String, CaseIterable {
        case email = "Email"
        case phone = "Mobile"
    }

    enum CredentialMode: String, CaseIterable {
        case password = "Password"
        case otp = "1-Time Code (OTP)"
    }

    struct DialCountry: Identifiable, Hashable {
        var id: String { code }
        let code: String
        let flag: String
        let name: String
        let dial: String

        static let supported: [DialCountry] = [
            DialCountry(code: "AE", flag: "🇦🇪", name: "UAE", dial: "+971"),
            DialCountry(code: "SA", flag: "🇸🇦", name: "Saudi Arabia", dial: "+966"),
            DialCountry(code: "QA", flag: "🇶🇦", name: "Qatar", dial: "+974"),
            DialCountry(code: "BH", flag: "🇧🇭", name: "Bahrain", dial: "+973"),
            DialCountry(code: "OM", flag: "🇴🇲", name: "Oman", dial: "+968"),
            DialCountry(code: "PH", flag: "🇵🇭", name: "Philippines", dial: "+63"),
            DialCountry(code: "GB", flag: "🇬🇧", name: "United Kingdom", dial: "+44"),
            DialCountry(code: "US", flag: "🇺🇸", name: "United States", dial: "+1"),
            DialCountry(code: "PK", flag: "🇵🇰", name: "Pakistan", dial: "+92"),
            DialCountry(code: "IN", flag: "🇮🇳", name: "India", dial: "+91")
        ]
    }

    @State private var mode: Mode = .signIn
    @State private var loginMethod: LoginMethod = .email
    @State private var credentialMode: CredentialMode = .password
    @State private var selectedCountry: DialCountry = DialCountry.supported.first
        ?? DialCountry(code: "AE", flag: "🇦🇪", name: "UAE", dial: "+971")

    @State private var fullName: String = ""
    @State private var email: String = ""
    @State private var phoneDigits: String = ""
    @State private var password: String = ""
    @State private var showPassword: Bool = false

    // OTP Sign-In / Sign-Up state (`/api/v1/universal/partner-network/auth/otp/send` & `verify`)
    @State private var otpSent: Bool = false
    @State private var otpCode: String = ""

    // Forgot Password sheet state
    @State private var showForgotPasswordSheet: Bool = false

    // Google OAuth ASWebAuthenticationSession state
    @State private var isGoogleAuthenticating: Bool = false
    @State private var googleOAuthCoordinator = PartnerGoogleOAuthCoordinator()

    private var formattedPhoneE164: String {
        let digits = phoneDigits
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard !digits.isEmpty else { return "" }
        if digits.hasPrefix("+") { return digits }
        let strippedLeadingZero = digits.hasPrefix("0") ? String(digits.dropFirst()) : digits
        return "\(selectedCountry.dial)\(strippedLeadingZero)"
    }

    private var activeOtpChannel: String {
        loginMethod == .email ? "email" : "phone"
    }

    private var activeOtpTargetIdentifier: String {
        loginMethod == .email
            ? email.trimmingCharacters(in: .whitespacesAndNewlines)
            : formattedPhoneE164
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    headerBranding

                    // Apple Guideline 4.8: Prominent native Sign in with Apple (`/api/v1/universal/partner-network/auth/apple`)
                    SignInWithAppleButton(mode == .signIn ? .signIn : .continue) { request in
                        request.requestedScopes = [.fullName, .email]
                    } onCompletion: { result in
                        Task {
                            await viewModel.handleSignInWithApple(result)
                            if viewModel.isAuthenticated {
                                dismiss()
                            }
                        }
                    }
                    .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                    .frame(height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    googleSignInButton

                    dividerRow

                    Picker("Account Mode", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: mode) { _, _ in
                        viewModel.authErrorMessage = nil
                        otpSent = false
                        otpCode = ""
                    }

                    Picker("Verification Method", selection: $credentialMode) {
                        ForEach(CredentialMode.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: credentialMode) { _, _ in
                        viewModel.authErrorMessage = nil
                        otpSent = false
                        otpCode = ""
                    }

                    formFields

                    if let error = viewModel.authErrorMessage, !error.isEmpty {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(PartnerHubTheme.crimson)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(PartnerHubTheme.crimson)
                                .multilineTextAlignment(.leading)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(PartnerHubTheme.crimson.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    primaryActionButton

                    freeStarterAndGuidelineNotice
                }
                .padding(20)
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .navigationTitle(mode == .signIn ? "Partner Sign In" : "Create Free Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showForgotPasswordSheet) {
                ForgotPasswordRecoverySheet(
                    initialEmail: email,
                    initialPhoneDigits: phoneDigits,
                    initialCountry: selectedCountry,
                    initialLoginMethod: loginMethod
                )
                .environmentObject(viewModel)
            }
        }
    }

    private var headerBranding: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(PartnerHubTheme.heroGradient)
                    .frame(width: 68, height: 68)
                Image(systemName: "link.badge.plus")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(PartnerHubTheme.gold)
            }
            Text("Lipslay Partner Hub")
                .font(.title3.weight(.bold))
            Text("Create tracked Sub-ID links, claim your @handle Bio-Shop, collaborate on Creator Briefs, and settle verified commissions via IBAN.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 6)
    }

    private var googleSignInButton: some View {
        Button {
            startGoogleOAuthSignIn()
        } label: {
            HStack(spacing: 10) {
                if isGoogleAuthenticating {
                    ProgressView()
                } else {
                    Text("G")
                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 24, height: 24)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.26, green: 0.52, blue: 0.96), Color(red: 0.20, green: 0.66, blue: 0.33)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(Circle())
                }
                Text(isGoogleAuthenticating ? "Connecting to Google..." : "Continue with Google")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(PartnerHubTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(isGoogleAuthenticating || viewModel.isAuthenticating)
    }

    private func startGoogleOAuthSignIn() {
        guard PartnerActionDebouncer.shared.allow("auth.google_signin") else { return }
        PartnerHaptics.lightImpact()
        viewModel.authErrorMessage = nil
        guard let authURL = URL(string: "https://lipslay.ae/api/v1/universal/partner-network/auth/google-mobile-start?platform=ios&mobile_redirect=lipslaypartner://oauth-callback") else {
            viewModel.authErrorMessage = "Unable to build Google sign-in URL."
            return
        }

        isGoogleAuthenticating = true
        googleOAuthCoordinator.start(url: authURL, callbackScheme: "lipslaypartner") { callbackURL, error in
            if let error {
                isGoogleAuthenticating = false
                let nsError = error as NSError
                if nsError.domain == ASWebAuthenticationSessionError.errorDomain,
                   nsError.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                    return
                }
                viewModel.authErrorMessage = error.localizedDescription
                return
            }

            guard let callbackURL else {
                isGoogleAuthenticating = false
                viewModel.authErrorMessage = "Google sign-in did not complete. Please try again."
                return
            }

            let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
            var items = components?.queryItems ?? []
            if let fragment = components?.fragment, !fragment.isEmpty,
               let fragComps = URLComponents(string: "https://placeholder.local?\(fragment)"),
               let fragItems = fragComps.queryItems {
                items.append(contentsOf: fragItems)
            }

            let status = items.first(where: { $0.name.lowercased() == "status" || $0.name.lowercased() == "oauth_status" })?.value?.lowercased()
            if status == "error" || status == "failed" || status == "cancelled" {
                isGoogleAuthenticating = false
                let msg = items.first(where: { $0.name == "error_description" || $0.name == "message" || $0.name == "error" })?.value
                viewModel.authErrorMessage = msg ?? "Google sign-in was cancelled or declined."
                return
            }

            let tokenKeys = ["token", "access_token", "sanctum_token", "plainTextToken", "auth_token"]
            guard let token = tokenKeys
                .compactMap({ key in items.first(where: { $0.name.lowercased() == key.lowercased() })?.value })
                .first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
                isGoogleAuthenticating = false
                let msg = items.first(where: { $0.name == "error_description" || $0.name == "message" || $0.name == "error" })?.value
                viewModel.authErrorMessage = msg ?? "Google sign-in did not return an access token."
                return
            }

            Task {
                let ok = await viewModel.completeOAuthTokenSignIn(
                    token: token,
                    queryItems: items,
                    providerLabel: "Google"
                )
                isGoogleAuthenticating = false
                if ok || viewModel.isAuthenticated {
                    dismiss()
                }
            }
        }
    }

    private var dividerRow: some View {
        HStack(spacing: 12) {
            Rectangle()
                .fill(PartnerHubTheme.subtleBorder)
                .frame(height: 1)
            Text("OR USE EMAIL / MOBILE")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Rectangle()
                .fill(PartnerHubTheme.subtleBorder)
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private var formFields: some View {
        VStack(spacing: 12) {
            if mode == .register && credentialMode == .password {
                inputField(
                    icon: "person.fill",
                    placeholder: "Full legal name",
                    text: $fullName,
                    keyboard: .default,
                    autocap: .words
                )
                inputField(
                    icon: "envelope.fill",
                    placeholder: "Email address",
                    text: $email,
                    keyboard: .emailAddress
                )
                phoneInputRow
                passwordFieldWithForgotLink(showForgot: false)
            } else {
                Picker("Channel", selection: $loginMethod) {
                    ForEach(LoginMethod.allCases, id: \.self) { method in
                        Text(method.rawValue).tag(method)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: loginMethod) { _, _ in
                    viewModel.authErrorMessage = nil
                    otpSent = false
                    otpCode = ""
                }

                if mode == .register {
                    inputField(
                        icon: "person.fill",
                        placeholder: "Creator / Full legal name",
                        text: $fullName,
                        keyboard: .default,
                        autocap: .words
                    )
                }

                if loginMethod == .email {
                    inputField(
                        icon: "envelope.fill",
                        placeholder: credentialMode == .otp ? "Email address for OTP code" : "Email address or username",
                        text: $email,
                        keyboard: .emailAddress
                    )
                    .disabled(otpSent && credentialMode == .otp)
                } else {
                    phoneInputRow
                        .disabled(otpSent && credentialMode == .otp)
                }

                if credentialMode == .password {
                    passwordFieldWithForgotLink(showForgot: mode == .signIn)
                } else if otpSent {
                    otpVerificationBlock
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.message.fill")
                            .foregroundStyle(PartnerHubTheme.royalBlue)
                            .font(.caption)
                        Text("We will send a 6-digit verification code to your \(loginMethod == .email ? "email inbox" : "mobile number").")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4)
                }
            }
        }
    }

    private func passwordFieldWithForgotLink(showForgot: Bool) -> some View {
        let placeholderText = mode == .register ? "Password (min 8 characters)" : "Password"
        return VStack(alignment: .trailing, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Group {
                    if showPassword {
                        TextField(placeholderText, text: $password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        SecureField(placeholderText, text: $password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Button {
                    showPassword.toggle()
                } label: {
                    Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(PartnerHubTheme.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
            )

            if showForgot {
                Button {
                    viewModel.authErrorMessage = nil
                    showForgotPasswordSheet = true
                } label: {
                    Text("Forgot Password?")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                }
                .padding(.trailing, 4)
            }
        }
    }

    private var otpVerificationBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            inputField(
                icon: "number.square.fill",
                placeholder: "Enter 6-digit OTP code",
                text: $otpCode,
                keyboard: .numberPad
            )

            HStack {
                Button {
                    otpSent = false
                    otpCode = ""
                    viewModel.authErrorMessage = nil
                } label: {
                    Text("Edit \(loginMethod == .email ? "Email" : "Mobile")")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    guard PartnerActionDebouncer.shared.allow("auth.resend_otp") else { return }
                    PartnerHaptics.lightImpact()
                    Task {
                        _ = await viewModel.sendAuthOtpCode(
                            identifier: activeOtpTargetIdentifier,
                            channel: activeOtpChannel,
                            isRegisterMode: mode == .register,
                            name: mode == .register ? fullName : nil
                        )
                    }
                } label: {
                    Text("Resend Code")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                }
                .disabled(viewModel.isAuthenticating)
            }
            .padding(.horizontal, 4)
        }
    }

    private var primaryActionButton: some View {
        Button {
            submitForm()
        } label: {
            HStack(spacing: 8) {
                if viewModel.isAuthenticating {
                    ProgressView()
                        .tint(PartnerHubTheme.goldButtonInk)
                }
                Text(primaryButtonTitle)
                    .font(.system(size: 16, weight: .bold))
            }
            .foregroundStyle(PartnerHubTheme.goldButtonInk)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(PartnerHubTheme.champagneGradient)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: PartnerHubTheme.champagneGold.opacity(0.28), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isAuthenticating)
    }

    private var primaryButtonTitle: String {
        if credentialMode == .otp {
            if !otpSent {
                return "Send 1-Time Verification Code"
            }
            return mode == .signIn ? "Verify OTP & Sign In" : "Verify OTP & Create Account"
        }
        return mode == .signIn ? "Sign In to Partner Hub" : "Create Free Starter Account"
    }

    private var phoneInputRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(DialCountry.supported) { country in
                    Button("\(country.flag) \(country.name) (\(country.dial))") {
                        selectedCountry = country
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selectedCountry.flag)
                    Text(selectedCountry.dial)
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption2)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 48)
                .background(PartnerHubTheme.cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                )
            }

            inputField(
                icon: "phone.fill",
                placeholder: "5X XXX XXXX",
                text: $phoneDigits,
                keyboard: .phonePad
            )
        }
    }

    private func inputField(
        icon: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType,
        autocap: TextInputAutocapitalization = .never
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
                .frame(width: 20)
            TextField(placeholder, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(autocap)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(PartnerHubTheme.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
        )
    }

    private var freeStarterAndGuidelineNotice: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(PartnerHubTheme.emerald)
                    .font(.system(size: 16))
                Text("Free Starter Creator Tier: Creating your Partner Hub account, tracking Sub-ID links, Bio-Shop, QR Standee, and IBAN commission settlements are 100% free with no subscription required.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .background(PartnerHubTheme.emerald.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text("All creator plan details and monthly usage quotas are viewable inside the app with zero in-app charges. Partner commissions accrue solely on verified completed customer bookings and orders; individual results vary.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 4)

            HStack(spacing: 14) {
                if let termsURL = URL(string: "https://lipslay.ae/terms") {
                    Link("Terms of Use (EULA)", destination: termsURL)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                }
                Text("•")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if let privacyURL = URL(string: "https://lipslay.ae/privacy-policy") {
                    Link("Privacy Policy", destination: privacyURL)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(PartnerHubTheme.royalBlue)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 4)
        }
    }

    private func submitForm() {
        guard PartnerActionDebouncer.shared.allow("auth.submit_form") else { return }
        PartnerHaptics.lightImpact()
        Task {
            if credentialMode == .otp {
                if !otpSent {
                    let sent = await viewModel.sendAuthOtpCode(
                        identifier: activeOtpTargetIdentifier,
                        channel: activeOtpChannel,
                        isRegisterMode: mode == .register,
                        name: mode == .register ? fullName : nil
                    )
                    if sent {
                        otpSent = true
                    }
                } else {
                    let verified = await viewModel.verifyAuthOtpCode(
                        identifier: activeOtpTargetIdentifier,
                        channel: activeOtpChannel,
                        otpCode: otpCode,
                        name: mode == .register ? fullName : nil
                    )
                    if verified {
                        dismiss()
                    }
                }
                return
            }

            if mode == .signIn {
                let identifier = loginMethod == .email ? email : formattedPhoneE164
                let phone = loginMethod == .phone ? formattedPhoneE164 : nil
                let ok = await viewModel.signIn(identifier: identifier, password: password, phoneE164: phone)
                if ok { dismiss() }
            } else {
                let ok = await viewModel.registerAccount(
                    name: fullName,
                    email: email,
                    phone: formattedPhoneE164,
                    password: password
                )
                if ok { dismiss() }
            }
        }
    }
}

// MARK: - Forgot Password Recovery Sheet

private struct ForgotPasswordRecoverySheet: View {
    let initialEmail: String
    let initialPhoneDigits: String
    let initialCountry: AuthSignInSheet.DialCountry
    let initialLoginMethod: AuthSignInSheet.LoginMethod

    @EnvironmentObject private var viewModel: PartnerHubViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var method: AuthSignInSheet.LoginMethod
    @State private var country: AuthSignInSheet.DialCountry
    @State private var email: String
    @State private var phoneDigits: String
    @State private var resetCodeSent: Bool = false
    @State private var resetCode: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var localMessage: String?

    init(
        initialEmail: String,
        initialPhoneDigits: String,
        initialCountry: AuthSignInSheet.DialCountry,
        initialLoginMethod: AuthSignInSheet.LoginMethod
    ) {
        self.initialEmail = initialEmail
        self.initialPhoneDigits = initialPhoneDigits
        self.initialCountry = initialCountry
        self.initialLoginMethod = initialLoginMethod
        _method = State(initialValue: initialLoginMethod)
        _country = State(initialValue: initialCountry)
        _email = State(initialValue: initialEmail)
        _phoneDigits = State(initialValue: initialPhoneDigits)
    }

    private var formattedPhoneE164: String {
        let digits = phoneDigits
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "-", with: "")
        guard !digits.isEmpty else { return "" }
        if digits.hasPrefix("+") { return digits }
        let strippedLeadingZero = digits.hasPrefix("0") ? String(digits.dropFirst()) : digits
        return "\(country.dial)\(strippedLeadingZero)"
    }

    private var targetIdentifier: String {
        method == .email
            ? email.trimmingCharacters(in: .whitespacesAndNewlines)
            : formattedPhoneE164
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Reset Partner Hub Password")
                        .font(.title3.weight(.bold))

                    Text("Enter your registered email address or mobile number to receive a 1-time password reset code.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Picker("Recovery Channel", selection: $method) {
                        ForEach(AuthSignInSheet.LoginMethod.allCases, id: \.self) { item in
                            Text(item.rawValue).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                    .disabled(resetCodeSent)

                    if method == .email {
                        TextField("Registered email address", text: $email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(PartnerHubTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                            )
                            .disabled(resetCodeSent)
                    } else {
                        HStack(spacing: 8) {
                            Menu {
                                ForEach(AuthSignInSheet.DialCountry.supported) { item in
                                    Button("\(item.flag) \(item.name) (\(item.dial))") {
                                        country = item
                                    }
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(country.flag)
                                    Text(country.dial)
                                        .font(.subheadline.weight(.semibold))
                                    Image(systemName: "chevron.down")
                                        .font(.caption2)
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 48)
                                .background(PartnerHubTheme.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                                )
                            }
                            .disabled(resetCodeSent)

                            TextField("5X XXX XXXX", text: $phoneDigits)
                                .keyboardType(.phonePad)
                                .padding(.horizontal, 14)
                                .frame(height: 48)
                                .background(PartnerHubTheme.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                                )
                                .disabled(resetCodeSent)
                        }
                    }

                    if resetCodeSent {
                        TextField("Verification / Reset Code", text: $resetCode)
                            .keyboardType(.numberPad)
                            .textInputAutocapitalization(.never)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(PartnerHubTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                            )

                        SecureField("New password (min 8 characters)", text: $newPassword)
                            .textInputAutocapitalization(.never)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(PartnerHubTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                            )

                        SecureField("Confirm new password", text: $confirmPassword)
                            .textInputAutocapitalization(.never)
                            .padding(.horizontal, 14)
                            .frame(height: 48)
                            .background(PartnerHubTheme.cardBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(PartnerHubTheme.subtleBorder, lineWidth: 0.75)
                            )
                    }

                    if let error = localMessage ?? viewModel.authErrorMessage, !error.isEmpty {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(PartnerHubTheme.crimson)
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PartnerHubTheme.crimson.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    Button {
                        handleResetAction()
                    } label: {
                        HStack(spacing: 8) {
                            if viewModel.isAuthenticating {
                                ProgressView().tint(PartnerHubTheme.goldButtonInk)
                            }
                            Text(resetCodeSent ? "Update Password" : "Send Reset Code")
                                .font(.system(size: 16, weight: .bold))
                        }
                        .foregroundStyle(PartnerHubTheme.goldButtonInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(PartnerHubTheme.champagneGradient)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: PartnerHubTheme.champagneGold.opacity(0.28), radius: 8, y: 3)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isAuthenticating)
                }
                .padding(20)
            }
            .background(PartnerHubTheme.pageBackground.ignoresSafeArea())
            .navigationTitle("Password Recovery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func handleResetAction() {
        guard PartnerActionDebouncer.shared.allow("auth.reset_password") else { return }
        PartnerHaptics.lightImpact()
        localMessage = nil
        viewModel.authErrorMessage = nil
        Task {
            if !resetCodeSent {
                let sent = await viewModel.requestPasswordResetCode(
                    identifier: targetIdentifier,
                    phoneE164: method == .phone ? formattedPhoneE164 : nil
                )
                if sent {
                    resetCodeSent = true
                }
            } else {
                guard newPassword.count >= 8 else {
                    localMessage = "New password must be at least 8 characters."
                    return
                }
                guard newPassword == confirmPassword else {
                    localMessage = "New password and confirmation do not match."
                    return
                }
                let updated = await viewModel.confirmPasswordResetWithCode(
                    identifier: targetIdentifier,
                    code: resetCode,
                    newPassword: newPassword,
                    phoneE164: method == .phone ? formattedPhoneE164 : nil
                )
                if updated {
                    dismiss()
                }
            }
        }
    }
}

@MainActor
private final class PartnerGoogleOAuthCoordinator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var currentSession: ASWebAuthenticationSession?

    func start(
        url: URL,
        callbackScheme: String,
        completion: @escaping @MainActor (URL?, Error?) -> Void
    ) {
        let session = ASWebAuthenticationSession(
            url: url,
            callbackURLScheme: callbackScheme
        ) { callbackURL, error in
            Task { @MainActor in
                completion(callbackURL, error)
            }
        }
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
        self.currentSession = session
        if !session.start() {
            completion(nil, NSError(
                domain: ASWebAuthenticationSessionError.errorDomain,
                code: ASWebAuthenticationSessionError.presentationContextInvalid.rawValue,
                userInfo: [NSLocalizedDescriptionKey: "Unable to open Google sign-in session."]
            ))
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        if let keyWindow = scenes.flatMap(\.windows).first(where: \.isKeyWindow) {
            return keyWindow
        }
        if let firstWindow = scenes.flatMap(\.windows).first {
            return firstWindow
        }
        return ASPresentationAnchor()
    }
}
