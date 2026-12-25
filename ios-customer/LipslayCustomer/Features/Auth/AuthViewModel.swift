import Foundation
import UIKit
import Combine

/// Authentication view model (`LOCK-216` & `LOCK-202` parity with Android `UniversalLoginScreen.kt` + `CustomerApi.kt`):
///  - Default `Mobile OTP (+971)` passwordless Sign In & Sign Up (`/auth/phone/send-otp` & `/auth/phone/verify-otp`)
///  - `<1s` Saved-Account Instant Phone Auto-Login (`tryInstantPhoneAutoLogin`)
///  - Smart Phone Digit Sanitizer (`sanitizeLocalPhoneDigits` stripping pasted `+971`/`00971`/leading `0`)
///  - Passwordless Email OTP Sign In & Sign Up (`/auth/email/send-otp` & `/auth/email/verify-otp`)
///  - Email / Mobile Password login & registration (with `referral_code`)
///  - Google Sign-In (`POST /customerGoogleLogin` + in-app `ASWebAuthenticationSession` + `/auth/google/mobile-poll`)
///  - Sign in with Apple (`POST /v1/auth/apple` — App Store Guideline 4.8 parity)
@MainActor
final class AuthViewModel: ObservableObject {
    private let api: ApiClient
    private let session: SessionStore

    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var isRegister = false
    @Published var signInMethod: SignInMethod = .phoneOtp
    @Published var otpSent = false
    @Published var emailOtpSent = false
    @Published var useEmailOtp = false
    @Published var simVerifyToken = ""
    @Published var whatsappInstantVerifyUrl = ""
    @Published var otpChannelLabel = ""
    @Published var needsEmailFallback = false
    @Published var resendCountdownSec: Int = 0
    @Published var accountExists: Bool? = nil
    @Published var accountFirstName = ""
    @Published var forgot = false
    @Published var resetStep = 1
    @Published var resetMessage: String?
    @Published var authenticated = false

    private var resendTimerTask: Task<Void, Never>?

    enum SignInMethod: String {
        case email
        case phone
        case phoneOtp
    }

    init(api: ApiClient, session: SessionStore) {
        self.api = api
        self.session = session
        self.authenticated = session.isLoggedIn
    }

    // MARK: - Smart Phone Sanitizer (`PhoneE164` parity)

    /// Strips non-digits, international `00`, repeated/pasted country dial codes (`+971971...`),
    /// and trunk leading `0`s (`050...` -> `50...`) so users never accidentally send `+971050...` or `+971971...`.
    nonisolated static func sanitizeLocalPhoneDigits(_ raw: String, dialCode: String) -> String {
        let dialDigits = dialCode.filter(\.isNumber)
        var digits = raw.filter(\.isNumber)
        while digits.hasPrefix("00") && digits.count > 4 {
            digits = String(digits.dropFirst(2))
        }
        while !dialDigits.isEmpty
                && digits.hasPrefix(dialDigits)
                && (digits.count - dialDigits.count) >= 7 {
            digits = String(digits.dropFirst(dialDigits.count))
        }
        while digits.hasPrefix("0") && digits.count > 1 {
            digits = String(digits.dropFirst())
        }
        return digits
    }

    private func startResendCountdown(seconds: Int = 45) {
        resendTimerTask?.cancel()
        resendCountdownSec = seconds
        resendTimerTask = Task { [weak self] in
            var remaining = seconds
            while remaining > 0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                remaining -= 1
                self.resendCountdownSec = max(0, remaining)
            }
        }
    }

    // MARK: - `<1s` Saved-Account Instant Phone Auto-Login (`LOCK-202` / `LOCK-216`)

    /// Checks Keychain-backed `session.switchableAccounts` for a matching last-9-digit non-driver account
    /// and validates its token via `GET /account/me-summary` / `/getprofile` for zero-OTP instant sign-in.
    func tryInstantPhoneAutoLogin(numberE164: String) async -> Bool {
        let digits = numberE164.filter(\.isNumber)
        guard digits.count >= 8 else { return false }
        let tail = digits.count >= 9 ? String(digits.suffix(9)) : digits
        guard let candidate = session.switchableAccounts.first(where: { $0.normalizedLast9Digits == tail }) else {
            return false
        }
        let switched = await session.switchToSavedAccount(candidate, api: api)
        if switched {
            otpSent = false
            resendTimerTask?.cancel()
            resendCountdownSec = 0
            authenticated = true
            resetMessage = "Welcome back, \(session.name)!"
            return true
        }
        return false
    }

    // MARK: - Password Login & Registration

    func login(username: String, password: String, numberE164: String? = nil) async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let identifier = username.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = ["password": password, "username": identifier, "email": identifier]
        if let number = numberE164?.trimmingCharacters(in: .whitespacesAndNewlines), !number.isEmpty {
            payload["number_e164"] = number
            payload["number"] = number
        }
        do {
            let obj = try await api.post("/customerLogin", payload)
            try persistSession(obj)
            authenticated = true
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    func signup(
        name: String,
        email: String,
        password: String,
        number: String,
        referralCode: String = ""
    ) async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        var payload: [String: Any] = [
            "name": name,
            "email": email,
            "password": password,
            "number": number,
            "whatsapp": number
        ]
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }
        do {
            let obj = try await api.post("/customerSignup", payload)
            try persistSession(obj, fallbackName: name)
            authenticated = true
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    // MARK: - Unified Phone OTP Sign In & Sign Up (`LOCK-216` WhatsApp + SMS + SIM Autofill)

    func sendPhoneOtp(
        numberE164: String,
        preferSms: Bool = false,
        name: String = "",
        emailFallback: String = "",
        referralCode: String = ""
    ) async -> Bool {
        let trimmedPhone = numberE164.trimmingCharacters(in: .whitespacesAndNewlines)
        let digitsOnly = trimmedPhone.filter(\.isNumber)
        guard digitsOnly.count >= 8 else {
            errorMessage = "Please enter a valid mobile number."
            return false
        }

        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        // `<1s` zero-OTP fast path if this phone number is already a valid saved account on this iPhone
        if !preferSms && !isRegister {
            if await tryInstantPhoneAutoLogin(numberE164: trimmedPhone) {
                return true
            }
        }

        var payload: [String: Any] = [
            "phone": trimmedPhone,
            "number": trimmedPhone,
            "number_e164": trimmedPhone,
            "platform": "ios"
        ]
        if preferSms { payload["prefer_sms"] = true }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty { payload["name"] = cleanName }
        let cleanEmail = emailFallback.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanEmail.isEmpty && cleanEmail.contains("@") { payload["email"] = cleanEmail }
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }

        let paths = ["/auth/phone/send-otp", "/auth/otp/send", "/v1/auth/otp/send", "/customer-phone-otp/send"]
        var lastError: Error?
        for path in paths {
            do {
                let res = try await api.post(path, payload)
                simVerifyToken = res.string("sim_verify_token")
                whatsappInstantVerifyUrl = res.string("whatsapp_instant_verify_url")
                needsEmailFallback = res.bool("needs_email")
                otpChannelLabel = Self.parseChannelsLabel(from: res, preferSms: preferSms)

                if res.raw != nil, let dict = res.object {
                    if let ex = dict["account_exists"] as? Bool { accountExists = ex }
                    else if let exInt = dict["account_exists"] as? Int { accountExists = exInt != 0 }
                }
                accountFirstName = res.string("account_first_name")
                otpSent = true
                startResendCountdown(seconds: 45)

                let viaSuffix = otpChannelLabel.isEmpty ? "" : " via \(otpChannelLabel)"
                if accountExists == true && !accountFirstName.isEmpty {
                    resetMessage = "Welcome back, \(accountFirstName)! Code sent to \(trimmedPhone)\(viaSuffix)."
                } else {
                    resetMessage = "6-digit code sent to \(trimmedPhone)\(viaSuffix)."
                }
                return true
            } catch {
                lastError = error
            }
        }
        errorMessage = lastError.map { Self.userMessage($0) } ?? "Unable to send OTP code."
        return false
    }

    private static func parseChannelsLabel(from res: LipslayJSON, preferSms: Bool) -> String {
        if let rawArr = res.object?["channels"] as? [Any] {
            let names = rawArr.compactMap { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            let mapped = names.map { ch -> String in
                if ch.contains("whatsapp") || ch == "wa" { return "WhatsApp" }
                if ch.contains("sms") { return "SMS" }
                if ch.contains("email") { return "Email" }
                return ch.capitalized
            }
            let unique = mapped.reduce(into: [String]()) { acc, item in
                if !acc.contains(item) { acc.append(item) }
            }
            if !unique.isEmpty {
                return unique.joined(separator: " + ")
            }
        }
        let chStr = res.string("channel", default: res.string("delivery_channel")).lowercased()
        if chStr.contains("whatsapp") && chStr.contains("sms") { return "WhatsApp + SMS" }
        if chStr.contains("whatsapp") { return "WhatsApp" }
        if chStr.contains("sms") { return "SMS" }
        return preferSms ? "SMS" : ""
    }

    /// Returns `true` when authenticated; returns `false` with `errorMessage == nil` when polling `sim_verify_token` is still pending.
    func verifyPhoneOtp(
        numberE164: String,
        code: String = "",
        simVerifyToken: String? = nil,
        name: String = "",
        email: String = "",
        referralCode: String = ""
    ) async -> Bool {
        let isSimPoll = !(simVerifyToken ?? "").isEmpty && code.isEmpty
        if !isSimPoll {
            isBusy = true
            errorMessage = nil
        }
        defer { if !isSimPoll { isBusy = false } }

        let trimmedPhone = numberE164.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "phone": trimmedPhone,
            "number": trimmedPhone,
            "number_e164": trimmedPhone,
            "platform": "ios"
        ]
        if let st = simVerifyToken, !st.isEmpty {
            payload["sim_verify_token"] = st
        }
        let cleanCode = code.filter(\.isNumber)
        if !cleanCode.isEmpty {
            payload["otp"] = cleanCode
            payload["code"] = cleanCode
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            payload["name"] = cleanName
        }
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !cleanEmail.isEmpty && cleanEmail.contains("@") {
            payload["email"] = cleanEmail
        }
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }

        let paths = ["/auth/phone/verify-otp", "/auth/otp/verify", "/v1/auth/otp/verify", "/customer-phone-otp/verify"]
        var lastError: Error?
        for path in paths {
            do {
                let obj = try await api.post(path, payload)
                if obj.bool("pending") && obj.string("token").isEmpty && obj.string("access_token").isEmpty {
                    return false
                }
                try persistSession(obj, fallbackName: cleanName)
                otpSent = false
                self.simVerifyToken = ""
                self.whatsappInstantVerifyUrl = ""
                self.needsEmailFallback = false
                resendTimerTask?.cancel()
                resendCountdownSec = 0
                authenticated = true
                return true
            } catch {
                lastError = error
            }
        }
        if !isSimPoll {
            errorMessage = lastError.map { Self.userMessage($0) } ?? "Invalid or expired OTP code."
        }
        return false
    }

    // MARK: - Unified Passwordless Email OTP Sign In & Sign Up

    func sendEmailOtp(email: String, name: String = "", referralCode: String = "") async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, clean.contains("@") else {
            errorMessage = "Please enter a valid email address."
            return false
        }
        var payload: [String: Any] = ["email": clean, "platform": "ios"]
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty { payload["name"] = cleanName }
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }
        do {
            let res = try await api.post("/auth/email/send-otp", payload)
            if let dict = res.object, let ex = dict["account_exists"] as? Bool { accountExists = ex }
            accountFirstName = res.string("account_first_name")
            emailOtpSent = true
            startResendCountdown(seconds: 45)
            resetMessage = accountExists == true && !accountFirstName.isEmpty
                ? "Welcome back, \(accountFirstName)! Check \(clean) for your 6-digit code."
                : "6-digit code sent to \(clean)."
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    func verifyEmailOtp(email: String, code: String, name: String = "", referralCode: String = "") async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanCode = code.filter(\.isNumber)
        var payload: [String: Any] = ["email": clean, "code": cleanCode, "otp": cleanCode, "platform": "ios"]
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanName.isEmpty {
            payload["name"] = cleanName
        }
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }
        do {
            let obj = try await api.post("/auth/email/verify-otp", payload)
            try persistSession(obj, fallbackName: cleanName)
            emailOtpSent = false
            resendTimerTask?.cancel()
            resendCountdownSec = 0
            authenticated = true
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    // MARK: - Google (Native + In-App `ASWebAuthenticationSession` Fallback) & Sign in with Apple

    func googleLogin(idToken: String, referralCode: String = "") async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        var payload: [String: Any] = ["id_token": idToken]
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }
        do {
            let obj = try await api.post("/customerGoogleLogin", payload)
            try persistSession(obj)
            authenticated = true
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    func appleLogin(
        identityToken: String,
        authorizationCode: String?,
        fullName: String?,
        email: String?,
        referralCode: String = ""
    ) async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        var payload: [String: Any] = [
            "identity_token": identityToken,
            "id_token": identityToken
        ]
        if let code = authorizationCode, !code.isEmpty {
            payload["authorization_code"] = code
        }
        if let fullName, !fullName.isEmpty {
            payload["name"] = fullName
        }
        if let email, !email.isEmpty {
            payload["email"] = email
        }
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }

        do {
            let obj = try await api.post("/v1/auth/apple", payload)
            try persistSession(obj, fallbackName: fullName ?? "Apple Member")
            authenticated = true
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    /// Runs an in-app `ASWebAuthenticationSession` (`lipslay://` callback) alongside `/auth/google/mobile-poll`
    /// so Google Sign-In & Sign-Up always succeed inside the app even without a native `GIDClientID`.
    func startWebGoogleFallback(referralCode: String = "") async -> Bool {
        isBusy = true
        errorMessage = nil
        defer {
            isBusy = false
            GoogleSignInService.cancelActiveWebOAuthSession()
        }

        let state = "ios_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var comps = URLComponents(string: "\(AppConfig.origin)/auth/google/redirect")
        var queryItems = [
            URLQueryItem(name: "mobile_state", value: state),
            URLQueryItem(name: "platform", value: "ios")
        ]
        if !cleanRef.isEmpty {
            queryItems.append(URLQueryItem(name: "referral_code", value: cleanRef))
        }
        comps?.queryItems = queryItems
        guard let url = comps?.url else {
            errorMessage = "Could not open Google Sign-In."
            return false
        }

        let pollTask = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            for _ in 0..<45 {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if Task.isCancelled { return false }
                if self.session.isLoggedIn {
                    self.authenticated = true
                    GoogleSignInService.cancelActiveWebOAuthSession()
                    return true
                }
                if let obj = try? await self.api.get("/auth/google/mobile-poll?state=\(state)") {
                    let status = obj.string("status").lowercased()
                    if status == "authenticated" || !obj.string("token").isEmpty || !obj.string("access_token").isEmpty {
                        if (try? self.persistSession(obj)) != nil {
                            self.authenticated = true
                            GoogleSignInService.cancelActiveWebOAuthSession()
                            return true
                        }
                    } else if status == "failed" || status == "error" {
                        self.errorMessage = obj.string("message", default: "Google Sign-In could not be completed.")
                        GoogleSignInService.cancelActiveWebOAuthSession()
                        return false
                    }
                }
            }
            return false
        }

        let webResult = await GoogleSignInService.startInAppWebOAuthSession(url: url, callbackScheme: "lipslay")
        pollTask.cancel()

        if session.isLoggedIn {
            authenticated = true
            return true
        }

        switch webResult {
        case .callback(let callbackURL):
            if await consumeCallbackURLToken(callbackURL) {
                return true
            }
            // Final quick poll in case callback carried state without inline token
            if let obj = try? await api.get("/auth/google/mobile-poll?state=\(state)"),
               (!obj.string("token").isEmpty || !obj.string("access_token").isEmpty),
               (try? persistSession(obj)) != nil {
                authenticated = true
                return true
            }
            _ = DeepLinks.handle(url: callbackURL)
            try? await Task.sleep(nanoseconds: 400_000_000)
            if session.isLoggedIn {
                authenticated = true
                return true
            }
            errorMessage = "Could not finalize Google Sign-In. Please try again."
            return false

        case .cancelled:
            // One final check in case mobile-poll completed right as the sheet closed
            if let obj = try? await api.get("/auth/google/mobile-poll?state=\(state)"),
               (!obj.string("token").isEmpty || !obj.string("access_token").isEmpty),
               (try? persistSession(obj)) != nil {
                authenticated = true
                return true
            }
            return session.isLoggedIn

        case .failed(let message):
            if !session.isLoggedIn {
                errorMessage = message
            }
            return session.isLoggedIn
        }
    }

    private func consumeCallbackURLToken(_ callbackURL: URL) async -> Bool {
        let comps = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        let rawToken = comps?.queryItems?.first(where: {
            $0.name == "token" || $0.name == "access_token" || $0.name == "auth_token"
        })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !rawToken.isEmpty else { return false }

        if let user = await api.probeProfile(withBearerToken: rawToken) {
            let uid = user.int("id")
            let isDriver = user.bool("is_driver") || user.string("role").lowercased() == "driver"
            session.save(
                token: rawToken,
                userId: uid,
                name: user.string("name", default: "Lipslay Member"),
                email: user.string("email"),
                phone: user.string("number").isEmpty ? user.string("phone") : user.string("number"),
                avatar: user.string("image").isEmpty ? user.string("avatar", default: user.string("photo")) : user.string("image"),
                role: user.string("role", default: "Customer"),
                isStaff: user.bool("is_staff"),
                isDriver: isDriver
            )
            finalizePostAuthSideEffects(userId: uid)
            authenticated = true
            return true
        }
        return false
    }

    func phoneContinue(numberE164: String, countryIso: String? = nil) async -> String? {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        var payload: [String: Any] = ["number": numberE164, "number_e164": numberE164]
        if let iso = countryIso { payload["number_country_iso"] = iso }
        do {
            let obj = try await api.post("/customer-phone-continue", payload)
            return obj.string("next").isEmpty ? obj.string("step") : obj.string("next")
        } catch {
            errorMessage = Self.userMessage(error)
            return nil
        }
    }

    func sendForgotCode(email: String) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            _ = try await api.post("/passwordReset", ["email": email])
            resetStep = 2
            resetMessage = "Verification code sent to your email."
        } catch {
            errorMessage = Self.userMessage(error)
        }
    }

    func resetPassword(email: String, code: String, newPassword: String) async {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            _ = try await api.post("/passwordReset/confirm", [
                "email": email, "code": code, "new_password": newPassword
            ])
            forgot = false
            resetStep = 1
            resetMessage = nil
        } catch {
            errorMessage = Self.userMessage(error)
        }
    }

    func logout() {
        let outgoingUid = session.userId
        Task { try? await api.post("/logout", [:]) }
        if outgoingUid > 0 {
            // Since `/logout` revokes the current Sanctum token on server, drop only its revoked token
            // while keeping any other saved accounts intact.
            session.removeSavedAccount(userId: outgoingUid)
        }
        BiometricService.shared.unlockedThisSession = false
        RealtimeChatClient.shared.unreadInboxCount = 0
        session.clear()
        authenticated = false
    }

    /// Prepares the auth state to add a second account without revoking the currently signed-in account's server token.
    func prepareForAddingAnotherAccount() {
        errorMessage = nil
        resetMessage = nil
        otpSent = false
        emailOtpSent = false
        needsEmailFallback = false
        resendTimerTask?.cancel()
        resendCountdownSec = 0
        forgot = false
        isRegister = false
        signInMethod = .phoneOtp
        useEmailOtp = false
        authenticated = false
    }

    // MARK: - Helpers

    private func persistSession(_ obj: LipslayJSON, fallbackName: String = "") throws {
        let token = obj.string("token").isEmpty ? obj.string("access_token") : obj.string("token")
        if token.isEmpty { throw ApiError(message: "No token from server", code: 500) }
        let user = obj.json("user")
        let role = obj.string("role").isEmpty ? user.string("role", default: "Customer") : obj.string("role")
        let name = user.string("name", default: fallbackName.isEmpty ? "Lipslay Member" : fallbackName)
        let email = user.string("email")
        let phone = user.string("number").isEmpty ? user.string("phone") : user.string("number")
        let avatar = user.string("image").isEmpty ? user.string("avatar") : user.string("image")
        let isStaff = obj.bool("is_staff", default: user.bool("is_staff"))
        let isDriver = obj.bool("is_driver", default: user.bool("is_driver"))
        let uid = user.int("id")
        session.save(
            token: token,
            userId: uid,
            name: name,
            email: email,
            phone: phone,
            avatar: avatar,
            role: role,
            isStaff: isStaff,
            isDriver: isDriver
        )
        finalizePostAuthSideEffects(userId: uid)
    }

    private func finalizePostAuthSideEffects(userId: Int) {
        BiometricService.shared.unlockedThisSession = true
        BiometricService.shared.recordLoginOrActivity()
        RealtimeChatClient.shared.ensureConnected()
        Task {
            await CustomerContactAutoObserver.shared.onUserAuthenticated(userId: userId)
            try? await api.post("/messenger/link", [:])
            if let fcm = PushService.shared.fcmToken {
                PushService.shared.registerToken(fcm)
            } else if let apns = PushService.shared.apnsHexToken {
                PushService.shared.registerToken(apns)
            }
        }
    }

    static func userMessage(_ error: Error) -> String {
        if let apiError = error as? ApiError { return apiError.message }
        return (error as NSError).localizedDescription
    }
}
