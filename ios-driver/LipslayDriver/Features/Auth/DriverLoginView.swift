import SwiftUI
import UIKit
import AuthenticationServices

private enum DriverAuthGate {
    case signIn
    case apply
    case applied
}

struct DriverLoginView: View {
    @State private var gate: DriverAuthGate = .signIn

    var body: some View {
        NavigationStack {
            ZStack {
                Color(.systemGroupedBackground)
                    .ignoresSafeArea()

                switch gate {
                case .signIn:
                    DriverSignInFormView(
                        onApply: { withAnimation { gate = .apply } }
                    )
                case .apply:
                    DriverApplyFormView(
                        onBack: { withAnimation { gate = .signIn } },
                        onDone: { withAnimation { gate = .applied } }
                    )
                case .applied:
                    DriverAppliedSuccessView(
                        onSignIn: { withAnimation { gate = .signIn } }
                    )
                }
            }
        }
    }
}

private struct DriverBrandHeaderView: View {
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.016, green: 0.184, blue: 0.180),
                                Color(red: 0.059, green: 0.463, blue: 0.431),
                                Color(red: 0.059, green: 0.090, blue: 0.165)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 72, height: 72)
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .stroke(Color(red: 0.961, green: 0.620, blue: 0.043), lineWidth: 2)
                    )
                    .shadow(color: DriverPalette.navBlue.opacity(0.28), radius: 12, y: 5)
                Text("L•DP")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color(red: 0.984, green: 0.749, blue: 0.141))
            }
            Text("Lipslay Driver Partner")
                .font(.system(size: 24, weight: .bold, design: .rounded))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
        }
    }
}

private struct DriverSignInFormView: View {
    @Environment(\.colorScheme) private var colorScheme
    let onApply: () -> Void

    @State private var identifier = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var rememberMe = true
    @State private var hasBiometricSaved = false
    @State private var forgotMode = false
    @State private var resetCode = ""
    @State private var newPassword = ""
    @State private var infoMessage: String?
    @State private var errorMessage: String?
    @State private var isBusy = false
    @State private var showPhoneOtpSheet = false
    @State private var webAuthSession: ASWebAuthenticationSession?
    @State private var googleAuthContextProvider = DriverGoogleAuthPresentationProvider()

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                DriverBrandHeaderView(
                    subtitle: forgotMode
                        ? "Reset your Lipslay Driver Partner password"
                        : "Manage your Lipslay home salon appointments, navigate to clients, and track trip logs"
                )
                .padding(.top, 24)

                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Email or UAE / PK Mobile Number")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        TextField("driver@lipslay.com or 050 123 4567", text: $identifier)
                            .textInputAutocapitalization(.never)
                            .keyboardType(.emailAddress)
                            .autocorrectionDisabled()
                            .padding(13)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    if forgotMode {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Reset Code")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField("Enter 6-digit code", text: $resetCode)
                                .keyboardType(.numberPad)
                                .padding(13)
                                .background(Color(.secondarySystemGroupedBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("New Password")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack {
                                if showPassword {
                                    TextField("New password", text: $newPassword)
                                        .textInputAutocapitalization(.never)
                                } else {
                                    SecureField("New password", text: $newPassword)
                                        .textInputAutocapitalization(.never)
                                }
                                Button {
                                    showPassword.toggle()
                                } label: {
                                    Image(systemName: showPassword ? "eye.slash" : "eye")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(13)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        if let infoMessage {
                            Text(infoMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(DriverPalette.emerald)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(DriverPalette.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        DriverPrimaryButton(
                            title: "Reset Password",
                            icon: "key.fill",
                            isLoading: isBusy,
                            disabled: identifier.trimmingCharacters(in: .whitespaces).isEmpty || resetCode.isEmpty || newPassword.isEmpty,
                            useNavy: true
                        ) {
                            confirmResetPassword()
                        }

                        DriverSecondaryButton(title: "Send Reset Code", icon: "envelope.badge.fill") {
                            sendResetCode()
                        }

                        Button("Back to Sign In") {
                            forgotMode = false
                            errorMessage = nil
                            infoMessage = nil
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DriverPalette.navBlue)
                        .padding(.top, 4)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Password")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack {
                                if showPassword {
                                    TextField("Enter password", text: $password)
                                        .textInputAutocapitalization(.never)
                                } else {
                                    SecureField("Enter password", text: $password)
                                        .textInputAutocapitalization(.never)
                                }
                                Button {
                                    showPassword.toggle()
                                } label: {
                                    Image(systemName: showPassword ? "eye.slash" : "eye")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(13)
                            .background(Color(.secondarySystemGroupedBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }

                        Toggle(isOn: $rememberMe) {
                            Text("Remember me (Unlock with Face ID)")
                                .font(.subheadline)
                        }
                        .tint(DriverPalette.navBlue)
                        .padding(.vertical, 2)

                        if let infoMessage {
                            Text(infoMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(DriverPalette.emerald)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(DriverPalette.danger)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        DriverPrimaryButton(
                            title: "Sign In",
                            icon: "arrow.right.circle.fill",
                            isLoading: isBusy,
                            disabled: identifier.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty,
                            useNavy: true
                        ) {
                            let normalized = DriverPhoneNormalizer.normalize(identifier)
                            performSignIn(userIdentifier: normalized, userPass: password, remember: rememberMe)
                        }

                        SignInWithAppleButton(.signIn) { request in
                            request.requestedScopes = [.fullName, .email]
                        } onCompletion: { result in
                            performAppleSignIn(result)
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .id(colorScheme)
                        .frame(height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        Button {
                            performGoogleSignIn()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "globe")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(DriverPalette.navBlue)
                                Text("Continue with Google")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.primary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Color(.secondarySystemGroupedBackground))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.primary.opacity(0.14), lineWidth: 1)
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .disabled(isBusy)

                        DriverSecondaryButton(
                            title: "Sign in with Phone OTP",
                            icon: "phone.badge.checkmark.fill",
                            tint: DriverPalette.navBlue,
                            disabled: isBusy
                        ) {
                            errorMessage = nil
                            infoMessage = nil
                            showPhoneOtpSheet = true
                        }

                        if hasBiometricSaved {
                            DriverSecondaryButton(
                                title: "Quick Sign In with Face ID",
                                icon: "faceid",
                                tint: DriverPalette.navBlue
                            ) {
                                performBiometricQuickSignIn()
                            }
                        }

                        HStack {
                            Button("Forgot Password?") {
                                forgotMode = true
                                errorMessage = nil
                                infoMessage = nil
                            }
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(DriverPalette.navBlue)

                            Spacer()

                            Button("Apply to Drive") {
                                onApply()
                            }
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(DriverPalette.coral)
                        }
                        .padding(.top, 4)
                    }
                }
                .padding(18)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: .black.opacity(0.04), radius: 10, y: 4)
            }
            .padding(20)
        }
        .onAppear {
            hasBiometricSaved = DriverBiometricAuth.hasSavedBiometricLogin()
        }
        .sheet(isPresented: $showPhoneOtpSheet) {
            DriverPhoneOtpSheetView(rememberMe: rememberMe)
        }
    }

    private func performAppleSignIn(_ result: Result<ASAuthorization, Error>) {
        errorMessage = nil
        infoMessage = nil
        switch result {
        case .failure(let error):
            let nsErr = error as NSError
            if nsErr.domain == ASAuthorizationError.errorDomain,
               nsErr.code == ASAuthorizationError.canceled.rawValue {
                return
            }
            errorMessage = error.localizedDescription

        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8),
                  !identityToken.isEmpty else {
                errorMessage = "Unable to read Apple ID token. Please try again."
                return
            }
            let authCode = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let given = credential.fullName?.givenName ?? ""
            let family = credential.fullName?.familyName ?? ""
            let fullName = "\(given) \(family)".trimmingCharacters(in: .whitespacesAndNewlines)
            let appleEmail = credential.email ?? ""

            isBusy = true
            Task {
                var body: [String: Any] = [
                    "identity_token": identityToken,
                    "id_token": identityToken,
                    "authorization_code": authCode,
                    "apple_id": credential.user,
                    "app_type": "driver",
                    "platform": "ios"
                ]
                if !fullName.isEmpty { body["name"] = fullName }
                if !appleEmail.isEmpty { body["email"] = appleEmail }

                do {
                    let res: DriverJSON
                    do {
                        res = try await DriverApiClient.shared.request("POST", path: "/v1/auth/apple", body: body, withAuth: false)
                    } catch {
                        res = try await DriverApiClient.shared.request("POST", path: "/auth/apple", body: body, withAuth: false)
                    }
                    let dataNode = res.object("data") ?? res
                    let token = res.string(
                        "token",
                        fallback: res.string(
                            "access_token",
                            fallback: dataNode.string("token", fallback: dataNode.string("access_token"))
                        )
                    )
                    await MainActor.run {
                        self.isBusy = false
                        guard !token.isEmpty else {
                            self.errorMessage = res.string("message", fallback: "Apple Sign-In did not return an active driver session.")
                            return
                        }
                        let userObj = res.object("user")
                            ?? dataNode.object("user")
                            ?? DriverJSON([
                                "id": dataNode.int("user_id", fallback: res.int("id")),
                                "name": fullName.isEmpty ? "Lipslay Fleet Driver" : fullName,
                                "email": appleEmail
                            ])
                        DriverSessionStore.shared.saveSession(
                            token: token,
                            user: userObj,
                            root: DriverSessionStore.shared.apiBase,
                            remember: rememberMe
                        )
                    }
                } catch {
                    await MainActor.run {
                        self.isBusy = false
                        if case DriverApiError.message(_, let code) = error, [404, 405, 501].contains(code) {
                            self.errorMessage = "Apple Sign-In is currently unavailable for Driver Partner accounts. Please sign in with Email/Phone & Password or Phone OTP."
                        } else {
                            self.errorMessage = error.localizedDescription
                        }
                    }
                }
            }
        }
    }

    private func performBiometricQuickSignIn() {
        guard let saved = DriverBiometricAuth.loadSavedCredentials() else {
            hasBiometricSaved = false
            return
        }
        errorMessage = nil
        DriverBiometricAuth.authenticate(reason: "Sign in to Lipslay Driver Partner") { ok in
            guard ok else {
                if !DriverBiometricAuth.canEvaluateDeviceAuthentication() {
                    errorMessage = "Device passcode or Face ID / Touch ID is not configured on this device. Please sign in with your password."
                }
                return
            }
            identifier = saved.identifier
            performSignIn(userIdentifier: saved.identifier, userPass: saved.password, remember: true)
        }
    }

    private func performSignIn(userIdentifier: String, userPass: String, remember: Bool) {
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        Task {
            do {
                _ = try await DriverApiClient.shared.login(email: userIdentifier, password: userPass, remember: remember)
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
            await MainActor.run {
                self.isBusy = false
            }
        }
    }

    private func performGoogleSignIn() {
        errorMessage = nil
        infoMessage = nil
        let state = "ios_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
        guard let authURL = URL(string: "https://lipslay.ae/api/auth/google/mobile-start?platform=ios&app=driver&state=\(state)") else {
            errorMessage = "Unable to start Google Sign-In."
            return
        }

        isBusy = true
        let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "lipslaydriver") { callbackURL, error in
            Task { @MainActor in
                self.webAuthSession = nil
                if let error {
                    if let authErr = error as? ASWebAuthenticationSessionError, authErr.code == .canceledLogin {
                        self.isBusy = false
                        return
                    }
                    self.isBusy = false
                    self.errorMessage = error.localizedDescription
                    return
                }
                await self.handleGoogleCallbackURL(callbackURL, state: state)
            }
        }
        session.presentationContextProvider = googleAuthContextProvider
        session.prefersEphemeralWebBrowserSession = false
        self.webAuthSession = session
        if !session.start() {
            self.webAuthSession = nil
            self.isBusy = false
            self.errorMessage = "Could not open Google authentication session."
        }
    }

    private func handleGoogleCallbackURL(_ callbackURL: URL?, state: String) async {
        var params: [String: String] = [:]
        if let callbackURL, let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) {
            for item in comps.queryItems ?? [] {
                if let val = item.value, !val.isEmpty {
                    params[item.name.lowercased()] = val
                }
            }
            if let fragment = comps.fragment, !fragment.isEmpty {
                var fragComps = URLComponents()
                fragComps.query = fragment
                for item in fragComps.queryItems ?? [] {
                    if let val = item.value, !val.isEmpty, params[item.name.lowercased()] == nil {
                        params[item.name.lowercased()] = val
                    }
                }
            }
        }

        if let errMsg = params["error_description"] ?? params["error"] ?? params["message"],
           params["token"] == nil, params["access_token"] == nil {
            self.isBusy = false
            self.errorMessage = errMsg
            return
        }

        let directSessionToken = params["token"] ?? params["sanctum_token"] ?? params["auth_token"] ?? ""
        let googleIdToken = params["id_token"] ?? params["credential"] ?? ""
        let googleAccessToken = params["access_token"] ?? ""
        let googleAuthCode = params["code"] ?? ""
        let googleId = params["google_id"] ?? params["sub"] ?? ""

        if !googleIdToken.isEmpty || !googleAccessToken.isEmpty || !googleAuthCode.isEmpty || !googleId.isEmpty {
            var googlePayload: [String: Any] = [
                "platform": "ios",
                "app": "driver",
                "app_type": "driver",
                "state": params["state"] ?? state
            ]
            if !googleIdToken.isEmpty {
                googlePayload["id_token"] = googleIdToken
                googlePayload["token"] = googleIdToken
            }
            if !googleAccessToken.isEmpty { googlePayload["access_token"] = googleAccessToken }
            if !googleAuthCode.isEmpty { googlePayload["code"] = googleAuthCode }
            if !googleId.isEmpty { googlePayload["google_id"] = googleId }
            if let email = params["email"], !email.isEmpty { googlePayload["email"] = email }
            if let name = params["name"], !name.isEmpty { googlePayload["name"] = name }

            do {
                let res = try await DriverApiClient.shared.request("POST", path: "/driver/google-login", body: googlePayload, withAuth: false)
                let dataNode = res.object("data") ?? res
                let tok = res.string(
                    "token",
                    fallback: res.string("access_token", fallback: dataNode.string("token", fallback: dataNode.string("access_token")))
                )
                if !tok.isEmpty {
                    let userObj = res.object("user")
                        ?? dataNode.object("user")
                        ?? DriverJSON([
                            "id": dataNode.int("user_id", fallback: res.int("id")),
                            "name": dataNode.string("name", fallback: params["name"] ?? "Lipslay Fleet Driver"),
                            "email": dataNode.string("email", fallback: params["email"] ?? "")
                        ])
                    DriverSessionStore.shared.saveSession(
                        token: tok,
                        user: userObj,
                        root: DriverConfig.primaryApiBase,
                        remember: rememberMe
                    )
                    self.isBusy = false
                    return
                }
            } catch {
                if directSessionToken.isEmpty {
                    self.isBusy = false
                    self.errorMessage = error.localizedDescription
                    return
                }
            }
        }

        if !directSessionToken.isEmpty {
            let userObj = DriverJSON([
                "id": Int(params["user_id"] ?? params["id"] ?? "") ?? 0,
                "name": params["name"] ?? "Lipslay Fleet Driver",
                "email": params["email"] ?? "",
                "phone": params["phone"] ?? ""
            ])
            DriverSessionStore.shared.saveSession(
                token: directSessionToken,
                user: userObj,
                root: DriverConfig.primaryApiBase,
                remember: rememberMe
            )
            self.isBusy = false
            return
        }

        let pollState = params["state"] ?? state
        var sawNotFound = false
        for _ in 0..<12 {
            do {
                let res = try await DriverApiClient.shared.request("GET", path: "/auth/google/mobile-poll?state=\(pollState)", withAuth: false)
                let dataNode = res.object("data") ?? res
                let tok = res.string(
                    "token",
                    fallback: res.string(
                        "access_token",
                        fallback: dataNode.string("token", fallback: dataNode.string("access_token"))
                    )
                )
                if !tok.isEmpty {
                    var finalTok = tok
                    var finalUser = res.object("user") ?? dataNode.object("user")
                    let idTok = res.string("id_token", fallback: dataNode.string("id_token"))
                    if !idTok.isEmpty,
                       let exchanged = try? await DriverApiClient.shared.request("POST", path: "/driver/google-login", body: [
                           "id_token": idTok,
                           "token": idTok,
                           "platform": "ios",
                           "app": "driver"
                       ], withAuth: false) {
                        let exData = exchanged.object("data") ?? exchanged
                        let exTok = exchanged.string("token", fallback: exData.string("token"))
                        if !exTok.isEmpty {
                            finalTok = exTok
                            finalUser = exchanged.object("user") ?? exData.object("user") ?? finalUser
                        }
                    }
                    let resolvedUser = finalUser ?? DriverJSON([
                        "id": dataNode.int("user_id", fallback: res.int("id")),
                        "name": dataNode.string("name", fallback: "Lipslay Fleet Driver"),
                        "email": dataNode.string("email")
                    ])
                    DriverSessionStore.shared.saveSession(
                        token: finalTok,
                        user: resolvedUser,
                        root: DriverSessionStore.shared.apiBase,
                        remember: rememberMe
                    )
                    self.isBusy = false
                    return
                }
                let status = res.string("status").lowercased()
                if status == "failed" || status == "error" {
                    self.isBusy = false
                    self.errorMessage = res.string("message", fallback: "Google Sign-In failed.")
                    return
                }
            } catch let DriverApiError.message(_, code) where code == 404 {
                sawNotFound = true
                break
            } catch {
                // Retry next poll interval
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }

        self.isBusy = false
        self.errorMessage = sawNotFound
            ? "Google Sign-In is currently unavailable. Please sign in with Email/Phone & Password or Phone OTP."
            : "Google Sign-In did not return a driver session token."
    }

    private func sendResetCode() {
        let normalized = DriverPhoneNormalizer.normalize(identifier)
        guard !normalized.isEmpty else { return }
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        Task {
            do {
                let res = try await DriverApiClient.shared.request(
                    "POST",
                    path: "/passwordReset",
                    body: ["email": normalized, "phone": normalized],
                    withAuth: false
                )
                await MainActor.run {
                    self.infoMessage = res.string("msg", fallback: "Reset code sent.")
                    self.isBusy = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isBusy = false
                }
            }
        }
    }

    private func confirmResetPassword() {
        let normalized = DriverPhoneNormalizer.normalize(identifier)
        isBusy = true
        errorMessage = nil
        infoMessage = nil
        Task {
            do {
                let res = try await DriverApiClient.shared.request(
                    "POST",
                    path: "/passwordReset/confirm",
                    body: [
                        "email": normalized,
                        "code": resetCode.trimmingCharacters(in: .whitespacesAndNewlines),
                        "new_password": newPassword
                    ],
                    withAuth: false
                )
                await MainActor.run {
                    self.infoMessage = res.string("msg", fallback: "Password updated! Please sign in.")
                    self.forgotMode = false
                    self.password = ""
                    self.resetCode = ""
                    self.newPassword = ""
                    self.isBusy = false
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isBusy = false
                }
            }
        }
    }
}

private struct DriverApplyFormView: View {
    let onBack: () -> Void
    let onDone: () -> Void

    @State private var name = ""
    @State private var phone = ""
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var cityArea = ""
    @State private var vehicleNotes = ""
    @State private var agreeTerms = false
    @State private var errorMessage: String?
    @State private var isBusy = false

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                DriverBrandHeaderView(subtitle: "Apply to join the Lipslay UAE Fleet as a licensed driver")
                    .padding(.top, 16)

                VStack(spacing: 12) {
                    TextField("Full Name", text: $name)
                        .padding(13)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    TextField("Mobile Number (e.g. 050 123 4567 or +971...)", text: $phone)
                        .keyboardType(.phonePad)
                        .padding(13)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    TextField("Email Address", text: $email)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(13)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    HStack {
                        if showPassword {
                            TextField("Create Account Password (min 6 chars)", text: $password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("Create Account Password (min 6 chars)", text: $password)
                                .textInputAutocapitalization(.never)
                        }
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(13)
                    .background(Color(.secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    TextField("City / Area (e.g. Dubai Marina, Business Bay)", text: $cityArea)
                        .padding(13)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    TextField("Vehicle Make, Model, Year & Plate Notes", text: $vehicleNotes, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(13)
                        .background(Color(.secondarySystemGroupedBackground))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Toggle(isOn: $agreeTerms) {
                        Text("I hold a valid UAE driving license and agree to Lipslay Fleet Partner Terms.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .tint(DriverPalette.coral)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(DriverPalette.danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    DriverPrimaryButton(
                        title: "Create Driver Account & Apply",
                        icon: "paperplane.fill",
                        isLoading: isBusy,
                        disabled: name.isEmpty || phone.isEmpty || email.isEmpty || password.isEmpty || cityArea.isEmpty
                    ) {
                        submitApplication()
                    }

                    Button("Back to Sign In") {
                        onBack()
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DriverPalette.navBlue)
                    .padding(.top, 4)
                }
                .padding(18)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 18))
            }
            .padding(20)
        }
    }

    private func submitApplication() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedPhone = DriverPhoneNormalizer.normalize(phone)
        let digits = normalizedPhone.filter { $0.isNumber }
        if !trimmedEmail.contains("@") {
            errorMessage = "Enter a valid email address."
            return
        }
        if digits.count < 8 {
            errorMessage = "Enter a valid mobile number."
            return
        }
        if password.count < 6 {
            errorMessage = "Password must be at least 6 characters."
            return
        }
        if !agreeTerms {
            errorMessage = "Please confirm UAE driving license & terms agreement."
            return
        }

        isBusy = true
        errorMessage = nil
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCity = cityArea.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanVehicle = vehicleNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenPassword = password

        Task {
            do {
                let res = try await DriverApiClient.shared.request(
                    "POST",
                    path: "/driver/apply",
                    body: [
                        "name": cleanName,
                        "phone": normalizedPhone,
                        "email": trimmedEmail,
                        "password": chosenPassword,
                        "password_confirmation": chosenPassword,
                        "city_area": cleanCity,
                        "vehicle_notes": cleanVehicle
                    ],
                    withAuth: false
                )

                // Instant Auto-Login when `/driver/apply` returns a session token
                let dataObj = res.object("data") ?? res
                let token = res.string(
                    "token",
                    fallback: res.string(
                        "access_token",
                        fallback: dataObj.string("token", fallback: dataObj.string("access_token"))
                    )
                )

                await MainActor.run {
                    self.isBusy = false
                    if !token.isEmpty {
                        let userObj = res.object("user")
                            ?? dataObj.object("user")
                            ?? DriverJSON([
                                "id": dataObj.int("user_id", fallback: res.int("id")),
                                "name": cleanName,
                                "email": trimmedEmail,
                                "phone": normalizedPhone,
                                "vehicle_info": cleanVehicle
                            ])
                        DriverBiometricAuth.saveCredentials(identifier: trimmedEmail, password: chosenPassword)
                        DriverBiometricAuth.recordLoginOrActivity()
                        DriverSessionStore.shared.saveSession(
                            token: token,
                            user: userObj,
                            root: DriverSessionStore.shared.apiBase,
                            remember: true
                        )
                    } else {
                        onDone()
                    }
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                    self.isBusy = false
                }
            }
        }
    }
}

private struct DriverAppliedSuccessView: View {
    let onSignIn: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(DriverPalette.emerald)
            Text("Application Received!")
                .font(.title2.bold())
            Text("Our UAE Fleet Operations team will review your driver application and contact you shortly.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            DriverPrimaryButton(title: "Back to Sign In", icon: "arrow.left", useNavy: true) {
                onSignIn()
            }
            .padding(.horizontal, 32)
            Spacer()
        }
    }
}

private final class DriverGoogleAuthPresentationProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        for scene in UIApplication.shared.connectedScenes {
            if let windowScene = scene as? UIWindowScene,
               let keyWindow = windowScene.windows.first(where: { $0.isKeyWindow }) ?? windowScene.windows.first {
                return keyWindow
            }
        }
        return ASPresentationAnchor()
    }
}

private struct DriverPhoneOtpSheetView: View {
    let rememberMe: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var phone = ""
    @State private var otpCode = ""
    @State private var otpSent = false
    @State private var isBusy = false
    @State private var infoMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Mobile Number") {
                    TextField("050 123 4567 or +971501234567", text: $phone)
                        .keyboardType(.phonePad)
                        .disabled(otpSent && isBusy)
                }

                if otpSent {
                    Section("Verification Code") {
                        TextField("Enter OTP code", text: $otpCode)
                            .keyboardType(.numberPad)
                    }
                }

                if let infoMessage {
                    Section {
                        Text(infoMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(DriverPalette.emerald)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(DriverPalette.danger)
                    }
                }

                Section {
                    if !otpSent {
                        DriverPrimaryButton(
                            title: "Send OTP Code",
                            icon: "paperplane.fill",
                            isLoading: isBusy,
                            disabled: phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            useNavy: true
                        ) {
                            sendOtp()
                        }
                    } else {
                        DriverPrimaryButton(
                            title: "Verify & Sign In",
                            icon: "checkmark.shield.fill",
                            isLoading: isBusy,
                            disabled: otpCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            useNavy: true
                        ) {
                            verifyOtp()
                        }

                        DriverSecondaryButton(
                            title: "Resend OTP Code",
                            icon: "arrow.clockwise",
                            tint: DriverPalette.navBlue,
                            disabled: isBusy
                        ) {
                            sendOtp()
                        }
                    }
                }
            }
            .navigationTitle("Phone OTP Sign-In")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func sendOtp() {
        let normalized = DriverPhoneNormalizer.normalize(phone)
        let digits = normalized.filter { $0.isNumber }
        guard digits.count >= 8 else {
            errorMessage = "Enter a valid UAE or international mobile number."
            return
        }
        isBusy = true
        errorMessage = nil
        infoMessage = nil

        let body: [String: Any] = [
            "phone": normalized,
            "number": normalized,
            "number_e164": normalized,
            "app_type": "driver",
            "platform": "ios"
        ]

        Task {
            var lastError: Error?
            var succeeded = false
            var serverMsg = "OTP code sent to \(normalized)."
            for path in ["/auth/phone/send-otp", "/v1/auth/otp/send"] {
                do {
                    let res = try await DriverApiClient.shared.request("POST", path: path, body: body, withAuth: false)
                    let m = res.string("message", fallback: res.string("msg"))
                    if !m.isEmpty { serverMsg = m }
                    succeeded = true
                    break
                } catch {
                    lastError = error
                }
            }

            await MainActor.run {
                self.isBusy = false
                if succeeded {
                    self.otpSent = true
                    self.infoMessage = serverMsg
                } else {
                    self.errorMessage = lastError?.localizedDescription ?? "Unable to send OTP code."
                }
            }
        }
    }

    private func verifyOtp() {
        let normalized = DriverPhoneNormalizer.normalize(phone)
        let cleanOtp = otpCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanOtp.isEmpty else {
            errorMessage = "Enter the verification code."
            return
        }
        isBusy = true
        errorMessage = nil
        infoMessage = nil

        let body: [String: Any] = [
            "phone": normalized,
            "number": normalized,
            "number_e164": normalized,
            "otp": cleanOtp,
            "code": cleanOtp,
            "app_type": "driver",
            "platform": "ios"
        ]

        Task {
            var lastError: Error?
            var verifiedRes: DriverJSON?
            for path in ["/auth/phone/verify-otp", "/v1/auth/otp/verify"] {
                do {
                    let res = try await DriverApiClient.shared.request("POST", path: path, body: body, withAuth: false)
                    verifiedRes = res
                    break
                } catch {
                    lastError = error
                }
            }

            await MainActor.run {
                self.isBusy = false
                guard let res = verifiedRes else {
                    self.errorMessage = lastError?.localizedDescription ?? "Invalid or expired OTP code."
                    return
                }
                let dataNode = res.object("data") ?? res
                let token = res.string(
                    "token",
                    fallback: res.string(
                        "access_token",
                        fallback: dataNode.string("token", fallback: dataNode.string("access_token"))
                    )
                )
                guard !token.isEmpty else {
                    self.errorMessage = res.string("message", fallback: "OTP verification did not return a driver session.")
                    return
                }
                let userObj = res.object("user")
                    ?? dataNode.object("user")
                    ?? DriverJSON([
                        "id": dataNode.int("user_id", fallback: res.int("id")),
                        "name": dataNode.string("name", fallback: "Lipslay Fleet Driver"),
                        "phone": normalized
                    ])
                DriverSessionStore.shared.saveSession(
                    token: token,
                    user: userObj,
                    root: DriverSessionStore.shared.apiBase,
                    remember: rememberMe
                )
                dismiss()
            }
        }
    }
}
