import SwiftUI
import AuthenticationServices
import UIKit

/// Login / register screen (`LOCK-216` & `LOCK-202` parity with Android `UniversalLoginScreen.kt` + Apple Guideline 4.8):
///  - Default `Mobile OTP (+971)` with iOS SIM QuickType autofill, smart country-code sanitizer,
///    `<1s` saved-account instant phone auto-login, WhatsApp 1-tap verify, 45s countdown, and 6-digit auto-verify
///  - Unified `Mobile OTP | Email OTP | Password` tabs on BOTH `Sign In` and `Sign Up` (passwordless Sign Up supported!)
///  - Adaptive Light/Dark `SignInWithAppleButton` (`.white` on dark `#07090F`, `.black` on light)
///  - In-app `Continue with Google` (`GIDSignIn` + `ASWebAuthenticationSession` + `/auth/google/mobile-poll`)
///  - 1-Tap Saved Account Switcher chips (`SavedAccountProfile`, Keychain-backed, non-driver guarded)
struct LoginView: View {
    @ObservedObject private var vm: AuthViewModel
    @ObservedObject private var session = SessionStore.shared
    let onGuest: () -> Void

    @State private var identifier = ""
    @State private var fallbackEmail = ""
    @State private var password = ""
    @State private var name = ""
    @State private var number = ""
    @State private var otpCode = ""
    @State private var referralCode = ""
    @State private var showPassword = false
    @State private var selectedCountry = CountryCode.ae
    @State private var awaitingWhatsAppVerify = false
    @State private var waPollCount = 0
    @State private var switchingAccountId: Int?

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    init(vm: AuthViewModel, onGuest: @escaping () -> Void) {
        self.vm = vm
        self.onGuest = onGuest
    }

    private var eligibleSavedAccounts: [SavedAccountProfile] {
        session.switchableAccounts.filter { $0.userId != session.userId || !session.isLoggedIn }
    }

    private var isMobileOtpActive: Bool {
        vm.signInMethod == .phoneOtp
    }

    private var isEmailOtpActive: Bool {
        vm.signInMethod == .email && vm.useEmailOtp
    }

    private var isPasswordActive: Bool {
        vm.signInMethod == .email && !vm.useEmailOtp
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                // Top-right "Browse as Guest" control (fits 375x667 without scrolling)
                HStack {
                    Spacer()
                    Button {
                        onGuest()
                    } label: {
                        Text(session.isLoggedIn ? "Cancel" : "Browse as Guest")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(LipslayPalette.mute)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isBusy)
                    .accessibilityLabel(session.isLoggedIn ? "Cancel" : "Browse as Guest")
                }

                // Compact Crest
                VStack(spacing: 4) {
                    Circle()
                        .fill(LipslayGradients.coralCta)
                        .frame(width: 48, height: 48)
                        .overlay(
                            Text("L")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(.white)
                        )
                        .shadow(color: LipslayPalette.coral.opacity(0.28), radius: 8, y: 3)
                    Text("Lipslay")
                        .font(.headlineMedium)
                        .foregroundColor(LipslayPalette.ink)
                    Text(vm.isRegister ? "Create your Lipslay account" : "Welcome back to Lipslay UAE")
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                }

                // Saved Accounts 1-Tap Switcher (`LOCK-202`)
                if !vm.forgot && !eligibleSavedAccounts.isEmpty {
                    savedAccountsStrip
                }

                // 1-Tap Social Sign-In (Google + Adaptive Sign in with Apple)
                if !vm.forgot {
                    VStack(spacing: 8) {
                        Button {
                            Task { await signInWithGoogle() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "globe")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(LipslayPalette.navBlue)
                                Text("Continue with Google")
                                    .font(.system(size: 14.5, weight: .bold))
                                    .foregroundColor(LipslayPalette.ink)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(LipslayPalette.surface2)
                            .overlay(
                                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                    .stroke(LipslayPalette.border, lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(vm.isBusy)

                        SignInWithAppleButton(.continue) { request in
                            request.requestedScopes = [.fullName, .email]
                        } onCompletion: { result in
                            handleAppleSignInResult(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .id("apple_btn_\(colorScheme == .dark ? "dark" : "light")")
                        .frame(height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    // Primary Sign In | Sign Up switcher
                    HStack(spacing: 0) {
                        modeTab("Sign In", isSignUp: false)
                        modeTab("Sign Up", isSignUp: true)
                    }
                    .padding(3)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))

                    // Unified Auth Method Switcher on BOTH Sign In & Sign Up: Mobile OTP | Email OTP | Password
                    HStack(spacing: 0) {
                        compactMethodTab("Mobile OTP", isSelected: isMobileOtpActive) {
                            vm.signInMethod = .phoneOtp
                            vm.useEmailOtp = false
                            vm.otpSent = false
                            otpCode = ""
                            vm.errorMessage = nil
                            vm.resetMessage = nil
                        }
                        compactMethodTab("Email OTP", isSelected: isEmailOtpActive) {
                            vm.signInMethod = .email
                            vm.useEmailOtp = true
                            vm.emailOtpSent = false
                            otpCode = ""
                            vm.errorMessage = nil
                            vm.resetMessage = nil
                        }
                        compactMethodTab("Password", isSelected: isPasswordActive) {
                            vm.signInMethod = .email
                            vm.useEmailOtp = false
                            vm.errorMessage = nil
                            vm.resetMessage = nil
                        }
                    }
                    .padding(3)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }

                if !vm.forgot {
                    if isMobileOtpActive {
                        if vm.isRegister {
                            field("Full name", text: $name, contentType: .name)
                        }
                        phoneInputRow
                        if vm.needsEmailFallback {
                            field("Email for backup OTP delivery", text: $fallbackEmail, keyboard: .emailAddress, contentType: .emailAddress)
                        }
                        if let exists = vm.accountExists, vm.otpSent {
                            Text(
                                exists
                                    ? (vm.accountFirstName.isEmpty ? "Welcome back! Enter your 6-digit code below." : "Welcome back, \(vm.accountFirstName)!")
                                    : "Your Lipslay account will be created automatically — no password required."
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.emerald)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if vm.otpSent {
                            if !vm.whatsappInstantVerifyUrl.isEmpty,
                               let waUrl = URL(string: vm.whatsappInstantVerifyUrl) {
                                Button {
                                    awaitingWhatsAppVerify = true
                                    waPollCount = 0
                                    UIApplication.shared.open(waUrl)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "message.fill")
                                        Text(awaitingWhatsAppVerify ? "Checking WhatsApp Verification…" : "1-Tap Instant Verify via WhatsApp")
                                    }
                                    .font(.system(size: 13.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(Color(hex: 0x16A34A))
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                            otpInputField(placeholder: "6-digit OTP verification code")
                            HStack {
                                if !vm.otpChannelLabel.isEmpty {
                                    Text("Sent via \(vm.otpChannelLabel)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(LipslayPalette.mute)
                                }
                                Spacer()
                                Button {
                                    guard vm.resendCountdownSec == 0, !vm.isBusy else { return }
                                    Task {
                                        _ = await vm.sendPhoneOtp(
                                            numberE164: resolvedE164(),
                                            preferSms: true,
                                            name: name,
                                            emailFallback: fallbackEmail,
                                            referralCode: referralCode
                                        )
                                    }
                                } label: {
                                    Text(
                                        vm.resendCountdownSec > 0
                                            ? "Resend via SMS (\(vm.resendCountdownSec)s)"
                                            : "Resend via SMS instead"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(vm.resendCountdownSec > 0 ? LipslayPalette.mute : LipslayPalette.navBlue)
                                }
                                .disabled(vm.resendCountdownSec > 0 || vm.isBusy)
                            }
                        }
                        if vm.isRegister || !referralCode.isEmpty {
                            field("Referral / Invite Code (Optional)", text: $referralCode)
                        }
                    } else if isEmailOtpActive {
                        if vm.isRegister {
                            field("Full name", text: $name, contentType: .name)
                        }
                        field("Email address", text: $identifier, keyboard: .emailAddress, contentType: .emailAddress)
                        if vm.emailOtpSent {
                            otpInputField(placeholder: "6-digit email verification code")
                            HStack {
                                Spacer()
                                Button {
                                    guard vm.resendCountdownSec == 0, !vm.isBusy else { return }
                                    Task {
                                        _ = await vm.sendEmailOtp(email: identifier, name: name, referralCode: referralCode)
                                    }
                                } label: {
                                    Text(
                                        vm.resendCountdownSec > 0
                                            ? "Resend Email Code (\(vm.resendCountdownSec)s)"
                                            : "Resend Email Code"
                                    )
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(vm.resendCountdownSec > 0 ? LipslayPalette.mute : LipslayPalette.navBlue)
                                }
                                .disabled(vm.resendCountdownSec > 0 || vm.isBusy)
                            }
                        }
                        if vm.isRegister || !referralCode.isEmpty {
                            field("Referral / Invite Code (Optional)", text: $referralCode)
                        }
                    } else {
                        // Password Tab
                        if vm.isRegister {
                            field("Full name", text: $name, contentType: .name)
                            field("Email address", text: $identifier, keyboard: .emailAddress, contentType: .emailAddress)
                            phoneInputRow
                            passwordInputRow
                            field("Referral / Invite Code (Optional)", text: $referralCode)
                        } else {
                            field("Email or mobile number", text: $identifier, keyboard: .emailAddress, contentType: .username)
                            passwordInputRow
                        }
                    }
                } else {
                    if vm.resetStep == 1 {
                        field("Enter your account email", text: $identifier, keyboard: .emailAddress, contentType: .emailAddress)
                    } else {
                        field("6-digit verification code", text: $number, keyboard: .numberPad, contentType: .oneTimeCode)
                        SecureField("New password", text: $password)
                            .padding(.horizontal, 14)
                            .frame(height: 46)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                    }
                }

                if let err = vm.errorMessage {
                    Text(err)
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                if let resetMsg = vm.resetMessage {
                    Text(resetMsg)
                        .font(.bodySmall)
                        .foregroundColor(LipslayPalette.emerald)
                        .multilineTextAlignment(.center)
                }

                LipslayPrimaryButton(title: primaryTitle, enabled: !vm.isBusy, busy: vm.isBusy, action: submit)

                if !vm.forgot && !vm.isRegister && BiometricService.shared.hasSavedBiometricLogin {
                    Button {
                        Task { await signInWithBiometrics() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: BiometricService.shared.biometricIcon)
                                .font(.system(size: 15, weight: .bold))
                            Text("Quick Sign In with \(BiometricService.shared.biometricLabel)")
                                .font(.titleSmall)
                        }
                        .foregroundColor(LipslayPalette.coral)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(LipslayPalette.coral.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isBusy)
                }

                if !vm.forgot {
                    if !vm.isRegister && isPasswordActive {
                        Button(action: {
                            vm.forgot = true
                            vm.resetStep = 1
                            vm.errorMessage = nil
                            vm.resetMessage = nil
                        }) {
                            Text("Forgot password?")
                                .font(.bodySmall.weight(.semibold))
                                .foregroundColor(LipslayPalette.navBlue)
                                .frame(minHeight: 36)
                        }
                    }
                } else {
                    Button(action: {
                        if vm.resetStep == 2 { vm.resetStep = 1; vm.resetMessage = nil; vm.errorMessage = nil }
                        else { vm.forgot = false; vm.resetMessage = nil; vm.errorMessage = nil }
                    }) {
                        Text(vm.resetStep == 2 ? "Back" : "Back to sign in")
                            .font(.bodyMedium).foregroundColor(LipslayPalette.navBlue)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .onAppear {
            if let pending = DeepLinks.referralCode.consume() ?? UserDefaults.standard.string(forKey: "pending_referral_code"),
               !pending.isEmpty,
               referralCode.isEmpty {
                referralCode = pending
                vm.isRegister = true
            }
        }
        .onReceive(DeepLinks.referralCode.$tick) { _ in
            if let code = DeepLinks.referralCode.consume(), !code.isEmpty {
                referralCode = code
                vm.isRegister = true
            }
        }
        .onOpenURL { url in
            _ = DeepLinks.handle(url: url)
        }
        .onChange(of: vm.authenticated) { _, authed in
            if authed {
                awaitingWhatsAppVerify = false
                UserDefaults.standard.removeObject(forKey: "pending_referral_code")
                onGuest()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && awaitingWhatsAppVerify && !vm.simVerifyToken.isEmpty && waPollCount < 8 {
                waPollCount += 1
                Task {
                    let ok = await vm.verifyPhoneOtp(
                        numberE164: resolvedE164(),
                        simVerifyToken: vm.simVerifyToken,
                        name: name,
                        email: fallbackEmail,
                        referralCode: referralCode
                    )
                    if ok {
                        awaitingWhatsAppVerify = false
                        onGuest()
                    }
                }
            }
        }
    }

    // MARK: - Saved Accounts Quick Switcher Strip (`LOCK-202`)

    private var savedAccountsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Saved Accounts — Tap to Sign In")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundColor(LipslayPalette.mute)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(eligibleSavedAccounts) { acct in
                        HStack(spacing: 8) {
                            Button {
                                Task { await quickSignInSavedAccount(acct) }
                            } label: {
                                HStack(spacing: 8) {
                                    ZStack {
                                        Circle()
                                            .fill(LipslayPalette.coral.opacity(0.16))
                                            .frame(width: 30, height: 30)
                                        if switchingAccountId == acct.userId {
                                            ProgressView().scaleEffect(0.65)
                                        } else {
                                            Text(String((acct.name.isEmpty ? "L" : acct.name).prefix(1)).uppercased())
                                                .font(.system(size: 13, weight: .heavy))
                                                .foregroundColor(LipslayPalette.coral)
                                        }
                                    }
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(acct.name)
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundColor(LipslayPalette.ink)
                                            .lineLimit(1)
                                        Text(acct.displaySubtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundColor(LipslayPalette.mute)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(vm.isBusy || switchingAccountId != nil)

                            Button {
                                session.removeSavedAccount(userId: acct.userId)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9.5, weight: .bold))
                                    .foregroundColor(LipslayPalette.mute)
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove saved account \(acct.name)")
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 4)
                        .padding(.vertical, 6)
                        .background(LipslayPalette.surface2)
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .stroke(LipslayPalette.luxeGold.opacity(0.35), lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                }
            }
        }
    }

    @MainActor
    private func quickSignInSavedAccount(_ acct: SavedAccountProfile) async {
        switchingAccountId = acct.userId
        vm.errorMessage = nil
        let ok = await session.switchToSavedAccount(acct, api: AppEnvironment.shared.api)
        switchingAccountId = nil
        if ok {
            vm.authenticated = true
            onGuest()
            return
        }
        // Saved token expired — pre-fill their phone or email for 1-tap OTP re-verify
        if !acct.phone.isEmpty {
            vm.signInMethod = .phoneOtp
            vm.useEmailOtp = false
            applySanitizedPhoneInput(acct.phone)
            vm.resetMessage = "Session expired for \(acct.name). Tap Send OTP Code to reconnect."
        } else if !acct.email.isEmpty {
            vm.signInMethod = .email
            vm.useEmailOtp = true
            identifier = acct.email
            vm.resetMessage = "Session expired for \(acct.name). Tap Send Email OTP to reconnect."
        }
    }

    private func otpInputField(placeholder: String) -> some View {
        TextField(placeholder, text: $otpCode)
            .textFieldStyle(.plain)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .autocapitalization(.none)
            .disableAutocorrection(true)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
            .onChange(of: otpCode) { _, rawVal in
                let digits = String(rawVal.filter(\.isNumber).prefix(6))
                if digits != rawVal {
                    otpCode = digits
                }
                if digits.count == 6 && !vm.isBusy {
                    submit()
                }
            }
    }

    private var passwordInputRow: some View {
        HStack {
            Group {
                if showPassword {
                    field("Password", text: $password)
                } else {
                    SecureField("Password", text: $password)
                        .textFieldStyle(.plain)
                        .textContentType(vm.isRegister ? .newPassword : .password)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }
            }
            Button(action: { showPassword.toggle() }) {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .foregroundColor(LipslayPalette.mute)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(showPassword ? "Hide password" : "Show password")
        }
    }

    private func modeTab(_ title: String, isSignUp: Bool) -> some View {
        let selected = vm.isRegister == isSignUp
        return Button {
            vm.isRegister = isSignUp
            vm.errorMessage = nil
            vm.resetMessage = nil
        } label: {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(selected ? LipslayPalette.ink : LipslayPalette.mute)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(selected ? LipslayPalette.pageBg : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func compactMethodTab(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isSelected ? LipslayPalette.ink : LipslayPalette.mute)
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(isSelected ? LipslayPalette.pageBg : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var phoneInputRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(CountryCode.all, id: \.dial) { c in
                    Button("\(c.flag) \(c.name) (\(c.dial))") {
                        selectedCountry = c
                        number = AuthViewModel.sanitizeLocalPhoneDigits(number, dialCode: c.dial)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selectedCountry.flag).font(.bodyMedium)
                    Text(selectedCountry.dial).font(.bodyMedium)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .foregroundColor(LipslayPalette.ink)
                .padding(.horizontal, 10)
                .frame(height: 46)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
            }
            .accessibilityLabel("Country code \(selectedCountry.name) \(selectedCountry.dial)")

            TextField("Mobile number (e.g. 50 123 4567)", text: $number)
                .textFieldStyle(.plain)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .autocapitalization(.none)
                .disableAutocorrection(true)
                .padding(.horizontal, 14)
                .frame(height: 46)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                .onChange(of: number) { _, newValue in
                    applySanitizedPhoneInput(newValue)
                }
        }
    }

    private func applySanitizedPhoneInput(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Auto-switch country picker if user pasted/autofilled an explicit `+CC...` or `00CC...` number
        if trimmed.hasPrefix("+") || trimmed.hasPrefix("00") {
            let plusForm = trimmed.hasPrefix("+") ? trimmed : "+" + String(trimmed.dropFirst(2))
            if let matchedCountry = CountryCode.all
                .sorted(by: { $0.dial.count > $1.dial.count })
                .first(where: { plusForm.hasPrefix($0.dial) && (plusForm.filter(\.isNumber).count - $0.dial.filter(\.isNumber).count) >= 7 }) {
                if selectedCountry.dial != matchedCountry.dial {
                    selectedCountry = matchedCountry
                }
            }
        }
        let cleaned = AuthViewModel.sanitizeLocalPhoneDigits(trimmed, dialCode: selectedCountry.dial)
        if cleaned != number {
            number = cleaned
        }
    }

    private func field(
        _ placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType = .default,
        contentType: UITextContentType? = nil
    ) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .keyboardType(keyboard)
            .textContentType(contentType)
            .autocapitalization(contentType == .name ? .words : .none)
            .disableAutocorrection(true)
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
    }

    private var primaryTitle: String {
        if vm.isBusy { return "Please wait…" }
        if vm.forgot && vm.resetStep == 2 { return "Reset password" }
        if vm.forgot { return "Send code" }
        if isMobileOtpActive {
            if vm.otpSent {
                return vm.isRegister ? "Verify OTP & Create Account" : "Verify OTP & Sign In"
            }
            return vm.isRegister ? "Send OTP to Create Account" : "Send OTP Code"
        }
        if isEmailOtpActive {
            if vm.emailOtpSent {
                return vm.isRegister ? "Verify Email & Create Account" : "Verify Email Code & Sign In"
            }
            return vm.isRegister ? "Send Email OTP to Sign Up" : "Send Email OTP"
        }
        return vm.isRegister ? "Create Account" : "Sign In"
    }

    private func resolvedE164() -> String {
        let sanitized = AuthViewModel.sanitizeLocalPhoneDigits(number, dialCode: selectedCountry.dial)
        return selectedCountry.dial + sanitized
    }

    private func submit() {
        Task {
            if vm.forgot {
                if vm.resetStep == 1 { await vm.sendForgotCode(email: identifier) }
                else { await vm.resetPassword(email: identifier, code: number, newPassword: password) }
                return
            }

            if isMobileOtpActive {
                if vm.isRegister && name.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
                    vm.errorMessage = "Please enter your full name."
                    return
                }
                let e164 = resolvedE164()
                if !vm.otpSent {
                    let sentOrAutoLoggedIn = await vm.sendPhoneOtp(
                        numberE164: e164,
                        name: name,
                        emailFallback: fallbackEmail,
                        referralCode: referralCode
                    )
                    if sentOrAutoLoggedIn && vm.authenticated {
                        onGuest()
                    }
                } else {
                    let ok = await vm.verifyPhoneOtp(
                        numberE164: e164,
                        code: otpCode,
                        name: name,
                        email: fallbackEmail,
                        referralCode: referralCode
                    )
                    if ok { onGuest() }
                }
                return
            }

            if isEmailOtpActive {
                if vm.isRegister && name.trimmingCharacters(in: .whitespacesAndNewlines).count < 2 {
                    vm.errorMessage = "Please enter your full name."
                    return
                }
                if !vm.emailOtpSent {
                    _ = await vm.sendEmailOtp(email: identifier, name: name, referralCode: referralCode)
                } else {
                    let ok = await vm.verifyEmailOtp(
                        email: identifier,
                        code: otpCode,
                        name: name,
                        referralCode: referralCode
                    )
                    if ok { onGuest() }
                }
                return
            }

            // Password mode (Sign Up or Sign In)
            if vm.isRegister {
                let e164 = resolvedE164()
                let ok = await vm.signup(
                    name: name,
                    email: identifier,
                    password: password,
                    number: e164,
                    referralCode: referralCode
                )
                if ok {
                    BiometricService.shared.saveCredentials(username: identifier, password: password)
                    onGuest()
                }
            } else if vm.signInMethod == .phone {
                let e164 = resolvedE164()
                let ok = await vm.login(username: e164, password: password, numberE164: e164)
                if ok {
                    BiometricService.shared.saveCredentials(username: e164, password: password)
                    onGuest()
                }
            } else {
                let ok = await vm.login(username: identifier, password: password)
                if ok {
                    BiometricService.shared.saveCredentials(username: identifier, password: password)
                    onGuest()
                }
            }
        }
    }

    private func handleAppleSignInResult(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8) else {
                vm.errorMessage = "Unable to read Sign in with Apple token."
                return
            }
            let authCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            let composedName = [credential.fullName?.givenName, credential.fullName?.familyName]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let email = credential.email
            Task {
                let ok = await vm.appleLogin(
                    identityToken: identityToken,
                    authorizationCode: authCode,
                    fullName: composedName.isEmpty ? nil : composedName,
                    email: email,
                    referralCode: referralCode
                )
                if ok { onGuest() }
            }
        case .failure(let error):
            let nsErr = error as NSError
            if nsErr.code != ASAuthorizationError.canceled.rawValue {
                vm.errorMessage = error.localizedDescription
            }
        }
    }

    @MainActor
    private func signInWithBiometrics() async {
        guard let creds = BiometricService.shared.savedCredentials else { return }
        let ok = await BiometricService.shared.authenticate(reason: "Sign in to your Lipslay account")
        guard ok else { return }
        let signedIn: Bool
        if creds.username.hasPrefix("+") {
            signedIn = await vm.login(username: creds.username, password: creds.password, numberE164: creds.username)
        } else {
            signedIn = await vm.login(username: creds.username, password: creds.password)
        }
        if signedIn { onGuest() }
    }

    @MainActor
    private func signInWithGoogle() async {
        if GoogleSignInService.hasValidIOSClientID,
           let presenter = StripeService.topViewController() {
            do {
                let idToken = try await GoogleSignInService.signIn(presenting: presenter)
                let ok = await vm.googleLogin(idToken: idToken, referralCode: referralCode)
                if ok {
                    BiometricService.shared.recordLoginOrActivity()
                    onGuest()
                }
                return
            } catch {
                let nsErr = error as NSError
                // GIDSignInErrorCode.canceled == -5
                if nsErr.code == -5 {
                    return
                }
            }
        }
        // In-app ASWebAuthenticationSession + /auth/google/mobile-poll (zero external browser bounce)
        let ok = await vm.startWebGoogleFallback(referralCode: referralCode)
        if ok {
            BiometricService.shared.recordLoginOrActivity()
            onGuest()
        }
    }
}

struct CountryCode {
    let iso: String
    let name: String
    let dial: String

    var flag: String {
        iso.uppercased().unicodeScalars.reduce(into: "") { result, scalar in
            if let v = UnicodeScalar(127397 + scalar.value) {
                result.unicodeScalars.append(v)
            }
        }
    }

    static let ae = CountryCode(iso: "ae", name: "United Arab Emirates", dial: "+971")
    static let all: [CountryCode] = [
        ae,
        CountryCode(iso: "sa", name: "Saudi Arabia", dial: "+966"),
        CountryCode(iso: "qa", name: "Qatar", dial: "+974"),
        CountryCode(iso: "kw", name: "Kuwait", dial: "+965"),
        CountryCode(iso: "bh", name: "Bahrain", dial: "+973"),
        CountryCode(iso: "om", name: "Oman", dial: "+968"),
        CountryCode(iso: "pk", name: "Pakistan", dial: "+92"),
        CountryCode(iso: "in", name: "India", dial: "+91"),
        CountryCode(iso: "gb", name: "United Kingdom", dial: "+44"),
        CountryCode(iso: "us", name: "United States", dial: "+1")
    ]
}
