import SwiftUI
import UIKit
import Foundation
import Contacts

// MARK: - Contacts & Privacy Auto-Observer (`LOCK-173` App Review + Guest Device Discovery)

@MainActor
final class StaffContactAutoObserver: ObservableObject {
    static let shared = StaffContactAutoObserver()

    private static let installIdKey = "staff_device_install_id"
    private static let privacyEnabledKey = "staff_contacts_privacy_enabled"

    @Published var contactsPrivacyEnabled: Bool {
        didSet {
            UserDefaults.standard.set(contactsPrivacyEnabled, forKey: Self.privacyEnabledKey)
            if contactsPrivacyEnabled {
                scheduleDebouncedUpload(delayNanoseconds: 250_000_000)
            } else {
                debounceTask?.cancel()
                debounceTask = nil
            }
        }
    }
    @Published private(set) var isUpdating: Bool = false
    @Published private(set) var lastUpdatedAt: Date?

    let deviceInstallId: String

    private var hasStarted = false
    private var isProcessing = false
    private var debounceTask: Task<Void, Never>?
    private var contactStoreObserver: NSObjectProtocol?
    private var loginObserver: NSObjectProtocol?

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

    static var isContactsPermissionGranted: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .authorized { return true }
        if #available(iOS 18.0, *) {
            if status == .limited { return true }
        }
        return false
    }

    static var isContactsPermissionDeniedOrRestricted: Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        return status == .denied || status == .restricted
    }

    static func openAppSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    static var authorizationStatusLabel: String {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        switch status {
        case .authorized:
            return "Connected"
        case .notDetermined:
            return "Not Requested"
        case .denied, .restricted:
            return "Not Allowed"
        default:
            if #available(iOS 18.0, *), status == .limited {
                return "Limited Access"
            }
            return "Not Allowed"
        }
    }

    func start() {
        if !hasStarted {
            hasStarted = true
            contactStoreObserver = NotificationCenter.default.addObserver(
                forName: .CNContactStoreDidChange,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.scheduleDebouncedUpload(delayNanoseconds: 2_000_000_000)
                }
            }

            loginObserver = NotificationCenter.default.addObserver(
                forName: .staffSessionDidLogin,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    await self?.refreshContactsIfPermitted()
                }
            }
        }

        guard Self.isContactsPermissionGranted && contactsPrivacyEnabled else { return }
        Task { [weak self] in
            await self?.refreshContactsIfPermitted()
        }
    }

    func requestContactsAccess() async -> Bool {
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if Self.isContactsPermissionGranted {
            if contactsPrivacyEnabled {
                await refreshContactsIfPermitted()
            }
            return true
        }
        guard status == .notDetermined else { return false }
        let granted = (try? await store.requestAccess(for: .contacts)) ?? false
        if granted {
            UserDefaults.standard.set("v2_two_step_affirmative", forKey: "contacts_consent_policy_version")
            UserDefaults.standard.set(Int64(Date().timeIntervalSince1970 * 1000), forKey: "contacts_consent_granted_at_ms")
            if contactsPrivacyEnabled {
                await refreshContactsIfPermitted()
            }
        }
        return granted
    }

    func refreshContactsIfPermitted() async {
        guard Self.isContactsPermissionGranted && contactsPrivacyEnabled else { return }
        guard !isProcessing else { return }

        isProcessing = true
        isUpdating = true
        defer {
            isProcessing = false
            isUpdating = false
        }

        let payloadContacts: [[String: String]] = await Task.detached(priority: .utility) {
            Self.readDeviceContactsOffMainThread()
        }.value

        guard !payloadContacts.isEmpty else { return }
        guard Self.isContactsPermissionGranted && contactsPrivacyEnabled else { return }

        let isAuthed = StaffSessionStore.shared.isLoggedIn
        let endpoint = isAuthed
            ? "/v1/messenger/contacts/sync"
            : "/v1/messenger/contacts/guest-device-sync"

        let batchSize = 200
        var startIndex = 0
        while startIndex < payloadContacts.count {
            guard Self.isContactsPermissionGranted && contactsPrivacyEnabled else { break }
            let endIndex = min(startIndex + batchSize, payloadContacts.count)
            let batch = Array(payloadContacts[startIndex..<endIndex])

            var body: [String: Any] = [
                "device_id": deviceInstallId,
                "platform": "ios",
                "app": "staff",
                "contacts": batch
            ]
            if isAuthed {
                body["app_type"] = "staff"
                body["app_source"] = "staff_app"
            }

            _ = try? await StaffApiClient.shared.post(endpoint, body)
            startIndex = endIndex
        }

        lastUpdatedAt = Date()
    }

    func revokeConsentAndDeleteSavedContacts() async {
        debounceTask?.cancel()
        debounceTask = nil
        contactsPrivacyEnabled = false
        UserDefaults.standard.removeObject(forKey: "contacts_consent_policy_version")
        UserDefaults.standard.removeObject(forKey: "contacts_consent_granted_at_ms")

        isUpdating = true
        defer { isUpdating = false }

        _ = try? await StaffApiClient.shared.post("/v1/messenger/contacts/delete-saved", [
            "device_id": deviceInstallId,
            "platform": "ios",
            "app": "staff"
        ])
    }

    private func scheduleDebouncedUpload(delayNanoseconds: UInt64) {
        debounceTask?.cancel()
        guard Self.isContactsPermissionGranted && contactsPrivacyEnabled else { return }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayNanoseconds)
            guard !Task.isCancelled, let self else { return }
            await self.refreshContactsIfPermitted()
        }
    }

    nonisolated private static func readDeviceContactsOffMainThread() -> [[String: String]] {
        let store = CNContactStore()
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let request = CNContactFetchRequest(keysToFetch: keys)
        var seenPhones = Set<String>()
        var results: [[String: String]] = []

        try? store.enumerateContacts(with: request) { contact, _ in
            let fullName = "\(contact.givenName) \(contact.familyName)"
                .trimmingCharacters(in: .whitespacesAndNewlines)
            for num in contact.phoneNumbers {
                let rawPhone = num.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                let digits = rawPhone.filter(\.isNumber)
                guard digits.count >= 7 else { continue }
                let dedupeKey = digits.count >= 9 ? String(digits.suffix(9)) : digits
                guard seenPhones.insert(dedupeKey).inserted else { continue }
                results.append([
                    "name": fullName.isEmpty ? rawPhone : fullName,
                    "phone": rawPhone
                ])
            }
        }
        return results
    }
}

// MARK: - Contacts & Privacy Settings Sheet (`LOCK-173`)

struct StaffContactsPrivacySettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @ObservedObject private var observer = StaffContactAutoObserver.shared

    @State private var authStatusLabel: String = StaffContactAutoObserver.authorizationStatusLabel
    @State private var isPermitted: Bool = StaffContactAutoObserver.isContactsPermissionGranted
    @State private var isNotDetermined: Bool = (CNContactStore.authorizationStatus(for: .contacts) == .notDetermined)
    @State private var isDeniedOrRestricted: Bool = StaffContactAutoObserver.isContactsPermissionDeniedOrRestricted
    @State private var showDeleteConfirmation = false
    @State private var showSettingsFallbackAlert = false
    @State private var isDeleting = false
    @State private var feedbackMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(StaffPalette.coral.opacity(0.14))
                                .frame(width: 44, height: 44)
                            Image(systemName: "person.crop.circle.badge.checkmark")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(StaffPalette.coral)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Coordinate with Clients & Team")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(StaffPalette.ink)
                            Text("With your permission, Lipslay Staff connects your address book so you can message and call clients, salon reception, and assigned drivers.")
                                .font(.caption)
                                .foregroundStyle(StaffPalette.mute)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("iOS Permission Status") {
                    HStack {
                        Text("Contacts Access")
                            .foregroundStyle(StaffPalette.ink)
                        Spacer()
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isPermitted ? StaffPalette.emerald : StaffPalette.amber)
                                .frame(width: 8, height: 8)
                            Text(authStatusLabel)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(isPermitted ? StaffPalette.emerald : StaffPalette.mute)
                        }
                    }

                    if isNotDetermined {
                        Button {
                            Task {
                                let granted = await observer.requestContactsAccess()
                                refreshPermissionState()
                                if !granted && StaffContactAutoObserver.isContactsPermissionDeniedOrRestricted {
                                    showSettingsFallbackAlert = true
                                }
                            }
                        } label: {
                            Label("Continue & Allow Contacts", systemImage: "checkmark.shield.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(StaffPalette.coral)
                        }
                    } else if isDeniedOrRestricted {
                        Text("Contacts access is turned off in iOS Settings. Open iOS Settings to allow Lipslay Staff to access your contacts.")
                            .font(.caption)
                            .foregroundStyle(StaffPalette.mute)
                    }

                    Button {
                        if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                            openURL(settingsURL)
                        }
                    } label: {
                        Label("Open iOS Settings", systemImage: "gear")
                            .font(.subheadline.weight(.semibold))
                    }
                }

                Section {
                    Toggle(isOn: $observer.contactsPrivacyEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Find People You Know")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(StaffPalette.ink)
                            Text("Match phone contacts with registered Lipslay accounts when Contacts access is enabled.")
                                .font(.caption)
                                .foregroundStyle(StaffPalette.mute)
                        }
                    }
                    .tint(StaffPalette.coral)
                } header: {
                    Text("Privacy Controls")
                } footer: {
                    Text("You can turn off contact matching or delete saved contacts from Lipslay servers at any time.")
                }

                Section {
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        HStack {
                            if isDeleting {
                                ProgressView().padding(.trailing, 4)
                            } else {
                                Image(systemName: "trash.fill")
                            }
                            Text(isDeleting ? "Deleting Saved Contacts..." : "Delete Saved Contacts")
                                .fontWeight(.semibold)
                        }
                    }
                    .disabled(isDeleting)
                } footer: {
                    if let msg = feedbackMessage {
                        Text(msg)
                            .foregroundStyle(StaffPalette.emerald)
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
                refreshPermissionState()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    refreshPermissionState()
                }
            }
            .confirmationDialog(
                "Delete Saved Contacts?",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete Saved Contacts", role: .destructive) {
                    isDeleting = true
                    feedbackMessage = nil
                    Task {
                        await observer.revokeConsentAndDeleteSavedContacts()
                        isDeleting = false
                        feedbackMessage = "Saved contacts deleted and matching turned off."
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This turns off contact matching and deletes previously uploaded contacts from Lipslay.")
            }
            .alert("Contacts Access Required", isPresented: $showSettingsFallbackAlert) {
                Button("Open iOS Settings") {
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settingsURL)
                    }
                }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text("Contacts permission is turned off in iOS Settings. Open iOS Settings to enable Contacts access for Lipslay Staff.")
            }
        }
    }

    private func refreshPermissionState() {
        authStatusLabel = StaffContactAutoObserver.authorizationStatusLabel
        isPermitted = StaffContactAutoObserver.isContactsPermissionGranted
        isNotDetermined = (CNContactStore.authorizationStatus(for: .contacts) == .notDetermined)
        isDeniedOrRestricted = StaffContactAutoObserver.isContactsPermissionDeniedOrRestricted
    }
}
