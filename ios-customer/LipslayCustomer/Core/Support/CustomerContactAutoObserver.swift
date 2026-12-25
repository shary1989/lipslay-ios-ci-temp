import SwiftUI
import Contacts
import Combine
import UIKit
import Security
import CryptoKit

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

/// Automatic background-safe Contacts observer and privacy controller (`LOCK-173` compliant).
/// Reads device contacts off the main thread in batches of <= 200 when OS Contacts permission
/// is granted AND `contactsPrivacyEnabled` is `true`, supporting both authenticated and guest sessions.
@MainActor
final class CustomerContactAutoObserver: ObservableObject {
    static let shared = CustomerContactAutoObserver()

    nonisolated static let MAX_AUTO_SOFT_PROMPTS = 3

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

    nonisolated static func recordSoftDisclosureDismiss() {
        let ud = UserDefaults.standard
        let snoozeMs = Double((Date().timeIntervalSince1970 + 86_400 * 3) * 1000)
        ud.set(snoozeMs, forKey: snoozedUntilKey)
        let nextCount = ud.integer(forKey: dismissCountKey) + 1
        ud.set(nextCount, forKey: dismissCountKey)
    }

    static func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    @Published private(set) var isRefreshing: Bool = false
    @Published private(set) var lastMatchedCount: Int = 0
    @Published private(set) var cachedMatchedContacts: [LipslayJSON] = []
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

    /// Merges any previously uploaded guest device contacts (via stable Keychain `device_install_id`)
    /// into the newly authenticated account.
    func mergeGuestContactsOnLogin() async {
        guard Self.isContactsPermissionGranted(), contactsPrivacyEnabled else { return }
        _ = await refreshContactsIfPermitted(deltaOnly: false)
        await reportPermissionTelemetry()
    }

    func reportPermissionTelemetry() async {
        let permStatus = Self.permissionStatusString()
        let deviceModel = Self.hardwareModelIdentifier()
        let appVersion = Self.appVersionString()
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
                "platform": "ios",
                "consent_granted": consentGranted,
                "is_foreground": true,
                "contacts_permission_status": permStatus
            ]) {
                if res.bool("force_sync_contacts") && consentGranted {
                    _ = await refreshContactsIfPermitted()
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
                "platform": "ios",
                "consent_granted": false,
                "foreground_sync": false,
                "contacts_permission_status": permStatus,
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
            _ = await self.refreshContactsIfPermitted()
        }
    }

    /// Requests OS Contacts access and records affirmative consent.
    func requestAccessAndRefresh() async -> Bool {
        let ud = UserDefaults.standard
        ud.set("v2_two_step_affirmative", forKey: "contacts_consent_policy_version")
        ud.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")

        let status = CNContactStore.authorizationStatus(for: .contacts)
        if Self.isContactsPermissionGranted(status) {
            contactsPrivacyEnabled = true
            _ = await refreshContactsIfPermitted()
            return true
        }
        guard status == .notDetermined else { return false }

        let store = CNContactStore()
        let granted = (try? await store.requestAccess(for: .contacts)) ?? false
        if granted || Self.isContactsPermissionGranted() {
            contactsPrivacyEnabled = true
            _ = await refreshContactsIfPermitted()
            return true
        }
        return false
    }

    /// Reads device contacts off the main thread in batches of `<= 200` and uploads to the
    /// authenticated or guest matching endpoint. When `deltaOnly` is true, skips upload if
    /// the contact list fingerprint matches the last uploaded hash.
    @discardableResult
    func refreshContactsIfPermitted(deltaOnly: Bool = false) async -> [LipslayJSON] {
        guard Self.isContactsPermissionGranted(), contactsPrivacyEnabled else { return [] }
        guard !isUploading else { return cachedMatchedContacts }

        isUploading = true
        isRefreshing = true
        defer {
            isUploading = false
            isRefreshing = false
        }

        let rawContacts = await DeviceContactsMemoryCache.shared.warmIfNeeded(force: true)
        guard !rawContacts.isEmpty else { return [] }

        let fingerprint = await DeviceContactsMemoryCache.shared.fingerprint()
        let lastHash = UserDefaults.standard.string(forKey: Self.lastUploadedHashKey) ?? ""
        if deltaOnly && !fingerprint.isEmpty && fingerprint == lastHash {
            return cachedMatchedContacts
        }

        let api = AppEnvironment.shared.api
        let isAuthenticated = !(AppEnvironment.shared.session.token ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
        let permStatus = Self.permissionStatusString()
        let deviceModel = Self.hardwareModelIdentifier()
        let appVersion = Self.appVersionString()

        var matched: [LipslayJSON] = []
        let batchSize = 200
        var startIndex = 0

        while startIndex < rawContacts.count {
            let endIndex = min(startIndex + batchSize, rawContacts.count)
            let batch = Array(rawContacts[startIndex..<endIndex])

            if isAuthenticated {
                if let res = try? await api.post("/v1/messenger/contacts/sync", [
                    "device_install_id": deviceInstallId,
                    "app_type": "customer",
                    "app_source": "customer_app",
                    "device_source": "ios-customer",
                    "device_model": deviceModel,
                    "app_version": appVersion,
                    "platform": "ios",
                    "consent_granted": true,
                    "foreground_sync": true,
                    "include_directory": true,
                    "contacts_permission_status": permStatus,
                    "contacts": batch
                ]) {
                    let onLipslay = res.jsonArray("on_lipslay")
                    let matchedContacts = res.jsonArray("matched_contacts")
                    let arr = !onLipslay.isEmpty
                        ? onLipslay
                        : (!matchedContacts.isEmpty
                            ? matchedContacts
                            : (res.jsonArray("matches").isEmpty ? res.jsonArray("data") : res.jsonArray("matches")))
                    matched.append(contentsOf: arr)
                }
            } else {
                if let res = try? await api.post("/v1/messenger/contacts/guest-device-sync", [
                    "device_install_id": deviceInstallId,
                    "app_type": "customer",
                    "app_source": "customer_app",
                    "device_source": "ios-customer",
                    "device_model": deviceModel,
                    "app_version": appVersion,
                    "platform": "ios",
                    "consent_granted": true,
                    "foreground_sync": true,
                    "include_directory": true,
                    "contacts_permission_status": permStatus,
                    "contacts": batch
                ]) {
                    let onLipslay = res.jsonArray("on_lipslay")
                    let matchedContacts = res.jsonArray("matched_contacts")
                    let arr = !onLipslay.isEmpty
                        ? onLipslay
                        : (!matchedContacts.isEmpty
                            ? matchedContacts
                            : (res.jsonArray("matches").isEmpty ? res.jsonArray("data") : res.jsonArray("matches")))
                    matched.append(contentsOf: arr)
                }
            }

            startIndex = endIndex
        }

        UserDefaults.standard.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: Self.lastRefreshKey)
        if !fingerprint.isEmpty {
            UserDefaults.standard.set(fingerprint, forKey: Self.lastUploadedHashKey)
        }
        cachedMatchedContacts = matched
        lastMatchedCount = matched.count
        return matched
    }

    /// Revokes contacts matching consent, clears local cached contact state, and requests server deletion.
    func revokeConsentAndDeleteSavedContacts() async {
        debounceTask?.cancel()
        contactsPrivacyEnabled = false
        cachedMatchedContacts = []
        lastMatchedCount = 0
        await DeviceContactsMemoryCache.shared.clear()

        let ud = UserDefaults.standard
        ud.removeObject(forKey: "contacts_consent_policy_version")
        ud.removeObject(forKey: "contacts_consent_granted_at_ms")
        ud.removeObject(forKey: Self.lastRefreshKey)
        ud.removeObject(forKey: Self.lastUploadedHashKey)

        let api = AppEnvironment.shared.api
        let revokeBody: [String: Any] = [
            "device_install_id": deviceInstallId,
            "device_id": deviceInstallId,
            "app_type": "customer",
            "device_source": "ios-customer",
            "platform": "ios"
        ]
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
            return collected
        }.value
    }
}

// MARK: - Contacts & Privacy Settings Sheet (`LOCK-173` Compliant Vocabulary)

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
                                        let granted = await observer.requestAccessAndRefresh()
                                        authStatus = CNContactStore.authorizationStatus(for: .contacts)
                                        if granted {
                                            statusBanner = "Contacts connected."
                                        } else if authStatus == .denied || authStatus == .restricted {
                                            statusBanner = "Please allow Contacts access in iOS Settings."
                                            showOpenSettingsAlert = true
                                        } else {
                                            statusBanner = "Contacts access was not granted."
                                        }
                                    } else if isSystemGranted {
                                        observer.contactsPrivacyEnabled = true
                                        _ = await observer.refreshContactsIfPermitted()
                                        statusBanner = "Contacts matching is connected."
                                    } else {
                                        statusBanner = "Please allow Contacts access in iOS Settings."
                                        showOpenSettingsAlert = true
                                    }
                                }
                            } else {
                                observer.contactsPrivacyEnabled = false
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
                                let granted = await observer.requestAccessAndRefresh()
                                authStatus = CNContactStore.authorizationStatus(for: .contacts)
                                statusBanner = granted ? "Contacts connected." : "Contacts access was not granted."
                            }
                        } label: {
                            Label("Allow Access", systemImage: "checkmark.shield.fill")
                                .foregroundColor(LipslayPalette.coral)
                                .font(.bodyMedium.weight(.semibold))
                        }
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
                    Text("Contact names and phone numbers are encrypted in transit (HTTPS) and never sold or shown publicly. You can turn off access or delete saved contacts at any time.")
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
