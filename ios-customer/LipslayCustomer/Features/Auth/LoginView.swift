import SwiftUI
import AuthenticationServices
import UIKit

/// Login / register screen (`LoginScreen.kt` + Apple Guideline 4.8 Parity):
///  - Email / Mobile Password / **Phone OTP** (`/auth/otp/send` & `/auth/otp/verify`)
///  - **Sign in with Apple** (`SignInWithAppleButton`)
///  - **Continue with Google** (`GoogleSignInService` + Web OAuth fallback)
///  - **Referral / Invite Code** input on Sign Up & Phone OTP
///  - `.onOpenURL` deep-link token handling (`lipslay://auth?token=...`)
struct LoginView: View {
    @ObservedObject private var vm: AuthViewModel
    let onGuest: () -> Void

    @State private var identifier = ""
    @State private var password = ""
    @State private var name = ""
    @State private var number = ""
    @State private var otpCode = ""
    @State private var referralCode = ""
    @State private var showPassword = false
    @State private var selectedCountry = CountryCode.ae
    @State private var awaitingWhatsAppVerify = false
    @State private var waPollCount = 0
    @Environment(\.scenePhase) private var scenePhase

    init(vm: AuthViewModel, onGuest: @escaping () -> Void) {
        self.vm = vm
        self.onGuest = onGuest
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Circle()
                        .fill(LipslayGradients.coralCta)
                        .frame(width: 68, height: 68)
                        .overlay(
                            Text("L")
                                .font(.system(size: 30, weight: .bold))
                                .foregroundColor(.white)
                        )
                        .shadow(color: LipslayPalette.coral.opacity(0.3), radius: 10, y: 4)
                    Text("Lipslay")
                        .font(.headlineLarge)
                        .foregroundColor(LipslayPalette.ink)
                    Text(vm.isRegister ? "Create your luxury salon & home services account" : "Welcome back to Lipslay UAE")
                        .font(.bodyMedium)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                // 1-Tap Social Sign-In at Top (v1.4.92 Parity: Continue with Google + Sign in with Apple)
                if !vm.forgot {
                    VStack(spacing: 10) {
                        Text("1-tap instant Sign In & New Account • No password needed")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.mute)
                            .multilineTextAlignment(.center)

                        Button {
                            Task { await signInWithGoogle() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "globe")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(LipslayPalette.navBlue)
                                Text("Continue with Google")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(LipslayPalette.ink)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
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
                        .signInWithAppleButtonStyle(.black)
                        .frame(height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }

                    HStack {
                        Rectangle().fill(LipslayPalette.border).frame(height: 1)
                        Text("OR")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(LipslayPalette.mute)
                        Rectangle().fill(LipslayPalette.border).frame(height: 1)
                    }
                    .padding(.vertical, 2)
                }

                // Segmented Email vs Mobile Password vs Phone OTP switcher
                if !vm.forgot && !vm.isRegister {
                    HStack(spacing: 0) {
                        methodTab("Email", method: .email)
                        methodTab("Mobile", method: .phone)
                        methodTab("Phone OTP", method: .phoneOtp)
                    }
                    .padding(4)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }

                if !vm.forgot {
                    if vm.isRegister {
                        field("Full name", text: $name)
                        field("Email address", text: $identifier, keyboard: .emailAddress)
                        phoneInputRow
                        passwordInputRow
                        field("Referral / Invite Code (Optional, e.g. VIP30)", text: $referralCode)
                    } else if vm.signInMethod == .phoneOtp {
                        phoneInputRow
                        if let exists = vm.accountExists, vm.otpSent {
                            Text(
                                exists
                                    ? (vm.accountFirstName.isEmpty ? "Welcome back! Enter your code or verify via WhatsApp." : "Welcome back, \(vm.accountFirstName)!")
                                    : "New account will be created automatically — no password needed."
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
                            TextField("6-digit OTP verification code", text: $otpCode)
                                .textFieldStyle(.plain)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                                .padding(.horizontal, 16)
                                .frame(height: 50)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                            Button {
                                Task { _ = await vm.sendPhoneOtp(numberE164: resolvedE164(), preferSms: true) }
                            } label: {
                                Text("Resend via SMS instead")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(LipslayPalette.navBlue)
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                        field("Referral Code (Optional for new accounts)", text: $referralCode)
                    } else if vm.signInMethod == .email {
                        field("Email or mobile number", text: $identifier, keyboard: .emailAddress)
                        if vm.useEmailOtp {
                            if vm.emailOtpSent {
                                TextField("6-digit email verification code", text: $otpCode)
                                    .textFieldStyle(.plain)
                                    .keyboardType(.numberPad)
                                    .textContentType(.oneTimeCode)
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                                    .padding(.horizontal, 16)
                                    .frame(height: 50)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                            }
                            Button {
                                vm.useEmailOtp = false
                                vm.emailOtpSent = false
                                vm.errorMessage = nil
                                vm.resetMessage = nil
                            } label: {
                                Text("Use password instead")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(LipslayPalette.navBlue)
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            passwordInputRow
                            Button {
                                vm.useEmailOtp = true
                                vm.emailOtpSent = false
                                vm.errorMessage = nil
                                vm.resetMessage = nil
                            } label: {
                                Text("Sign in with Email OTP (No Password)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(LipslayPalette.emerald)
                            }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    } else {
                        phoneInputRow
                        passwordInputRow
                    }
                } else {
                    if vm.resetStep == 1 {
                        field("Enter your account email", text: $identifier, keyboard: .emailAddress)
                    } else {
                        field("6-digit verification code", text: $number, keyboard: .numberPad)
                        SecureField("New password", text: $password)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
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
                }

                LipslayPrimaryButton(title: primaryTitle, enabled: !vm.isBusy, busy: vm.isBusy, action: submit)

                if !vm.forgot && !vm.isRegister && BiometricService.shared.hasSavedBiometricLogin {
                    Button {
                        Task { await signInWithBiometrics() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: BiometricService.shared.biometricIcon)
                                .font(.system(size: 16, weight: .bold))
                            Text("Quick Sign In with \(BiometricService.shared.biometricLabel)")
                                .font(.titleSmall)
                        }
                        .foregroundColor(LipslayPalette.coral)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                        .background(LipslayPalette.coral.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.isBusy)
                }

                if !vm.forgot {
                    LipslayOutlineButton(title: "Continue Browsing as Guest", enabled: !vm.isBusy) {
                        onGuest()
                    }

                    Button(action: {
                        vm.isRegister.toggle()
                        vm.errorMessage = nil
                        vm.resetMessage = nil
                    }) {
                        Text(vm.isRegister ? "Have an account? Sign in" : "New here? Create account")
                            .font(.bodyMedium).foregroundColor(LipslayPalette.navBlue)
                    }

                    if !vm.isRegister && vm.signInMethod != .phoneOtp {
                        Button(action: { vm.forgot = true; vm.resetStep = 1; vm.errorMessage = nil; vm.resetMessage = nil }) {
                            Text("Forgot password?").font(.bodyMedium).foregroundColor(LipslayPalette.navBlue)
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
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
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
                    let ok = await vm.verifyPhoneOtp(numberE164: resolvedE164(), simVerifyToken: vm.simVerifyToken, referralCode: referralCode)
                    if ok {
                        awaitingWhatsAppVerify = false
                        onGuest()
                    }
                }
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
                        .padding(.horizontal, 16)
                        .frame(height: 50)
                        .background(LipslayPalette.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                }
            }
            Button(action: { showPassword.toggle() }) {
                Image(systemName: showPassword ? "eye.slash" : "eye")
                    .foregroundColor(LipslayPalette.mute)
            }
            .padding(.trailing, 12)
        }
    }

    private func methodTab(_ title: String, method: AuthViewModel.SignInMethod) -> some View {
        let selected = vm.signInMethod == method
        return Button {
            vm.signInMethod = method
            vm.otpSent = false
            vm.errorMessage = nil
            vm.resetMessage = nil
        } label: {
            Text(title)
                .font(.labelLarge)
                .foregroundColor(selected ? LipslayPalette.ink : LipslayPalette.mute)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(selected ? LipslayPalette.pageBg : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var phoneInputRow: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(CountryCode.all, id: \.dial) { c in
                    Button("\(c.flag) \(c.name) (\(c.dial))") { selectedCountry = c }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(selectedCountry.flag).font(.bodyMedium)
                    Text(selectedCountry.dial).font(.bodyMedium)
                    Image(systemName: "chevron.down").font(.caption)
                }
                .foregroundColor(LipslayPalette.ink)
                .padding(.horizontal, 12)
                .frame(height: 50)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
            }
            field("Mobile number", text: $number, keyboard: .phonePad)
        }
    }

    private func field(_ placeholder: String, text: Binding<String>, keyboard: UIKeyboardType = .default) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.plain)
            .keyboardType(keyboard)
            .autocapitalization(.none)
            .disableAutocorrection(true)
            .padding(.horizontal, 16)
            .frame(height: 50)
            .background(LipslayPalette.surface2)
            .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
    }

    private var primaryTitle: String {
        if vm.isBusy { return "Please wait…" }
        if vm.forgot && vm.resetStep == 2 { return "Reset password" }
        if vm.forgot { return "Send code" }
        if vm.isRegister { return "Create Account" }
        if vm.signInMethod == .phoneOtp {
            return vm.otpSent ? "Verify OTP & Sign In" : "Send OTP Code"
        }
        if vm.signInMethod == .email && vm.useEmailOtp {
            return vm.emailOtpSent ? "Verify Email Code & Sign In" : "Send Email OTP"
        }
        return "Sign In"
    }

    private func resolvedE164() -> String {
        let clean = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let localNum = String(clean.drop(while: { $0 == "0" }))
        return clean.hasPrefix("+") ? clean : (selectedCountry.dial + localNum)
    }

    private func submit() {
        Task {
            if vm.forgot {
                if vm.resetStep == 1 { await vm.sendForgotCode(email: identifier) }
                else { await vm.resetPassword(email: identifier, code: number, newPassword: password) }
                return
            }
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
            } else if vm.signInMethod == .phoneOtp {
                let e164 = resolvedE164()
                if !vm.otpSent {
                    _ = await vm.sendPhoneOtp(numberE164: e164)
                } else {
                    let ok = await vm.verifyPhoneOtp(numberE164: e164, code: otpCode, referralCode: referralCode)
                    if ok { onGuest() }
                }
            } else if vm.signInMethod == .phone {
                let e164 = resolvedE164()
                let ok = await vm.login(username: e164, password: password, numberE164: e164)
                if ok {
                    BiometricService.shared.saveCredentials(username: e164, password: password)
                    onGuest()
                }
            } else if vm.signInMethod == .email && vm.useEmailOtp {
                if !vm.emailOtpSent {
                    _ = await vm.sendEmailOtp(email: identifier)
                } else {
                    let ok = await vm.verifyEmailOtp(email: identifier, code: otpCode, referralCode: referralCode)
                    if ok { onGuest() }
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
        // v1.4.96 parity: strictly native in-app Google Sign-In for Customer App (no external browser redirect).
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
                vm.errorMessage = "Google Sign-In cancelled or unavailable. Try Email/Phone OTP above."
                return
            }
        }
        vm.errorMessage = "Native Google Sign-In is unavailable on this build. Use Sign in with Apple or Phone/Email OTP above."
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
