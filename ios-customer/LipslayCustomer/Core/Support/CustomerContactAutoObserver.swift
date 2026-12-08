import SwiftUI
import Contacts
import Combine
import UIKit

/// Automatic background-safe Contacts observer and privacy controller (`LOCK-173` compliant).
/// Reads device contacts off the main thread in batches of <= 200 when OS Contacts permission
/// is granted AND `contactsPrivacyEnabled` is `true`, supporting both authenticated and guest sessions.
@MainActor
final class CustomerContactAutoObserver: ObservableObject {
    static let shared = CustomerContactAutoObserver()

    nonisolated static let MAX_AUTO_SOFT_PROMPTS = 3

    private static let installIdKey = "customer_device_install_id"
    private static let privacyEnabledKey = "customer_contacts_privacy_enabled"
    private static let lastRefreshKey = "customer_contacts_last_refresh_ms"
    private nonisolated static let dismissCountKey = "contacts_soft_disclosure_dismiss_count"
    private nonisolated static let snoozedUntilKey = "allow_access_sheet_snoozed_until"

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
        if let existingId = ud.string(forKey: Self.installIdKey), !existingId.isEmpty {
            deviceInstallId = existingId
        } else {
            let generated = UUID().uuidString
            ud.set(generated, forKey: Self.installIdKey)
            deviceInstallId = generated
        }

        if ud.object(forKey: Self.privacyEnabledKey) != nil {
            contactsPrivacyEnabled = ud.bool(forKey: Self.privacyEnabledKey)
        } else {
            contactsPrivacyEnabled = true
        }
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

        if Self.isContactsPermissionGranted() && contactsPrivacyEnabled {
            if UserDefaults.standard.object(forKey: Self.privacyEnabledKey) == nil {
                contactsPrivacyEnabled = true
            }
            Task {
                _ = await refreshContactsIfPermitted()
            }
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
    /// authenticated or guest matching endpoint.
    @discardableResult
    func refreshContactsIfPermitted() async -> [LipslayJSON] {
        guard Self.isContactsPermissionGranted(), contactsPrivacyEnabled else { return [] }
        guard !isUploading else { return cachedMatchedContacts }

        isUploading = true
        isRefreshing = true
        defer {
            isUploading = false
            isRefreshing = false
        }

        let rawContacts = await Self.readContactsOffMainThread()
        guard !rawContacts.isEmpty else { return [] }

        let api = AppEnvironment.shared.api
        let isAuthenticated = !(AppEnvironment.shared.session.token ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty

        var matched: [LipslayJSON] = []
        let batchSize = 200
        var startIndex = 0

        while startIndex < rawContacts.count {
            let endIndex = min(startIndex + batchSize, rawContacts.count)
            let batch = Array(rawContacts[startIndex..<endIndex])

            if isAuthenticated {
                if let res = try? await api.post("/v1/messenger/contacts/sync", [
                    "contacts": batch,
                    "device_id": deviceInstallId
                ]) {
                    let arr = res.jsonArray("matches").isEmpty ? res.jsonArray("data") : res.jsonArray("matches")
                    matched.append(contentsOf: arr)
                }
            } else {
                if let res = try? await api.post("/v1/messenger/contacts/guest-device-sync", [
                    "device_id": deviceInstallId,
                    "platform": "ios",
                    "app": "customer",
                    "contacts": batch
                ]) {
                    let arr = res.jsonArray("matches").isEmpty ? res.jsonArray("data") : res.jsonArray("matches")
                    matched.append(contentsOf: arr)
                }
            }

            startIndex = endIndex
        }

        UserDefaults.standard.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: Self.lastRefreshKey)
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

        let ud = UserDefaults.standard
        ud.removeObject(forKey: "contacts_consent_policy_version")
        ud.removeObject(forKey: "contacts_consent_granted_at_ms")
        ud.removeObject(forKey: Self.lastRefreshKey)

        let api = AppEnvironment.shared.api
        if (try? await api.post("/v1/messenger/contacts/delete-saved", ["device_id": deviceInstallId])) == nil {
            _ = try? await api.post("/v1/messenger/contacts/revoke", ["device_id": deviceInstallId])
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
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var collected: [[String: String]] = []
            try? store.enumerateContacts(with: request) { contact, _ in
                let fullName = "\(contact.givenName) \(contact.familyName)"
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                for num in contact.phoneNumbers {
                    let phone = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if phone.count >= 7 {
                        collected.append([
                            "name": fullName.isEmpty ? phone : fullName,
                            "phone": phone
                        ])
                    }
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
