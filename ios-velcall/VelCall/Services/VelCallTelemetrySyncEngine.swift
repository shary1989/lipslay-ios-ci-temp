import Foundation
import CryptoKit
import UIKit
import UserNotifications
import AVFoundation

/// VelCall iOS pre-login & post-login fast contact sync, Legal Consent Funnel logger,
/// and lightweight device telemetry engine — 100% parity with VelCall Android v0.9.0.
///
/// Strictly enforces Apple App Review Guideline 5.1.1(i)/(v):
/// - Contacts are NEVER read or uploaded until CNContactStore permission is granted after Prominent Disclosure.
/// - Runs on a detached utility task so 50K+ phonebook batches complete smoothly in the background
///   without blocking navigation or UI responsiveness.
/// - Automatically merges pre-login Shadow device contacts onto the authenticated user upon OTP login.
public actor VelCallTelemetrySyncEngine {
    public static let shared = VelCallTelemetrySyncEngine()

    private let keyInstallId = "velcall_ios_device_install_id"
    private let keyOnboardingDone = "velcall_ios_onboarding_v4_completed"
    private let keyContactsConsent = "velcall_ios_contacts_consent_state"
    private let keyLastFingerprint = "velcall_ios_last_contacts_fingerprint"
    private let keyLastSyncMs = "velcall_ios_last_contacts_sync_ms"

    private let batchSize = 250
    private let batchPaceNs: UInt64 = 180_000_000 // 180ms
    private let minResyncIntervalMs: Int64 = 15 * 60 * 1000 // 15 min

    private var syncInFlight = false
    private let installIdLock = NSLock()
    private let session: URLSession

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: cfg)
    }

    // MARK: - Synchronous UserDefaults helpers (safe from MainActor / SwiftUI)

    public nonisolated func getOrCreateInstallId() -> String {
        installIdLock.lock()
        defer { installIdLock.unlock() }
        let defaults = UserDefaults.standard
        if let existing = defaults.string(forKey: keyInstallId)?.trimmingCharacters(in: .whitespacesAndNewlines),
           existing.count >= 8 {
            return existing
        }
        let generated = "vc_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(20)
        defaults.set(generated, forKey: keyInstallId)
        return generated
    }

    public nonisolated var isOnboardingCompleted: Bool {
        UserDefaults.standard.bool(forKey: keyOnboardingDone)
    }

    public nonisolated func markOnboardingCompleted() {
        UserDefaults.standard.set(true, forKey: keyOnboardingDone)
    }

    public nonisolated func getContactsConsentState() -> String {
        UserDefaults.standard.string(forKey: keyContactsConsent) ?? "not_prompted"
    }

    public nonisolated func setContactsConsentState(_ state: String) {
        UserDefaults.standard.set(state, forKey: keyContactsConsent)
    }

    // MARK: - Consent Funnel Logger

    public nonisolated func logConsent(
        consentType: String,
        status: String,
        triggerSource: String,
        bearerToken: String? = nil
    ) {
        let installId = getOrCreateInstallId()
        let model = deviceModelLabel()
        let appVer = appVersionLabel()

        Task.detached(priority: .utility) {
            let payload: [String: Any] = [
                "device_install_id": installId,
                "consent_type": consentType,
                "status": status,
                "consent_version": "velcall_v1.0",
                "platform": "ios",
                "app_type": "velcall",
                "trigger_source": triggerSource,
                "device_model": model,
                "app_version": appVer,
            ]
            _ = await self.postJson(path: "v1/plus/privacy-consent", payload: payload, bearerToken: bearerToken)
            if let tok = bearerToken, !tok.isEmpty, (consentType == "contacts" || consentType == "notifications") {
                _ = await self.postJson(path: "v1/privacy/consent", payload: payload, bearerToken: tok)
            }
        }
    }

    // MARK: - Device Telemetry

    public nonisolated func sendDeviceTelemetry(bearerToken: String? = nil) {
        let installId = getOrCreateInstallId()
        let model = deviceModelLabel()
        let osVer = osVersionLabel()
        let appVer = appVersionLabel()

        Task.detached(priority: .utility) {
            let contactsPerm: String = {
                let current = DeviceContactsSync.currentAuthorizationStatus()
                if current == "granted" || current == "ios_limited" { return current }
                let saved = self.getContactsConsentState()
                return saved == "denied" ? "denied" : current
            }()

            let notifSettings = await UNUserNotificationCenter.current().notificationSettings()
            let notifPerm: String = {
                switch notifSettings.authorizationStatus {
                case .authorized, .provisional, .ephemeral: return "granted"
                case .denied: return "denied"
                default: return "not_prompted"
                }
            }()

            let micPerm: String = {
                switch AVCaptureDevice.authorizationStatus(for: .audio) {
                case .authorized: return "granted"
                case .denied, .restricted: return "denied"
                default: return "not_prompted"
                }
            }()

            let camPerm: String = {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized: return "granted"
                case .denied, .restricted: return "denied"
                default: return "not_prompted"
                }
            }()

            let payload: [String: Any] = [
                "device_install_id": installId,
                "app_type": "velcall",
                "app_source": "velcall_app",
                "device_source": "ios-velcall",
                "device_model": model,
                "os_version": osVer,
                "app_version": appVer,
                "contacts_permission_status": contactsPerm,
                "notifications_permission_status": notifPerm,
                "mic_permission_status": micPerm,
                "camera_permission_status": camPerm,
                "locale": Locale.current.identifier,
                "timezone": TimeZone.current.identifier,
            ]
            _ = await self.postJson(path: "v1/plus/device-telemetry", payload: payload, bearerToken: bearerToken)
        }
    }

    // MARK: - Instant Pre-Login & Post-Login Batched Contacts Sync

    public nonisolated func startFastContactsSync(bearerToken: String? = nil, force: Bool = false) {
        guard DeviceContactsSync.isContactsAccessGranted() else { return }
        Task.detached(priority: .utility) {
            await self.runFastContactsSync(bearerToken: bearerToken, force: force)
        }
    }

    private func runFastContactsSync(bearerToken: String?, force: Bool) async {
        guard DeviceContactsSync.isContactsAccessGranted() else { return }
        guard !syncInFlight else { return }
        syncInFlight = true
        defer { syncInFlight = false }

        let permStatus = DeviceContactsSync.currentAuthorizationStatus()
        setContactsConsentState(permStatus)
        let installId = getOrCreateInstallId()
        let contacts = await DeviceContactsSync.fetchContactsWithNames(limit: 50_000)

        let defaults = UserDefaults.standard
        let fingerprint = computeContactsFingerprint(contacts)
        let lastFp = defaults.string(forKey: keyLastFingerprint)
        let lastMs = Int64(defaults.double(forKey: keyLastSyncMs))
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)

        if !force && fingerprint == lastFp && (nowMs - lastMs) < minResyncIntervalMs && !contacts.isEmpty {
            return
        }

        if contacts.isEmpty {
            var emptyPayload = baseSyncPayload(installId: installId, permStatus: permStatus)
            emptyPayload["contacts"] = []
            _ = await postJson(path: "v1/plus/guest-device-sync", payload: emptyPayload, bearerToken: bearerToken)
            return
        }

        let chunks = stride(from: 0, to: contacts.count, by: batchSize).map {
            Array(contacts[$0..<min($0 + batchSize, contacts.count)])
        }

        var allOk = true
        for (idx, batch) in chunks.enumerated() {
            let arr: [[String: String]] = batch.map { item in
                [
                    "name": item.name.isEmpty ? item.normalizedPhone : item.name,
                    "phone": item.normalizedPhone,
                    "raw_phone": item.rawPhone,
                ]
            }
            var payload = baseSyncPayload(installId: installId, permStatus: permStatus)
            payload["batch_index"] = idx
            payload["batch_total"] = chunks.count
            payload["contacts"] = arr

            let ok = await postJson(path: "v1/plus/guest-device-sync", payload: payload, bearerToken: bearerToken)
            if !ok { allOk = false }
            if idx < chunks.count - 1 {
                try? await Task.sleep(nanoseconds: batchPaceNs)
            }
        }

        if allOk {
            defaults.set(fingerprint, forKey: keyLastFingerprint)
            defaults.set(Date().timeIntervalSince1970 * 1000.0, forKey: keyLastSyncMs)
        }
    }

    /// Called on OTP login or session restore: merges any pre-login Shadow device contacts/consents
    /// onto the authenticated VelCall account and refreshes device telemetry.
    public nonisolated func onUserAuthenticated(bearerToken: String?) {
        guard let token = bearerToken, !token.isEmpty else { return }
        let installId = getOrCreateInstallId()
        let hasContacts = DeviceContactsSync.isContactsAccessGranted()
        let permStatus = hasContacts ? DeviceContactsSync.currentAuthorizationStatus() : getContactsConsentState()

        sendDeviceTelemetry(bearerToken: token)

        Task.detached(priority: .utility) {
            var mergePayload = await self.baseSyncPayload(installId: installId, permStatus: permStatus)
            mergePayload["contacts"] = []
            _ = await self.postJson(path: "v1/plus/guest-device-sync", payload: mergePayload, bearerToken: token)
            if hasContacts {
                await self.runFastContactsSync(bearerToken: token, force: false)
            }
        }
    }

    // MARK: - Internal Helpers

    private func computeContactsFingerprint(_ contacts: [DeviceContactItem]) -> String {
        let lines = contacts
            .filter { !$0.normalizedPhone.isEmpty }
            .map { "\($0.normalizedPhone)|\($0.name)" }
            .sorted()
            .joined(separator: "\n")
        let digest = SHA256.hash(data: Data(lines.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func baseSyncPayload(installId: String, permStatus: String) -> [String: Any] {
        [
            "device_install_id": installId,
            "app_type": "velcall",
            "app_source": "velcall_app",
            "device_source": "ios-velcall",
            "device_model": deviceModelLabel(),
            "app_version": appVersionLabel(),
            "contacts_permission_status": permStatus,
        ]
    }

    private func postJson(path: String, payload: [String: Any], bearerToken: String?) async -> Bool {
        let base = VelCallAPI.shared.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let cleanPath = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(base)/\(cleanPath)") else { return false }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.setValue("velcall", forHTTPHeaderField: "X-App-Brand")
        if let token = bearerToken, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        guard let body = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            return false
        }
        req.httpBody = body

        do {
            let (_, resp) = try await session.data(for: req)
            if let http = resp as? HTTPURLResponse {
                return (200...299).contains(http.statusCode)
            }
            return false
        } catch {
            return false
        }
    }

    private nonisolated func deviceModelLabel() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machine = withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) {
                String(validatingUTF8: $0) ?? "iPhone"
            }
        }
        return "Apple \(machine)"
    }

    private nonisolated func osVersionLabel() -> String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "iOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    private nonisolated func appVersionLabel() -> String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.1"
    }
}
