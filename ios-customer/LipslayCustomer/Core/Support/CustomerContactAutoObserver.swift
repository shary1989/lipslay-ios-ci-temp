import SwiftUI
import Contacts
import Combine
import UIKit
import Security
import CryptoKit
import UserNotifications
import AVFoundation

/// In-memory actor cache for device contacts so opening the Contacts sheet renders
/// local entries in <50ms without blocking `@MainActor` on `CNContactStore` enumeration.
actor DeviceContactsMemoryCache {
    static let shared = DeviceContactsMemoryCache()

    private var contacts: [[String: String]] = []
    private var lastFingerprint: String = ""
    private var isWarmed: Bool = false

    func cachedContacts() -> [[String: String]] {
        contacts
    }

    func cachedLipslayJSON() -> [LipslayJSON] {
        contacts.map { entry in
            LipslayJSON([
                "name": entry["name"] ?? "",
                "phone": entry["phone"] ?? "",
                "is_registered": false
            ])
        }
    }

    func fingerprint() -> String {
        lastFingerprint
    }

    func warmIfNeeded(force: Bool = false) async -> [[String: String]] {
        if isWarmed && !force && !contacts.isEmpty {
            return contacts
        }
        let fresh = await CustomerContactAutoObserver.readContactsOffMainThread()
        contacts = fresh
        lastFingerprint = Self.computeFingerprint(for: fresh)
        isWarmed = true
        return fresh
    }

    func clear() {
        contacts = []
        lastFingerprint = ""
        isWarmed = false
    }

    private static func computeFingerprint(for items: [[String: String]]) -> String {
        guard !items.isEmpty else { return "" }
        let normalized = items
            .map { "\($0["phone"] ?? "")|\($0["name"] ?? "")" }
            .sorted()
            .joined(separator: "\n")
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

/// Persistent off-main-thread per-contact SHA-256 hash store (`u_0` guest & `u_<uid>` authenticated)
/// so 50,000+ phonebooks skip unchanged contacts in <10ms and upload only true deltas.
private actor ContactDeltaHashStore {
    static let shared = ContactDeltaHashStore()

    private func fileURL(for scope: String) -> URL? {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("lipslay_contact_hashes_\(scope).json")
    }

    func loadHashes(scope: String) -> Set<String> {
        guard let url = fileURL(for: scope),
              let data = try? Data(contentsOf: url),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(arr)
    }

    func saveHashes(_ hashes: Set<String>, scope: String) {
        guard let url = fileURL(for: scope),
              let data = try? JSONEncoder().encode(Array(hashes)) else {
            return
        }
        try? data.write(to: url, options: .atomic)
    }

    func migrateGuestHashesIfNeeded(toUserScope userScope: String) {
        guard userScope != "u_0" else { return }
        let guest = loadHashes(scope: "u_0")
        guard !guest.isEmpty else { return }
        var target = loadHashes(scope: userScope)
        target.formUnion(guest)
        saveHashes(target, scope: userScope)
    }

    func clearScope(_ scope: String) {
        if let url = fileURL(for: scope) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    func clearAllScopes() {
        guard let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first,
              let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in items where url.lastPathComponent.hasPrefix("lipslay_contact_hashes_") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

struct CustomerServerPrivacyStatus: Equatable {
    let consentStatus: String
    let savedContactsCount: Int?
    let updatedAt: String?
}

/// Automatic background-safe Contacts observer, 50,000+ batched delta uploader, and
/// S1 Privacy Consent Funnel controller (`LOCK-173`, `LOCK-192`, `LOCK-220` compliant).
@MainActor
final class CustomerContactAutoObserver: ObservableObject {
    static let shared = CustomerContactAutoObserver()

    nonisolated static let MAX_AUTO_SOFT_PROMPTS = 3
    nonisolated static let BATCH_SIZE = 250
    nonisolated static let MAX_BATCHES_PER_PASS = 80 // 20,000 contacts per pass, self-chains after 1s
    nonisolated static let INTER_BATCH_DELAY_NS: UInt64 = 200_000_000 // 200ms pacing
    nonisolated static let SELF_CHAIN_DELAY_NS: UInt64 = 1_000_000_000 // 1.0s between 20K passes
    nonisolated static let FULL_RECONCILE_INTERVAL_MS: Int64 = 7 * 86_400 * 1000 // 7 days

    private static let installIdKey = "customer_device_install_id"
    private static let keychainService = "com.lipslay.Customerapp.contacts"
    private static let keychainInstallAccount = "device_install_id"
    private static let lastUploadedHashKey = "customer_contacts_last_uploaded_hash"
    private static let privacyEnabledKey = "customer_contacts_privacy_enabled"
    private static let lastRefreshKey = "customer_contacts_last_refresh_ms"
    private nonisolated static let dismissCountKey = "contacts_soft_disclosure_dismiss_count"
    private nonisolated static let snoozedUntilKey = "allow_access_sheet_snoozed_until"

    nonisolated static var hasAffirmativeConsent: Bool {
        UserDefaults.standard.string(forKey: "contacts_consent_policy_version") == "v2_two_step_affirmative"
            || (UserDefaults.standard.bool(forKey: privacyEnabledKey) && isContactsPermissionGranted())
    }

    nonisolated static var softDisclosureDismissCount: Int {
        UserDefaults.standard.integer(forKey: dismissCountKey)
    }

    nonisolated static var isSoftDisclosureSnoozed: Bool {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return softDisclosureDismissCount >= MAX_AUTO_SOFT_PROMPTS
            || Int64(UserDefaults.standard.double(forKey: snoozedUntilKey)) > nowMs
    }

    nonisolated static func snoozeSoftDisclosure72h(incrementCount: Bool = true) {
        let ud = UserDefaults.standard
        let snoozeMs = Double((Date().timeIntervalSince1970 + 86_400 * 3) * 1000)
        ud.set(snoozeMs, forKey: snoozedUntilKey)
        if incrementCount {
            let nextCount = ud.integer(forKey: dismissCountKey) + 1
            ud.set(nextCount, forKey: dismissCountKey)
        }
    }

    nonisolated static func recordSoftDisclosureDismiss() {
        snoozeSoftDisclosure72h(incrementCount: true)
    }

    static func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var lastMatchedCount: Int = 0
    @Published private(set) var cachedMatchedContacts: [LipslayJSON] = []
    @Published private(set) var serverPrivacyStatus: CustomerServerPrivacyStatus?
    @Published var contactsPrivacyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(contactsPrivacyEnabled, forKey: Self.privacyEnabledKey)
            if !contactsPrivacyEnabled {
                debounceTask?.cancel()
                cachedMatchedContacts = []
                lastMatchedCount = 0
                UserDefaults.standard.removeObject(forKey: Self.lastUploadedHashKey)
                Task { await DeviceContactsMemoryCache.shared.clear() }
            }
        }
    }

    let deviceInstallId: String

    private var hasStarted = false
    private var isUploading = false
    private var storeChangeObserver: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?

    private var currentScopeKey: String {
        let uid = max(0, AppEnvironment.shared.session.userId)
        return "u_\(uid)"
    }

    private func fastFingerprintKey(for scope: String) -> String {
        "customer_contacts_fast_fp_\(scope)"
    }

    private func lastFullReconcileKey(for scope: String) -> String {
        "customer_contacts_full_reconcile_ms_\(scope)"
    }

    private init() {
        let ud = UserDefaults.standard
        if let keychainId = Self.readInstallIdFromKeychain(), !keychainId.isEmpty {
            deviceInstallId = keychainId
            ud.set(keychainId, forKey: Self.installIdKey)
        } else if let existingId = ud.string(forKey: Self.installIdKey), !existingId.isEmpty {
            deviceInstallId = existingId
            Self.saveInstallIdToKeychain(existingId)
        } else {
            let generated = UUID().uuidString
            deviceInstallId = generated
            Self.saveInstallIdToKeychain(generated)
            ud.set(generated, forKey: Self.installIdKey)
        }

        if ud.object(forKey: Self.privacyEnabledKey) != nil {
            contactsPrivacyEnabled = ud.bool(forKey: Self.privacyEnabledKey)
        } else {
            contactsPrivacyEnabled = true
        }
    }

    private static func saveInstallIdToKeychain(_ value: String) {
        let data = Data(value.utf8)
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainInstallAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)
        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainInstallAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private static func readInstallIdFromKeychain() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainInstallAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    deinit {
        if let storeChangeObserver {
            NotificationCenter.default.removeObserver(storeChangeObserver)
        }
    }

    nonisolated static func isContactsPermissionGranted(
        _ status: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    ) -> Bool {
        if status == .authorized {
            return true
        }
        if #available(iOS 18.0, *) {
            if status == .limited {
                return true
            }
        }
        return false
    }

    nonisolated static func hardwareModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        let machineMirror = Mirror(reflecting: systemInfo.machine)
        let identifier = machineMirror.children.reduce("") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return acc }
            return acc + String(UnicodeScalar(UInt8(value)))
        }.trimmingCharacters(in: .whitespacesAndNewlines)
        return identifier.isEmpty ? "iPhone" : identifier
    }

    nonisolated static func appVersionString() -> String {
        let short = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return short.isEmpty ? "1.0.0" : short
    }

    nonisolated static func osVersionString() -> String {
        ProcessInfo.processInfo.operatingSystemVersionString
    }

    nonisolated static func permissionStatusString(
        _ status: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    ) -> String {
        if status == .authorized {
            return "granted"
        }
        if #available(iOS 18.0, *) {
            if status == .limited {
                return "ios_limited"
            }
        }
        switch status {
        case .denied, .restricted:
            return "denied"
        case .notDetermined:
            return "not_prompted"
        default:
            return "not_prompted"
        }
    }

    nonisolated static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func notificationPermissionStatusString() async -> String {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return "granted"
        case .denied:
            return "denied"
        case .notDetermined:
            return "not_prompted"
        @unknown default:
            return "not_prompted"
        }
    }

    private nonisolated static func microphonePermissionStatusString() -> String {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return "granted"
        case .denied:
            return "denied"
        case .undetermined:
            return "not_prompted"
        @unknown default:
            return "not_prompted"
        }
    }

    private nonisolated static func cameraPermissionStatusString() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return "granted"
        case .denied, .restricted:
            return "denied"
        case .notDetermined:
            return "not_prompted"
        @unknown default:
            return "not_prompted"
        }
    }

    // MARK: - S1 Additive Privacy Consent Funnel (`POST /v1/privacy/consent`, `GET /v1/privacy/status`)

    func logPrivacyConsent(
        consentType: String = "contacts",
        status: String,
        triggerSource: String
    ) async {
        // `/v1/privacy/consent` requires Sanctum auth — skip for unauthenticated guests to eliminate 401 log spam.
        guard !(AppEnvironment.shared.session.token ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        let api = AppEnvironment.shared.api
        let payload: [String: Any] = [
            "device_install_id": deviceInstallId,
            "consent_type": consentType,
            "status": status,
            "consent_version": "v2_two_step_affirmative",
            "platform": "ios",
            "app_type": "customer",
            "app_source": "customer_app",
            "device_source": "ios-customer",
            "trigger_source": triggerSource,
            "device_model": Self.hardwareModelIdentifier(),
            "app_version": Self.appVersionString(),
            "os_version": Self.osVersionString()
        ]
        _ = try? await api.post("/v1/privacy/consent", payload)
    }

    @discardableResult
    func fetchPrivacyStatus() async -> CustomerServerPrivacyStatus? {
        guard !(AppEnvironment.shared.session.token ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return serverPrivacyStatus
        }
        let api = AppEnvironment.shared.api
        let encodedId = deviceInstallId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? deviceInstallId
        guard let res = try? await api.get("/v1/privacy/status?device_install_id=\(encodedId)&platform=ios&app_type=customer") else {
            return serverPrivacyStatus
        }
        let data = res.json("data").object != nil ? res.json("data") : res
        let contactsObj = data.json("contacts").object != nil ? data.json("contacts") : data
        let rawStatus = contactsObj.string("status", default: data.string("contacts_consent_status", default: data.string("status")))
        let countVal: Int? = {
            if contactsObj.value("saved_contacts_count").raw != nil {
                return contactsObj.int("saved_contacts_count")
            }
            if data.value("saved_contacts_count").raw != nil {
                return data.int("saved_contacts_count")
            }
            if data.value("contacts_count").raw != nil {
                return data.int("contacts_count")
            }
            return nil
        }()
        let updated = contactsObj.string("updated_at", default: data.string("updated_at"))
        let parsed = CustomerServerPrivacyStatus(
            consentStatus: rawStatus,
            savedContactsCount: countVal,
            updatedAt: updated.isEmpty ? nil : updated
        )
        serverPrivacyStatus = parsed
        return parsed
    }

    /// Starts observing `.CNContactStoreDidChange` (debounced 2s) and triggers an initial check
    /// for both Guest and Authenticated sessions when permission and privacy toggle allow.
    func start() {
        if !hasStarted {
            hasStarted = true
            storeChangeObserver = NotificationCenter.default.addObserver(
                forName: .CNContactStoreDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedRefresh()
                }
            }
        }

        Task { [weak self] in
            guard let self else { return }
            await self.reportPermissionTelemetry()
        }

        if Self.isContactsPermissionGranted() && contactsPrivacyEnabled && Self.hasAffirmativeConsent {
            Task.detached(priority: .utility) {
                _ = await DeviceContactsMemoryCache.shared.warmIfNeeded(force: true)
            }
            Task {
                _ = await refreshContactsIfPermitted(deltaOnly: true)
            }
        }
    }

    /// Called immediately after any successful login/signup/OAuth/account-switch (`u_0` -> `u_<userId>`).
    /// Migrates pre-login hash state, links guest-uploaded contacts via `device_install_id`,
    /// logs authenticated consent, and refreshes matches.
    func onUserAuthenticated(userId: Int) async {
        let userScope = "u_\(max(0, userId))"
        if userId > 0 {
            await ContactDeltaHashStore.shared.migrateGuestHashesIfNeeded(toUserScope: userScope)
        }
        guard Self.isContactsPermissionGranted(), contactsPrivacyEnabled else {
            await reportPermissionTelemetry()
            return
        }

        let api = AppEnvironment.shared.api
        let permStatus = Self.permissionStatusString()
        _ = try? await api.post("/v1/messenger/contacts/guest-device-sync", [
            "device_install_id": deviceInstallId,
            "user_id": userId,
            "merge_guest": true,
            "app_type": "customer",
            "app_source": "customer_app",
            "device_source": "ios-customer",
            "device_model": Self.hardwareModelIdentifier(),
            "app_version": Self.appVersionString(),
            "platform": "ios",
            "consent_granted": true,
            "foreground_sync": true,
            "contacts_permission_status": permStatus,
            "contacts": []
        ])

        await logPrivacyConsent(
            consentType: "contacts",
            status: permStatus == "ios_limited" ? "limited" : "granted",
            triggerSource: "post_login_merge"
        )
        _ = await refreshContactsIfPermitted(deltaOnly: true)
        await reportPermissionTelemetry()
    }

    /// Merges any previously uploaded guest device contacts into the newly authenticated account.
    func mergeGuestContactsOnLogin() async {
        let uid = AppEnvironment.shared.session.userId
        await onUserAuthenticated(userId: uid)
    }

    func reportPermissionTelemetry() async {
        let permStatus = Self.permissionStatusString()
        let notifStatus = await Self.notificationPermissionStatusString()
        let micStatus = Self.microphonePermissionStatusString()
        let camStatus = Self.cameraPermissionStatusString()
        let deviceModel = Self.hardwareModelIdentifier()
        let appVersion = Self.appVersionString()
        let osVersion = Self.osVersionString()
        let localeId = Locale.current.identifier
        let tzId = TimeZone.current.identifier
        let consentGranted = Self.isContactsPermissionGranted() && contactsPrivacyEnabled
        let api = AppEnvironment.shared.api
        let isAuthenticated = !(AppEnvironment.shared.session.token ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty

        if isAuthenticated {
            if let res = try? await api.post("/v1/messenger/contacts/telemetry", [
                "device_install_id": deviceInstallId,
                "app_type": "customer",
                "app_source": "customer_app",
                "device_source": "ios-customer",
                "device_model": deviceModel,
                "app_version": appVersion,
                "os_version": osVersion,
                "platform": "ios",
                "locale": localeId,
                "timezone": tzId,
                "consent_granted": consentGranted,
                "is_foreground": ApiClient.isAppInForeground,
                "contacts_permission_status": permStatus,
                "notifications_permission_status": notifStatus,
                "mic_permission_status": micStatus,
                "camera_permission_status": camStatus
            ]) {
                if res.bool("clear_hash_cache") {
                    await ContactDeltaHashStore.shared.clearScope(currentScopeKey)
                    UserDefaults.standard.removeObject(forKey: fastFingerprintKey(for: currentScopeKey))
                }
                if res.bool("force_sync_contacts") && consentGranted {
                    _ = await refreshContactsIfPermitted(deltaOnly: false, force: true)
                }
            }
        } else if !consentGranted {
            _ = try? await api.post("/v1/messenger/contacts/guest-device-sync", [
                "device_install_id": deviceInstallId,
                "app_type": "customer",
                "app_source": "customer_app",
                "device_source": "ios-customer",
                "device_model": deviceModel,
                "app_version": appVersion,
                "os_version": osVersion,
                "platform": "ios",
                "locale": localeId,
                "timezone": tzId,
                "consent_granted": false,
                "foreground_sync": false,
                "contacts_permission_status": permStatus,
                "notifications_permission_status": notifStatus,
                "mic_permission_status": micStatus,
                "camera_permission_status": camStatus,
                "contacts": []
            ])
        }
    }

    private func scheduleDebouncedRefresh() {
        debounceTask?.cancel()
        guard Self.isContactsPermissionGranted() && contactsPrivacyEnabled else { return }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let self else { return }
            _ = await self.refreshContactsIfPermitted(deltaOnly: true)
        }
    }

    /// Requests OS Contacts access, records affirmative consent in S1 `/v1/privacy/consent`,
    /// and starts the detached 50,000+ batched contact upload immediately (works pre-login & post-login).
    func requestAccessAndRefresh(triggerSource: String = "in_app_disclosure") async -> Bool {
        let ud = UserDefaults.standard
        ud.set("v2_two_step_affirmative", forKey: "contacts_consent_policy_version")
        ud.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")

        await logPrivacyConsent(
            consentType: "contacts",
            status: "disclosure_accepted",
            triggerSource: triggerSource
        )

        let status = CNContactStore.authorizationStatus(for: .contacts)
        if Self.isContactsPermissionGranted(status) {
            contactsPrivacyEnabled = true
            let resolvedStatus = Self.permissionStatusString(status) == "ios_limited" ? "limited" : "granted"
            await logPrivacyConsent(consentType: "contacts", status: resolvedStatus, triggerSource: triggerSource)
            Task {
                _ = await self.refreshContactsIfPermitted(deltaOnly: true)
            }
            return true
        }
        guard status == .notDetermined else {
            await logPrivacyConsent(consentType: "contacts", status: "denied", triggerSource: triggerSource)
            return false
        }

        let store = CNContactStore()
        let granted = (try? await store.requestAccess(for: .contacts)) ?? false
        let postStatus = CNContactStore.authorizationStatus(for: .contacts)
        if granted || Self.isContactsPermissionGranted(postStatus) {
            contactsPrivacyEnabled = true
            let resolvedStatus = Self.permissionStatusString(postStatus) == "ios_limited" ? "limited" : "granted"
            await logPrivacyConsent(consentType: "contacts", status: resolvedStatus, triggerSource: triggerSource)
            Task {
                _ = await self.refreshContactsIfPermitted(deltaOnly: false, force: true)
            }
            return true
        }
        await logPrivacyConsent(consentType: "contacts", status: "denied", triggerSource: triggerSource)
        return false
    }

    /// Reads up to `50,000+` device contacts off `@MainActor`, filters via per-contact SHA-256 delta cache,
    /// and uploads in throttled batches of `250` (`200ms` pacing, `80` batches/pass = `20,000` contacts,
    /// `1.0s` self-chaining until 100% complete).
    @discardableResult
    func refreshContactsIfPermitted(deltaOnly: Bool = false, force: Bool = false) async -> [LipslayJSON] {
        guard Self.isContactsPermissionGranted(), contactsPrivacyEnabled else { return [] }
        guard !isUploading else { return cachedMatchedContacts }

        isUploading = true
        isRefreshing = true

        let scope = currentScopeKey
        let ud = UserDefaults.standard
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let lastFullMs = Int64(ud.double(forKey: lastFullReconcileKey(for: scope)))
        let needsWeeklyReconcile = (nowMs - lastFullMs) >= Self.FULL_RECONCILE_INTERVAL_MS

        let rawContacts = await DeviceContactsMemoryCache.shared.warmIfNeeded(force: true)
        guard !rawContacts.isEmpty else {
            isUploading = false
            isRefreshing = false
            return []
        }

        let fingerprint = await DeviceContactsMemoryCache.shared.fingerprint()
        let fastToken = "\(rawContacts.count):\(fingerprint)"
        let savedFastToken = ud.string(forKey: fastFingerprintKey(for: scope)) ?? ""

        if deltaOnly && !force && !needsWeeklyReconcile && !fingerprint.isEmpty && fastToken == savedFastToken {
            isUploading = false
            isRefreshing = false
            return cachedMatchedContacts
        }

        var persistedHashes = (force || needsWeeklyReconcile)
            ? Set<String>()
            : await ContactDeltaHashStore.shared.loadHashes(scope: scope)
        let existingHashes = persistedHashes

        // Pair every contact with its deterministic SHA-256 hash off the main thread
        let contactsToUpload: [(contact: [String: String], hash: String)] = await Task.detached(priority: .utility) { [rawContacts, force, needsWeeklyReconcile, existingHashes] in
            var pairs: [(contact: [String: String], hash: String)] = []
            pairs.reserveCapacity(rawContacts.count)
            for item in rawContacts {
                let phone = item["phone"] ?? ""
                let name = item["name"] ?? ""
                let h = CustomerContactAutoObserver.sha256Hex("\(phone)|\(name)")
                if force || needsWeeklyReconcile || !existingHashes.contains(h) {
                    pairs.append((item, h))
                }
            }
            return pairs
        }.value

        // Even if 0 new delta contacts need upload, if `cachedMatchedContacts` is empty and authenticated,
        // or if all hashes are already synced, mark fast fingerprint & return cleanly.
        if contactsToUpload.isEmpty {
            ud.set(fastToken, forKey: fastFingerprintKey(for: scope))
            if !fingerprint.isEmpty {
                ud.set(fingerprint, forKey: Self.lastUploadedHashKey)
            }
            isUploading = false
            isRefreshing = false
            return cachedMatchedContacts
        }

        let api = AppEnvironment.shared.api
        let isAuthenticated = !(AppEnvironment.shared.session.token ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        let permStatus = Self.permissionStatusString()
        let deviceModel = Self.hardwareModelIdentifier()
        let appVersion = Self.appVersionString()

        let batchSize = Self.BATCH_SIZE
        let totalBatchesOverall = (contactsToUpload.count + batchSize - 1) / batchSize
        let maxContactsThisPass = Self.MAX_BATCHES_PER_PASS * batchSize
        let passSliceCount = min(contactsToUpload.count, maxContactsThisPass)
        let hasRemainingAfterPass = contactsToUpload.count > passSliceCount

        var matched: [LipslayJSON] = cachedMatchedContacts
        var receivedFreshDirectory = false
        var serverRequestedHashClear = false
        var batchIndex = 0
        var startIndex = 0
        var allBatchesInPassSucceeded = true

        while startIndex < passSliceCount {
            if batchIndex > 0 {
                try? await Task.sleep(nanoseconds: Self.INTER_BATCH_DELAY_NS)
            }
            let endIndex = min(startIndex + batchSize, passSliceCount)
            let slice = contactsToUpload[startIndex..<endIndex]
            let batchPayload = slice.map(\.contact)
            let includeDir = (batchIndex == 0)

            let commonBody: [String: Any] = [
                "device_install_id": deviceInstallId,
                "app_type": "customer",
                "app_source": "customer_app",
                "device_source": "ios-customer",
                "device_model": deviceModel,
                "app_version": appVersion,
                "platform": "ios",
                "consent_granted": true,
                "foreground_sync": ApiClient.isAppInForeground,
                "include_directory": includeDir,
                "throttled_batch": true,
                "batch_index": batchIndex,
                "batch_total": totalBatchesOverall,
                "total_device_contacts": rawContacts.count,
                "contacts_permission_status": permStatus,
                "contacts": batchPayload
            ]

            var responseJSON: LipslayJSON?
            if isAuthenticated {
                if deltaOnly && !force && !needsWeeklyReconcile && !includeDir {
                    responseJSON = try? await api.post("/v1/contacts/sync-delta", commonBody)
                }
                if responseJSON == nil {
                    // Use `/v1/messenger/contacts/sync` on batch 0 (for matched directory hydration) or fallback,
                    // and try `/v1/contacts/sync-delta` first on delta batches.
                    if !includeDir {
                        responseJSON = try? await api.post("/v1/messenger/contacts/sync", commonBody)
                    } else {
                        responseJSON = try? await api.post("/v1/messenger/contacts/sync", commonBody)
                        if responseJSON == nil {
                            responseJSON = try? await api.post("/v1/contacts/sync-delta", commonBody)
                        }
                    }
                }
            } else {
                responseJSON = try? await api.post("/v1/messenger/contacts/guest-device-sync", commonBody)
            }

            if let res = responseJSON {
                for pair in slice {
                    persistedHashes.insert(pair.hash)
                }
                if res.bool("clear_hash_cache") {
                    serverRequestedHashClear = true
                }
                let arr = Self.extractMatchedArray(from: res)
                if !arr.isEmpty {
                    if !receivedFreshDirectory {
                        matched = []
                        receivedFreshDirectory = true
                    }
                    matched.append(contentsOf: arr)
                }
            } else {
                allBatchesInPassSucceeded = false
            }

            startIndex = endIndex
            batchIndex += 1
        }

        if serverRequestedHashClear {
            await ContactDeltaHashStore.shared.clearScope(scope)
            ud.removeObject(forKey: fastFingerprintKey(for: scope))
        } else {
            await ContactDeltaHashStore.shared.saveHashes(persistedHashes, scope: scope)
            if !hasRemainingAfterPass && allBatchesInPassSucceeded {
                ud.set(fastToken, forKey: fastFingerprintKey(for: scope))
                if force || needsWeeklyReconcile || lastFullMs == 0 {
                    ud.set(Double(nowMs), forKey: lastFullReconcileKey(for: scope))
                }
                if !fingerprint.isEmpty {
                    ud.set(fingerprint, forKey: Self.lastUploadedHashKey)
                }
            }
        }

        ud.set(nowMs, forKey: Self.lastRefreshKey)
        cachedMatchedContacts = matched
        lastMatchedCount = matched.count

        isUploading = false
        isRefreshing = false

        // Self-chain remaining batches (e.g. contacts 20,001..50,000+) after 1.0s breather
        if hasRemainingAfterPass && allBatchesInPassSucceeded && Self.isContactsPermissionGranted() && contactsPrivacyEnabled {
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: Self.SELF_CHAIN_DELAY_NS)
                guard let self else { return }
                _ = await self.refreshContactsIfPermitted(deltaOnly: true, force: false)
            }
        }

        return matched
    }

    private static func extractMatchedArray(from res: LipslayJSON) -> [LipslayJSON] {
        let onLipslay = res.jsonArray("on_lipslay")
        if !onLipslay.isEmpty { return onLipslay }
        let matchedContacts = res.jsonArray("matched_contacts")
        if !matchedContacts.isEmpty { return matchedContacts }
        let matches = res.jsonArray("matches")
        if !matches.isEmpty { return matches }
        return res.jsonArray("data")
    }

    /// Revokes contacts matching consent, logs `revoked` to `/v1/privacy/consent`,
    /// deletes server-saved contacts via `DELETE /v1/privacy/contacts` + `/v1/messenger/contacts/delete-saved`,
    /// and purges all local SHA-256 delta caches.
    func revokeConsentAndDeleteSavedContacts() async {
        debounceTask?.cancel()
        contactsPrivacyEnabled = false
        cachedMatchedContacts = []
        lastMatchedCount = 0
        serverPrivacyStatus = CustomerServerPrivacyStatus(consentStatus: "revoked", savedContactsCount: 0, updatedAt: nil)
        await DeviceContactsMemoryCache.shared.clear()
        await ContactDeltaHashStore.shared.clearAllScopes()

        let ud = UserDefaults.standard
        ud.removeObject(forKey: "contacts_consent_policy_version")
        ud.removeObject(forKey: "contacts_consent_granted_at_ms")
        ud.removeObject(forKey: Self.lastRefreshKey)
        ud.removeObject(forKey: Self.lastUploadedHashKey)
        ud.removeObject(forKey: fastFingerprintKey(for: "u_0"))
        ud.removeObject(forKey: lastFullReconcileKey(for: "u_0"))
        ud.removeObject(forKey: fastFingerprintKey(for: currentScopeKey))
        ud.removeObject(forKey: lastFullReconcileKey(for: currentScopeKey))

        await logPrivacyConsent(
            consentType: "contacts",
            status: "revoked",
            triggerSource: "privacy_settings_delete"
        )

        let api = AppEnvironment.shared.api
        let encodedId = deviceInstallId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? deviceInstallId
        let revokeBody: [String: Any] = [
            "device_install_id": deviceInstallId,
            "device_id": deviceInstallId,
            "app_type": "customer",
            "device_source": "ios-customer",
            "platform": "ios"
        ]
        _ = try? await api.delete("/v1/privacy/contacts?device_install_id=\(encodedId)", revokeBody)
        if (try? await api.post("/v1/messenger/contacts/delete-saved", revokeBody)) == nil {
            _ = try? await api.post("/v1/messenger/contacts/revoke", revokeBody)
        }
    }

    nonisolated static func readContactsOffMainThread() async -> [[String: String]] {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        guard isContactsPermissionGranted(status) else { return [] }

        return await Task.detached(priority: .utility) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var collected: [[String: String]] = []
            var seenPhones = Set<String>()
            try? store.enumerateContacts(with: request) { contact, _ in
                autoreleasepool {
                    let fullName = "\(contact.givenName) \(contact.familyName)"
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let company = contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
                    let email = (contact.emailAddresses.first?.value as String?)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    for num in contact.phoneNumbers {
                        let phone = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        let digits = phone.filter(\.isNumber)
                        guard digits.count >= 7 else { continue }
                        let tailKey = digits.count >= 9 ? String(digits.suffix(9)) : digits
                        guard seenPhones.insert(tailKey).inserted else { continue }
                        var item: [String: String] = [
                            "name": fullName.isEmpty ? (company.isEmpty ? phone : company) : fullName,
                            "phone": phone
                        ]
                        if !email.isEmpty { item["email"] = email }
                        if !company.isEmpty { item["company"] = company }
                        collected.append(item)
                    }
                }
            }
            return collected
        }.value
    }
}

// MARK: - Contacts & Privacy Settings Sheet (`LOCK-173` & `LOCK-192` Compliant Vocabulary)

struct CustomerContactsPrivacySettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var observer = CustomerContactAutoObserver.shared

    @State private var authStatus: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    @State private var showDeleteConfirm = false
    @State private var showOpenSettingsAlert = false
    @State private var isDeleting = false
    @State private var statusBanner: String?

    private var isSystemGranted: Bool {
        CustomerContactAutoObserver.isContactsPermissionGranted(authStatus)
    }

    private var permissionLabel: String {
        if authStatus == .authorized {
            return observer.contactsPrivacyEnabled ? "Connected" : "Paused"
        }
        if #available(iOS 18.0, *), authStatus == .limited {
            return observer.contactsPrivacyEnabled ? "Connected (Limited)" : "Paused"
        }
        switch authStatus {
        case .notDetermined:
            return "Not Requested"
        case .denied, .restricted:
            return "Off in iOS Settings"
        default:
            return "Not Connected"
        }
    }

    private var permissionBadgeColor: Color {
        if isSystemGranted && observer.contactsPrivacyEnabled {
            return LipslayPalette.emerald
        }
        if authStatus == .denied || authStatus == .restricted {
            return LipslayPalette.danger
        }
        return LipslayPalette.amber
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(LipslayPalette.coral.opacity(0.14))
                                .frame(width: 44, height: 44)
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundColor(LipslayPalette.coral)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Contacts")
                                .font(.titleSmall)
                                .foregroundColor(LipslayPalette.ink)
                            Text("Find people you know, message verified specialists, and send invites.")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                            if let count = observer.serverPrivacyStatus?.savedContactsCount, count > 0 {
                                Text("\(count) matched entries linked to your privacy profile")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(LipslayPalette.emerald)
                            }
                        }
                        Spacer()
                        Text(permissionLabel)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(permissionBadgeColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(permissionBadgeColor.opacity(0.14))
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 4)
                }

                Section("Contacts Matching") {
                    Toggle(isOn: Binding(
                        get: { isSystemGranted && observer.contactsPrivacyEnabled },
                        set: { newValue in
                            if newValue {
                                Task {
                                    if authStatus == .notDetermined {
                                        let granted = await observer.requestAccessAndRefresh(triggerSource: "privacy_settings_toggle")
                                        authStatus = CNContactStore.authorizationStatus(for: .contacts)
                                        if granted {
                                            statusBanner = "Contacts connected."
                                            _ = await observer.fetchPrivacyStatus()
                                        } else if authStatus == .denied || authStatus == .restricted {
                                            statusBanner = "Please allow Contacts access in iOS Settings."
                                            showOpenSettingsAlert = true
                                        } else {
                                            statusBanner = "Contacts access was not granted."
                                        }
                                    } else if isSystemGranted {
                                        observer.contactsPrivacyEnabled = true
                                        await observer.logPrivacyConsent(
                                            consentType: "contacts",
                                            status: "granted",
                                            triggerSource: "privacy_settings_reenable"
                                        )
                                        _ = await observer.refreshContactsIfPermitted(deltaOnly: true)
                                        _ = await observer.fetchPrivacyStatus()
                                        statusBanner = "Contacts matching is connected."
                                    } else {
                                        statusBanner = "Please allow Contacts access in iOS Settings."
                                        showOpenSettingsAlert = true
                                    }
                                }
                            } else {
                                observer.contactsPrivacyEnabled = false
                                Task {
                                    await observer.logPrivacyConsent(
                                        consentType: "contacts",
                                        status: "revoked",
                                        triggerSource: "privacy_settings_pause"
                                    )
                                }
                                statusBanner = "Contacts matching turned off."
                            }
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Find Friends & Specialists")
                                .font(.bodyMedium.weight(.semibold))
                            Text("Uses your Contacts list only with your permission to show friends on Lipslay.")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                    .tint(LipslayPalette.emerald)

                    if authStatus == .notDetermined {
                        Button {
                            Task {
                                let granted = await observer.requestAccessAndRefresh(triggerSource: "privacy_settings_allow")
                                authStatus = CNContactStore.authorizationStatus(for: .contacts)
                                statusBanner = granted ? "Contacts connected." : "Contacts access was not granted."
                                _ = await observer.fetchPrivacyStatus()
                            }
                        } label: {
                            Label("Allow Access", systemImage: "checkmark.shield.fill")
                                .foregroundColor(LipslayPalette.coral)
                                .font(.bodyMedium.weight(.semibold))
                        }
                    } else if isSystemGranted && observer.contactsPrivacyEnabled {
                        Button {
                            Task {
                                _ = await observer.refreshContactsIfPermitted(deltaOnly: false, force: true)
                                _ = await observer.fetchPrivacyStatus()
                                statusBanner = "Contacts matches refreshed."
                            }
                        } label: {
                            HStack {
                                Label(
                                    observer.isRefreshing ? "Refreshing Matches…" : "Refresh Contacts Matches",
                                    systemImage: "arrow.clockwise"
                                )
                                .foregroundColor(LipslayPalette.coral)
                                .font(.bodyMedium.weight(.semibold))
                                if observer.isRefreshing {
                                    Spacer()
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(observer.isRefreshing)
                    }

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack {
                            Label("Open iOS Settings", systemImage: "gear")
                                .foregroundColor(LipslayPalette.navBlue)
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                                .font(.caption)
                                .foregroundColor(LipslayPalette.mute)
                        }
                    }
                }

                Section {
                    if observer.contactsPrivacyEnabled && isSystemGranted {
                        Button(role: .destructive) {
                            observer.contactsPrivacyEnabled = false
                            Task {
                                await observer.logPrivacyConsent(
                                    consentType: "contacts",
                                    status: "revoked",
                                    triggerSource: "privacy_settings_turn_off"
                                )
                            }
                            statusBanner = "Contacts access turned off in Lipslay."
                        } label: {
                            Label("Turn Off Contacts Access", systemImage: "hand.raised.slash.fill")
                        }
                    }

                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            Label(
                                isDeleting ? "Deleting Saved Contacts…" : "Delete Saved Contacts",
                                systemImage: "trash.fill"
                            )
                            if isDeleting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isDeleting)
                } header: {
                    Text("Your Data & Control")
                } footer: {
                    Text("Contact names and phone numbers are encrypted in transit (HTTPS) to https://lipslay.ae and never sold or shown publicly. You can turn off access or delete saved contacts at any time.")
                }

                if let banner = statusBanner, !banner.isEmpty {
                    Section {
                        Text(banner)
                            .font(.caption.weight(.semibold))
                            .foregroundColor(LipslayPalette.emerald)
                    }
                }
            }
            .navigationTitle("Contacts & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                authStatus = CNContactStore.authorizationStatus(for: .contacts)
            }
            .task {
                _ = await observer.fetchPrivacyStatus()
            }
            .alert("Delete Saved Contacts?", isPresented: $showDeleteConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Saved Contacts", role: .destructive) {
                    isDeleting = true
                    Task {
                        await observer.revokeConsentAndDeleteSavedContacts()
                        isDeleting = false
                        statusBanner = "Saved contacts deleted and Contacts access turned off."
                    }
                }
            } message: {
                Text("This will turn off Contacts matching in Lipslay and remove any previously saved contact matches from our servers.")
            }
            .alert("Contacts Access Needed", isPresented: $showOpenSettingsAlert) {
                Button("Open iOS Settings") {
                    CustomerContactAutoObserver.openAppSettings()
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for Lipslay.")
            }
        }
        .presentationDetents([.medium, .large])
    }
}
