import SwiftUI
import Foundation
import LocalAuthentication
import Security

/// Biometric Face ID / Touch ID / Passcode manager with 1-hour keep-alive window
/// and graceful Passcode + Credential Re-Auth fallback (`UniversalBiometricHelper.kt` parity).
@MainActor
final class BiometricService: ObservableObject {
    static let shared = BiometricService()

    private let d = UserDefaults.standard
    private let enabledKey = "lipslay_biometric_enabled"
    private let lastActivityKey = "lipslay_last_activity_ts"
    private let savedUserKey = "lipslay_biometric_username"
    private let legacySavedPassKey = "lipslay_biometric_password"
    private let keychainService = "com.lipslay.Customerapp.biometrics"
    private let keychainAccount = "biometric_password"

    @Published var isBiometricEnabled: Bool {
        didSet {
            d.set(isBiometricEnabled, forKey: enabledKey)
            if isBiometricEnabled {
                unlockedThisSession = true
                recordLoginOrActivity()
            }
        }
    }

    @Published var unlockedThisSession: Bool = false

    private init() {
        self.isBiometricEnabled = d.bool(forKey: enabledKey)
        if let legacyPass = d.string(forKey: legacySavedPassKey), !legacyPass.isEmpty {
            Self.savePasswordToKeychain(legacyPass, service: keychainService, account: keychainAccount)
            d.removeObject(forKey: legacySavedPassKey)
        } else if d.object(forKey: legacySavedPassKey) != nil {
            d.removeObject(forKey: legacySavedPassKey)
        }
    }

    var canAuthenticate: Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
            || context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error)
    }

    var biometricLabel: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        default: return "Passcode"
        }
    }

    var biometricIcon: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "faceid"
        case .touchID: return "touchid"
        default: return "lock.shield.fill"
        }
    }

    func recordLoginOrActivity() {
        d.set(Date().timeIntervalSince1970, forKey: lastActivityKey)
    }

    var isWithinOneHourKeepAlive: Bool {
        let ts = d.double(forKey: lastActivityKey)
        guard ts > 0 else { return false }
        return (Date().timeIntervalSince1970 - ts) < 3600
    }

    func saveCredentials(username: String, password: String) {
        let u = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty, !password.isEmpty else { return }
        d.set(u, forKey: savedUserKey)
        d.removeObject(forKey: legacySavedPassKey)
        Self.savePasswordToKeychain(password, service: keychainService, account: keychainAccount)
        unlockedThisSession = true
        recordLoginOrActivity()
    }

    func clearCredentials() {
        d.removeObject(forKey: savedUserKey)
        d.removeObject(forKey: legacySavedPassKey)
        Self.deletePasswordFromKeychain(service: keychainService, account: keychainAccount)
    }

    var savedCredentials: (username: String, password: String)? {
        guard let u = d.string(forKey: savedUserKey), !u.isEmpty,
              let p = Self.readPasswordFromKeychain(service: keychainService, account: keychainAccount), !p.isEmpty else {
            return nil
        }
        return (u, p)
    }

    private static func savePasswordToKeychain(_ password: String, service: String, account: String) {
        guard let data = password.data(using: .utf8) else { return }
        deletePasswordFromKeychain(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readPasswordFromKeychain(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private static func deletePasswordFromKeychain(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    var hasSavedBiometricLogin: Bool {
        savedCredentials != nil && canAuthenticate
    }

    /// Evaluates Face ID / Touch ID first, falling back gracefully to Device Passcode (`.deviceOwnerAuthentication`)
    /// if biometrics are locked out, unavailable, or user taps "Enter Passcode".
    func authenticate(reason: String = "Unlock your Lipslay account") async -> Bool {
        let bioContext = LAContext()
        bioContext.localizedFallbackTitle = "Use Passcode"
        bioContext.localizedCancelTitle = "Cancel"
        var bioError: NSError?

        if bioContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &bioError) {
            let (bioOk, evalErr) = await withCheckedContinuation { (cont: CheckedContinuation<(Bool, Error?), Never>) in
                bioContext.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, err in
                    cont.resume(returning: (success, err))
                }
            }
            if bioOk {
                unlockedThisSession = true
                recordLoginOrActivity()
                return true
            }
            if let laErr = evalErr as? LAError, laErr.code == .userCancel || laErr.code == .systemCancel || laErr.code == .appCancel {
                return false
            }
        }

        // Fallback to Device Passcode (`.deviceOwnerAuthentication`)
        let passcodeContext = LAContext()
        passcodeContext.localizedCancelTitle = "Cancel"
        var passError: NSError?
        guard passcodeContext.canEvaluatePolicy(.deviceOwnerAuthentication, error: &passError) else {
            return false
        }
        let passOk = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            passcodeContext.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                cont.resume(returning: success)
            }
        }
        if passOk {
            unlockedThisSession = true
            recordLoginOrActivity()
        }
        return passOk
    }
}

/// Lock screen presented when Biometric Security is enabled and the 1-hour keep-alive has elapsed.
struct CustomerBiometricLockView: View {
    @ObservedObject private var biometric = BiometricService.shared
    @State private var isUnlocking = false
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            ZStack {
                Circle()
                    .fill(LipslayGradients.coralCta)
                    .frame(width: 88, height: 88)
                    .shadow(color: LipslayPalette.coral.opacity(0.35), radius: 14, y: 6)
                Image(systemName: biometric.biometricIcon)
                    .font(.system(size: 38, weight: .semibold))
                    .foregroundColor(.white)
            }

            VStack(spacing: 8) {
                Text("Lipslay Security Lock")
                    .font(.headlineMedium)
                    .foregroundColor(LipslayPalette.ink)
                Text("Confirm with \(biometric.biometricLabel) or Passcode to access your bookings, wallet, and private chats.")
                    .font(.bodyMedium)
                    .foregroundColor(LipslayPalette.mute)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            if let err = errorText {
                Text(err)
                    .font(.bodySmall)
                    .foregroundColor(LipslayPalette.danger)
            }

            LipslayPrimaryButton(
                title: "Unlock with \(biometric.biometricLabel)",
                icon: biometric.biometricIcon,
                busy: isUnlocking
            ) {
                Task { await triggerUnlock() }
            }
            .padding(.horizontal, 32)

            Button {
                AppEnvironment.shared.auth.logout()
                DeepLinks.loginGate.stash(true)
            } label: {
                Text("Sign in with password or switch account")
                    .font(.labelLarge)
                    .foregroundColor(LipslayPalette.navBlue)
            }

            Spacer()
        }
        .background(LipslayPalette.pageBg.ignoresSafeArea())
        .task {
            await triggerUnlock()
        }
    }

    private func triggerUnlock() async {
        guard !isUnlocking else { return }
        isUnlocking = true
        errorText = nil
        let ok = await biometric.authenticate()
        if ok {
            // Silently refresh token if server session expired while Keychain credentials exist
            if (try? await AppEnvironment.shared.api.get("/account/me-summary")) == nil,
               !SessionStore.shared.isLoggedIn,
               let creds = biometric.savedCredentials {
                if creds.username.hasPrefix("+") {
                    _ = await AppEnvironment.shared.auth.login(username: creds.username, password: creds.password, numberE164: creds.username)
                } else {
                    _ = await AppEnvironment.shared.auth.login(username: creds.username, password: creds.password)
                }
            }
        } else {
            errorText = "Authentication cancelled. Tap above to retry or sign in with password."
        }
        isUnlocking = false
    }
}
