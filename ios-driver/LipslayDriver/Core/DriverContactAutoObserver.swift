import SwiftUI
import UIKit
import Contacts
import Combine

// MARK: - Automatic Contacts Observer & Privacy Controls (`LOCK-173`)
@MainActor
final class DriverContactAutoObserver: ObservableObject {
    static let shared = DriverContactAutoObserver()

    nonisolated static let maxAutoSoftPrompts = 3
    private static let installIdKey = "driver_device_install_id"
    private static let privacyEnabledKey = "driver_contacts_privacy_enabled"
    private static let dismissCountKey = "contacts_soft_disclosure_dismiss_count"
    private static let snoozedUntilKey = "allow_access_sheet_snoozed_until"

    @Published var contactsPrivacyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(contactsPrivacyEnabled, forKey: Self.privacyEnabledKey)
            if contactsPrivacyEnabled && isPermissionGranted {
                scheduleDebouncedUpload(immediate: true)
            }
        }
    }
    @Published var authorizationStatus: CNAuthorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    @Published var isUpdatingContacts: Bool = false
    @Published var lastStatusMessage: String?

    let deviceInstallId: String

    private var hasStarted = false
    private var changeObserver: NSObjectProtocol?
    private var debounceTask: Task<Void, Never>?

    var isPermissionGranted: Bool {
        authorizationStatus == .authorized || authorizationStatus.rawValue == 4 // .limited on iOS 18+
    }

    var isLimitedAccess: Bool {
        authorizationStatus.rawValue == 4
    }

    var isPermissionDeniedOrRestricted: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    var canAutoPresentSoftDisclosure: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        guard status == .notDetermined else { return false }
        let ud = UserDefaults.standard
        guard ud.string(forKey: "contacts_consent_policy_version") != "v2_two_step_affirmative" else { return false }
        let dismissCount = ud.integer(forKey: Self.dismissCountKey)
        let snoozedUntilMs = Int64(ud.double(forKey: Self.snoozedUntilKey))
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        return dismissCount < Self.maxAutoSoftPrompts && snoozedUntilMs <= nowMs
    }

    func recordSoftDisclosureDismissal() {
        let ud = UserDefaults.standard
        let snoozeMs = Double((Date().timeIntervalSince1970 + 86_400 * 3) * 1000)
        ud.set(snoozeMs, forKey: Self.snoozedUntilKey)
        let nextCount = ud.integer(forKey: Self.dismissCountKey) + 1
        ud.set(nextCount, forKey: Self.dismissCountKey)
    }

    private init() {
        let ud = UserDefaults.standard
        if let existingId = ud.string(forKey: Self.installIdKey), !existingId.isEmpty {
            self.deviceInstallId = existingId
        } else {
            let newId = UUID().uuidString
            ud.set(newId, forKey: Self.installIdKey)
            self.deviceInstallId = newId
        }

        if ud.object(forKey: Self.privacyEnabledKey) == nil {
            ud.set(true, forKey: Self.privacyEnabledKey)
            self.contactsPrivacyEnabled = true
        } else {
            self.contactsPrivacyEnabled = ud.bool(forKey: Self.privacyEnabledKey)
        }
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = CNContactStore.authorizationStatus(for: .contacts)
    }

    func start() {
        refreshAuthorizationStatus()
        if !hasStarted {
            hasStarted = true
            changeObserver = NotificationCenter.default.addObserver(
                forName: .CNContactStoreDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedUpload(immediate: false)
                }
            }
        }

        if isPermissionGranted && contactsPrivacyEnabled {
            scheduleDebouncedUpload(immediate: true)
        }
    }

    private func scheduleDebouncedUpload(immediate: Bool) {
        debounceTask?.cancel()
        debounceTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if !immediate {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
            guard !Task.isCancelled else { return }
            await self.performContactsUploadIfEligible()
        }
    }

    func requestAccessAndRefresh() async -> Bool {
        let ud = UserDefaults.standard
        ud.set("v2_two_step_affirmative", forKey: "contacts_consent_policy_version")
        ud.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")

        let current = CNContactStore.authorizationStatus(for: .contacts)
        authorizationStatus = current
        if current == .authorized || current.rawValue == 4 {
            if contactsPrivacyEnabled {
                await performContactsUploadIfEligible()
            }
            return true
        }
        guard current == .notDetermined else {
            return false
        }

        let store = CNContactStore()
        let granted = (try? await store.requestAccess(for: .contacts)) ?? false
        refreshAuthorizationStatus()
        if granted || isPermissionGranted {
            if contactsPrivacyEnabled {
                await performContactsUploadIfEligible()
            }
            return true
        }
        return false
    }

    func performContactsUploadIfEligible() async {
        refreshAuthorizationStatus()
        guard isPermissionGranted && contactsPrivacyEnabled else { return }
        guard !isUpdatingContacts else { return }

        isUpdatingContacts = true
        defer { isUpdatingContacts = false }

        let extracted = await Self.readLocalContactsOffMainThread()
        guard !extracted.isEmpty else { return }

        let authed = DriverSessionStore.shared.isLoggedIn
        let installId = deviceInstallId

        await Task.detached(priority: .utility) {
            let batchSize = 200
            var idx = 0
            while idx < extracted.count {
                let end = min(idx + batchSize, extracted.count)
                let batch = Array(extracted[idx..<end])
                if authed {
                    _ = try? await DriverApiClient.shared.post("/v1/messenger/contacts/sync", body: [
                        "app_type": "driver",
                        "app_source": "driver_app",
                        "device_id": installId,
                        "contacts": batch
                    ])
                } else {
                    _ = try? await DriverApiClient.shared.request(
                        "POST",
                        path: "/v1/messenger/contacts/guest-device-sync",
                        body: [
                            "device_id": installId,
                            "platform": "ios",
                            "app": "driver",
                            "contacts": batch
                        ],
                        withAuth: false
                    )
                }
                idx = end
            }
        }.value
    }

    func revokeConsentAndDeleteSavedContacts() async {
        debounceTask?.cancel()
        contactsPrivacyEnabled = false
        UserDefaults.standard.set(false, forKey: Self.privacyEnabledKey)
        UserDefaults.standard.removeObject(forKey: "contacts_consent_policy_version")
        UserDefaults.standard.removeObject(forKey: "contacts_consent_granted_at_ms")

        isUpdatingContacts = true
        defer { isUpdatingContacts = false }

        let authed = DriverSessionStore.shared.isLoggedIn
        let payload: [String: Any] = [
            "device_id": deviceInstallId,
            "platform": "ios",
            "app": "driver"
        ]
        if authed {
            _ = try? await DriverApiClient.shared.post("/v1/messenger/contacts/delete-saved", body: payload)
        } else {
            _ = try? await DriverApiClient.shared.request(
                "POST",
                path: "/v1/messenger/contacts/delete-saved",
                body: payload,
                withAuth: false
            )
        }
        lastStatusMessage = "Saved contacts deleted and contact sharing paused."
    }

    private nonisolated static func readLocalContactsOffMainThread() async -> [[String: String]] {
        await Task.detached(priority: .utility) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor
            ]
            let request = CNContactFetchRequest(keysToFetch: keys)
            var result: [[String: String]] = []
            var seenDigits = Set<String>()

            try? store.enumerateContacts(with: request) { contact, _ in
                let fullName = "\(contact.givenName) \(contact.familyName)"
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                for num in contact.phoneNumbers {
                    let phone = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    let digits = phone.filter { $0.isNumber }
                    guard digits.count >= 7 else { continue }
                    let dedupKey = digits.count >= 9 ? String(digits.suffix(9)) : digits
                    guard !seenDigits.contains(dedupKey) else { continue }
                    seenDigits.insert(dedupKey)
                    result.append([
                        "name": fullName.isEmpty ? phone : fullName,
                        "phone": phone
                    ])
                }
            }
            return result
        }.value
    }
}

// MARK: - Contacts & Privacy Settings Sheet (`LOCK-173`)
struct DriverContactsPrivacySettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var observer = DriverContactAutoObserver.shared
    @State private var showDeleteConfirm = false
    @State private var showDeniedSettingsAlert = false
    @State private var isDeleting = false

    private var statusBadge: (text: String, color: Color) {
        if !observer.contactsPrivacyEnabled {
            return ("Paused", DriverPalette.amber)
        }
        if observer.isLimitedAccess {
            return ("Limited Access", DriverTheme.teal)
        }
        if observer.isPermissionGranted {
            return ("Connected", DriverTheme.emerald)
        }
        if observer.authorizationStatus == .denied || observer.authorizationStatus == .restricted {
            return ("Permission Off", DriverPalette.danger)
        }
        return ("Not Connected", DriverTheme.textMuted)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(statusBadge.color.opacity(0.18))
                                .frame(width: 44, height: 44)
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.title3.weight(.bold))
                                .foregroundStyle(statusBadge.color)
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Team Contact Matching")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(DriverTheme.ink)
                            Text("Find dispatchers, salon specialists, and fleet teammates you know.")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                        Spacer()
                        Text(statusBadge.text)
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(statusBadge.color)
                            .clipShape(Capsule())
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(DriverTheme.surface)

                    Toggle(isOn: $observer.contactsPrivacyEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Match Contacts with Team")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(DriverTheme.ink)
                            Text("Automatically find dispatch & salon partners when your address book updates.")
                                .font(.caption2)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                    }
                    .tint(DriverTheme.emerald)
                    .listRowBackground(DriverTheme.surface)
                } header: {
                    Text("Privacy Controls")
                        .foregroundStyle(DriverTheme.textMuted)
                }

                Section {
                    if !observer.isPermissionGranted {
                        Button {
                            observer.refreshAuthorizationStatus()
                            if observer.isPermissionDeniedOrRestricted {
                                showDeniedSettingsAlert = true
                            } else {
                                Task {
                                    let granted = await observer.requestAccessAndRefresh()
                                    if !granted && observer.isPermissionDeniedOrRestricted {
                                        showDeniedSettingsAlert = true
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Image(systemName: "checkmark.shield.fill")
                                    .foregroundStyle(DriverTheme.teal)
                                Text("Continue & Allow Contacts")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(DriverTheme.ink)
                                Spacer()
                                if observer.isUpdatingContacts {
                                    ProgressView().tint(DriverTheme.teal)
                                }
                            }
                        }
                        .listRowBackground(DriverTheme.surface)
                    }

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack {
                            Image(systemName: "gearshape.fill")
                                .foregroundStyle(DriverPalette.navBlue)
                            Text("Open iOS Settings")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(DriverTheme.ink)
                            Spacer()
                            Image(systemName: "arrow.up.forward.app")
                                .font(.caption)
                                .foregroundStyle(DriverTheme.textMuted)
                        }
                    }
                    .listRowBackground(DriverTheme.surface)
                } header: {
                    Text("iOS Contacts Permission")
                        .foregroundStyle(DriverTheme.textMuted)
                }

                Section {
                    Button(role: .destructive) {
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            if isDeleting {
                                ProgressView()
                                    .tint(DriverPalette.danger)
                                    .padding(.trailing, 4)
                            } else {
                                Image(systemName: "trash.fill")
                                    .foregroundStyle(DriverPalette.danger)
                            }
                            Text("Delete Saved Contacts")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(DriverPalette.danger)
                            Spacer()
                        }
                    }
                    .disabled(isDeleting)
                    .listRowBackground(DriverTheme.surface)
                } header: {
                    Text("Saved Data")
                        .foregroundStyle(DriverTheme.textMuted)
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if let note = observer.lastStatusMessage, !note.isEmpty {
                            Text(note)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(DriverTheme.emerald)
                        }
                        Text("Contacts are uploaded encrypted over HTTPS solely to help you connect with dispatch, salon partners, and fleet teammates. They are never sold or shown publicly.")
                            .font(.caption2)
                            .foregroundStyle(DriverTheme.textMuted)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DriverTheme.background.ignoresSafeArea())
            .navigationTitle("Contacts & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(DriverTheme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                observer.refreshAuthorizationStatus()
            }
            .alert("Contacts Access Disabled", isPresented: $showDeniedSettingsAlert) {
                Button("Open iOS Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for dispatch and fleet team matching.")
            }
            .confirmationDialog(
                "Delete Saved Contacts?",
                isPresented: $showDeleteConfirm,
                titleVisibility: .visible
            ) {
                Button("Delete Saved Contacts", role: .destructive) {
                    isDeleting = true
                    Task {
                        await observer.revokeConsentAndDeleteSavedContacts()
                        isDeleting = false
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This removes your previously matched contact directory from Lipslay servers and pauses automatic contact matching.")
            }
        }
    }
}
