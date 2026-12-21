import Foundation
import UIKit
import Combine

/// Authentication view model:
///  - Email / Mobile Password login & registration (with `referral_code`)
///  - Phone OTP (`/auth/otp/send` & `/auth/otp/verify`)
///  - Google Sign-In (`POST /customerGoogleLogin` + Web OAuth fallback)
///  - Sign in with Apple (`POST /customerAppleLogin` — App Store Guideline 4.8 parity)
@MainActor
final class AuthViewModel: ObservableObject {
    private let api: ApiClient
    private let session: SessionStore

    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var isRegister = false
    @Published var signInMethod: SignInMethod = .email
    @Published var otpSent = false
    @Published var emailOtpSent = false
    @Published var useEmailOtp = false
    @Published var simVerifyToken = ""
    @Published var whatsappInstantVerifyUrl = ""
    @Published var accountExists: Bool? = nil
    @Published var accountFirstName = ""
    @Published var forgot = false
    @Published var resetStep = 1
    @Published var resetMessage: String?
    @Published var authenticated = false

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

    // MARK: - Phone OTP Login / Signup (v1.4.95/v1.4.96 WhatsApp SIM Loopback + SMS AutoFill)

    func sendPhoneOtp(numberE164: String, preferSms: Bool = false) async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        var payload: [String: Any] = ["phone": numberE164, "number": numberE164, "number_e164": numberE164]
        if preferSms { payload["prefer_sms"] = true }
        let paths = ["/auth/phone/send-otp", "/auth/otp/send", "/v1/auth/otp/send", "/customer-phone-otp/send"]
        var lastError: Error?
        for path in paths {
            do {
                let res = try await api.post(path, payload)
                simVerifyToken = res.string("sim_verify_token")
                whatsappInstantVerifyUrl = res.string("whatsapp_instant_verify_url")
                if res.raw != nil, let dict = res.object {
                    if let ex = dict["account_exists"] as? Bool { accountExists = ex }
                    else if let exInt = dict["account_exists"] as? Int { accountExists = exInt != 0 }
                }
                accountFirstName = res.string("account_first_name")
                otpSent = true
                if accountExists == true && !accountFirstName.isEmpty {
                    resetMessage = "Welcome back, \(accountFirstName)! Code sent to \(numberE164)."
                } else {
                    resetMessage = "Verification code sent to \(numberE164)."
                }
                return true
            } catch {
                lastError = error
            }
        }
        errorMessage = lastError.map { Self.userMessage($0) } ?? "Unable to send OTP code."
        return false
    }

    /// Returns `true` when authenticated; returns `false` with `errorMessage == nil` when polling `sim_verify_token` is still pending.
    func verifyPhoneOtp(numberE164: String, code: String = "", simVerifyToken: String? = nil, referralCode: String = "") async -> Bool {
        let isSimPoll = !(simVerifyToken ?? "").isEmpty && code.isEmpty
        if !isSimPoll {
            isBusy = true
            errorMessage = nil
        }
        defer { if !isSimPoll { isBusy = false } }
        var payload: [String: Any] = [
            "phone": numberE164,
            "number": numberE164,
            "number_e164": numberE164
        ]
        if let st = simVerifyToken, !st.isEmpty {
            payload["sim_verify_token"] = st
        }
        if !code.isEmpty {
            payload["otp"] = code
            payload["code"] = code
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
                try persistSession(obj)
                otpSent = false
                self.simVerifyToken = ""
                self.whatsappInstantVerifyUrl = ""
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

    // MARK: - Passwordless Email OTP (v1.4.96 Parity)

    func sendEmailOtp(email: String) async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, clean.contains("@") else {
            errorMessage = "Please enter a valid email address."
            return false
        }
        do {
            let res = try await api.post("/auth/email/send-otp", ["email": clean])
            if let dict = res.object, let ex = dict["account_exists"] as? Bool { accountExists = ex }
            accountFirstName = res.string("account_first_name")
            emailOtpSent = true
            resetMessage = accountExists == true && !accountFirstName.isEmpty
                ? "Welcome back, \(accountFirstName)! Check \(clean) for your 6-digit code."
                : "6-digit sign-in code sent to \(clean)."
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    func verifyEmailOtp(email: String, code: String, referralCode: String = "") async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        let clean = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var payload: [String: Any] = ["email": clean, "code": code, "otp": code]
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
            payload["invite_code"] = cleanRef
        }
        do {
            let obj = try await api.post("/auth/email/verify-otp", payload)
            try persistSession(obj)
            emailOtpSent = false
            authenticated = true
            return true
        } catch {
            errorMessage = Self.userMessage(error)
            return false
        }
    }

    // MARK: - Google & Sign in with Apple

    func googleLogin(idToken: String, referralCode: String = "") async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        var payload: [String: Any] = ["id_token": idToken]
        let cleanRef = referralCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !cleanRef.isEmpty {
            payload["referral_code"] = cleanRef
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

    func startWebGoogleFallback() async -> Bool {
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }

        let state = "ios_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let webUrlString = "\(AppConfig.origin)/auth/google/redirect?mobile_state=\(state)&platform=ios"
        guard let url = URL(string: webUrlString) else {
            errorMessage = "Could not open Google Sign-In."
            return false
        }
        await UIApplication.shared.open(url)

        for _ in 0..<45 {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if session.isLoggedIn {
                authenticated = true
                return true
            }
            if let obj = try? await api.get("/auth/google/mobile-poll?state=\(state)") {
                let status = obj.string("status").lowercased()
                if status == "authenticated" || !obj.string("token").isEmpty || !obj.string("access_token").isEmpty {
                    if (try? persistSession(obj)) != nil {
                        authenticated = true
                        return true
                    }
                } else if status == "failed" || status == "error" {
                    errorMessage = obj.string("message", default: "Google Sign-In was cancelled.")
                    return false
                }
            }
        }
        errorMessage = "Google Sign-In timed out. Please try again."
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
        Task { try? await api.post("/logout", [:]) }
        BiometricService.shared.unlockedThisSession = false
        RealtimeChatClient.shared.unreadInboxCount = 0
        session.clear()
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
        session.save(
            token: token,
            userId: user.int("id"),
            name: name,
            email: email,
            phone: phone,
            avatar: avatar,
            role: role,
            isStaff: isStaff,
            isDriver: isDriver
        )
        BiometricService.shared.unlockedThisSession = true
        BiometricService.shared.recordLoginOrActivity()
        RealtimeChatClient.shared.ensureConnected()
        Task {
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
