import SwiftUI
import UIKit

public struct ContactsView: View {
    public init() {}

    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var searchText = ""
    @State private var showNewGroupSheet = false
    @State private var showNewContactSheet = false
    @State private var isFindingContacts = false
    @State private var navigationTarget: ThreadNavigationTarget?
    @State private var showThreadDestination = false

    private var palette: VelCallPalette { VelCallTheme.palette(for: colorScheme) }

    private var filteredContacts: [VCUser] {
        let contacts = store.syncedContacts
        guard !searchText.isEmpty else { return contacts }
        return contacts.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            ($0.phone ?? "").localizedCaseInsensitiveContains(searchText) ||
            $0.about.localizedCaseInsensitiveContains(searchText)
        }
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    AtelierGlassTopBar(palette: palette) {
                        HStack {
                            Text(store.tr("contacts"))
                                .font(.system(size: 28, weight: .bold, design: .serif))
                                .foregroundColor(palette.textPrimary)
                            Spacer()
                            Button {
                                Task { await store.refreshInbox(useETag: true) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(palette.goldInk)
                                    .frame(width: 36, height: 36)
                                    .background(palette.card, in: Circle())
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                    }

                    ScrollView {
                        VStack(spacing: 16) {
                            quickActions
                            contactsList
                        }
                        .padding(16)
                    }
                }
            }
            .navigationDestination(isPresented: $showThreadDestination) {
                if let target = navigationTarget {
                    ThreadView(conversation: target.conversation)
                }
            }
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(store.tr("search_contacts"))
            )
            .sheet(isPresented: $showNewGroupSheet) {
                NewGroupSheet(contacts: store.syncedContacts)
            }
            .sheet(isPresented: $showNewContactSheet) {
                NewContactSheet { conversation in
                    navigationTarget = ThreadNavigationTarget(conversation: conversation)
                showThreadDestination = true
                }
            }
        }
    }

    private var quickActions: some View {
        HStack(spacing: 12) {
            quickActionCard(
                title: store.tr("new_group"),
                systemImage: "person.3.fill",
                tint: palette.blue
            ) {
                showNewGroupSheet = true
            }
            quickActionCard(
                title: store.tr("new_contact"),
                systemImage: "person.crop.circle.badge.plus",
                tint: palette.teal
            ) {
                showNewContactSheet = true
            }
            quickActionCard(
                title: store.tr("find_contacts"),
                systemImage: "antenna.radiowaves.left.and.right",
                tint: palette.gold
            ) {
                isFindingContacts = true
                Task {
                    await store.syncPhoneContacts()
                    await MainActor.run {
                        isFindingContacts = false
                    }
                }
            }
        }
    }

    private func quickActionCard(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(tint)
                    .frame(width: 48, height: 48)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(palette.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .padding(.horizontal, 8)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(palette.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var contactsList: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.tr("contacts"))
                .font(.system(size: 18, weight: .bold, design: .serif))
                .foregroundColor(palette.textPrimary)
                .padding(.top, 4)

            if filteredContacts.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .font(.system(size: 40))
                        .foregroundColor(palette.textTertiary)
                    Text(store.tr("no_contacts_found"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(palette.textTertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(filteredContacts) { person in
                        contactRow(person)
                    }
                }
            }
        }
    }

    private func contactRow(_ person: VCUser) -> some View {
        HStack(spacing: 12) {
            LuxuryAvatarView(
                name: person.name,
                size: 48,
                isOnline: person.isOnline,
                palette: palette,
                userId: person.id,
                avatarUrl: person.avatar,
                hasRing: false,
                ringSeen: false
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(person.name)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundColor(palette.textPrimary)
                if let phone = person.phone, !phone.isEmpty {
                    Text(phone)
                        .font(.system(size: 13, weight: .regular, design: .rounded))
                        .foregroundColor(palette.textSecondary)
                }
                if !person.about.isEmpty {
                    Text(person.about)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundColor(palette.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer()
            HStack(spacing: 16) {
                Button {
                    Task { await store.startCallToUser(peerId: person.id, peerName: person.name, conversationId: nil, video: false) }
                } label: {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.teal)
                        .frame(width: 36, height: 36)
                        .background(palette.teal.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    Task { await store.startCallToUser(peerId: person.id, peerName: person.name, conversationId: nil, video: true) }
                } label: {
                    Image(systemName: "video.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(palette.blue)
                        .frame(width: 36, height: 36)
                        .background(palette.blue.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(palette.hairline, lineWidth: 1))
        .contentShape(Rectangle())
        .onTapGesture {
            Task {
                if let conversation = await store.openOrCreateDirectChat(with: person) {
                    navigationTarget = ThreadNavigationTarget(conversation: conversation)
                showThreadDestination = true
                }
            }
        }
    }
}

private struct ThreadNavigationTarget: Identifiable {
    let id = UUID()
    let conversation: VCConversation
}

private struct NewGroupSheet: View {
    let contacts: [VCUser]
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var groupTitle = ""
    @State private var selectedMemberIds = Set<Int>()
    @State private var isCreating = false

    private var palette: VelCallPalette { VelCallTheme.palette(for: colorScheme) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Group Name")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(palette.textSecondary)
                    TextField("Enter group name", text: $groupTitle)
                        .textFieldStyle(.plain)
                        .padding(14)
                        .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .foregroundColor(palette.textPrimary)
                }
                .padding(.horizontal, 16)

                Text("Add Members")
                    .font(.system(size: 18, weight: .bold, design: .serif))
                    .foregroundColor(palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)

                List {
                    ForEach(contacts) { contact in
                        Button {
                            if selectedMemberIds.contains(contact.id) {
                                selectedMemberIds.remove(contact.id)
                            } else {
                                selectedMemberIds.insert(contact.id)
                            }
                        } label: {
                            HStack {
                                LuxuryAvatarView(
                                    name: contact.name,
                                    size: 40,
                                    isOnline: contact.isOnline,
                                    palette: palette,
                                    userId: contact.id,
                                    avatarUrl: contact.avatar,
                                    hasRing: false,
                                    ringSeen: false
                                )
                                VStack(alignment: .leading) {
                                    Text(contact.name)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(palette.textPrimary)
                                    if let phone = contact.phone {
                                        Text(phone)
                                            .font(.system(size: 12))
                                            .foregroundColor(palette.textTertiary)
                                    }
                                }
                                Spacer()
                                Image(systemName: selectedMemberIds.contains(contact.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(selectedMemberIds.contains(contact.id) ? palette.gold : palette.textTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .background(palette.bg)

                Button {
                    createGroup()
                } label: {
                    HStack {
                        if isCreating {
                            ProgressView().tint(palette.goldInk)
                        } else {
                            Image(systemName: "arrow.right.circle.fill")
                        }
                        Text(isCreating ? "Creating..." : "Create Group")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(palette.goldInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(palette.gold, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .opacity(isCreating ? 0.7 : 1)
                }
                .buttonStyle(.plain)
                .disabled(groupTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || selectedMemberIds.isEmpty || isCreating)
                .padding(.horizontal, 16)
                .padding(.bottom, 16)
            }
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("New Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(palette.textPrimary)
                }
            }
        }
    }

    private func createGroup() {
        let members = contacts.filter { selectedMemberIds.contains($0.id) }
        isCreating = true
        Task {
            if let conversation = await store.createNewGroupChat(title: groupTitle, members: members) {
                await MainActor.run {
                    isCreating = false
                    store.showToast("Group created")
                    dismiss()
                }
            } else {
                await MainActor.run {
                    isCreating = false
                    store.showToast("Failed to create group")
                }
            }
        }
    }
}

private struct NewContactSheet: View {
    let onConversation: (VCConversation) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var name = ""
    @State private var phone = ""
    @State private var isStarting = false

    private var palette: VelCallPalette { VelCallTheme.palette(for: colorScheme) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("Full Name", text: $name)
                    .textFieldStyle(.plain)
                    .padding(14)
                    .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundColor(palette.textPrimary)

                TextField("Phone Number", text: $phone)
                    .keyboardType(.phonePad)
                    .textFieldStyle(.plain)
                    .padding(14)
                    .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundColor(palette.textPrimary)

                Button {
                    startChat()
                } label: {
                    HStack {
                        if isStarting {
                            ProgressView().tint(palette.onGold)
                        } else {
                            Image(systemName: "message.fill")
                        }
                        Text(isStarting ? "Starting..." : "Start Chat")
                            .font(.system(size: 16, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(palette.onGold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(palette.gold, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || phone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isStarting)

                Spacer()
            }
            .padding(16)
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("New Contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(palette.textPrimary)
                }
            }
        }
    }

    private func startChat() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        isStarting = true
        VelCallHaptics.light()
        Task {
            if let conversation = await store.startChatWithPhone(name: trimmedName, rawPhone: trimmedPhone) {
                await MainActor.run {
                    isStarting = false
                    onConversation(conversation)
                    dismiss()
                }
            } else {
                await MainActor.run {
                    isStarting = false
                }
            }
        }
    }
}

public struct ProfileSettingsView: View {
    public init() {}

    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var searchText = ""
    @State private var showEditProfileSheet = false
    @State private var showQRSheet = false
    @State private var showDeleteConfirmation = false
    @State private var showLogoutConfirmation = false
    @State private var plusCheckoutInProgress = false
    @State private var appearanceMode: String = "System"
    @State private var hideBlueTicks = false
    @State private var hideOnline = false
    @State private var hideTyping = false
    @State private var antiDeleteVault = false

    private var palette: VelCallPalette { VelCallTheme.palette(for: colorScheme) }
    private var currentUser: VCUser? { store.currentUser }

    private var preferredScheme: ColorScheme? {
        if appearanceMode == "Light" { return .light }
        if appearanceMode == "Dark" { return .dark }
        return nil
    }

    private var defaultPlusPlans: [VCPlusPlan] {
        [
            VCPlusPlan(
                code: "monthly",
                name: "VelCall Plus Monthly",
                priceUsd: 2.99,
                priceAed: 9,
                interval: "month",
                savingsBadge: nil,
                features: ["Hide Blue Ticks", "Hide Online & Last Seen", "Hide Typing Indicator", "Anti-Delete Private Vault"]
            ),
            VCPlusPlan(
                code: "yearly",
                name: "VelCall Plus Yearly",
                priceUsd: 24.99,
                priceAed: 75,
                interval: "year",
                savingsBadge: "Best Value",
                features: ["All Monthly features", "Priority Support"]
            ),
            VCPlusPlan(
                code: "lifetime",
                name: "VelCall Plus Lifetime",
                priceUsd: 8.99,
                priceAed: 25,
                interval: "one-time",
                savingsBadge: "One-Time",
                features: ["All features forever", "Early Access"]
            )
        ]
    }

    private var allSettingsItems: [SettingsItem] {
        [
            SettingsItem(title: store.tr("chats"), icon: "message.fill", route: .chats),
            SettingsItem(title: store.tr("notifications"), icon: "bell.fill", route: .notifications),
            SettingsItem(title: store.tr("two_step_pin"), icon: "lock.fill", route: .twoStep),
            SettingsItem(title: store.tr("encrypted_backup"), icon: "externaldrive.fill.badge.checkmark", route: .backup),
            SettingsItem(title: store.tr("storage_data"), icon: "internaldrive.fill", route: .storage),
            SettingsItem(title: store.tr("starred_messages"), icon: "star.fill", route: .starred),
            SettingsItem(title: store.tr("status_hub"), icon: "circle.dashed", route: .statusHub),
            SettingsItem(title: store.tr("call_history"), icon: "phone.fill", route: .callHistory),
            SettingsItem(title: store.tr("channels_communities"), icon: "megaphone.fill", route: .channels),
            SettingsItem(title: store.tr("linked_devices"), icon: "laptopcomputer.and.iphone", route: .linkedDevices),
            SettingsItem(title: store.tr("language"), icon: "globe", route: .language),
            SettingsItem(title: store.tr("help_diagnostics"), icon: "wrench.and.screwdriver.fill", route: .help)
        ]
    }

    private var filteredSettingsItems: [SettingsItem] {
        guard !searchText.isEmpty else { return allSettingsItems }
        return allSettingsItems.filter { $0.title.localizedCaseInsensitiveContains(searchText) }
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                AtelierGlassTopBar(palette: palette) {
                    HStack {
                        Text(store.tr("profile"))
                            .font(.system(size: 26, weight: .bold))
                            .foregroundColor(palette.textPrimary)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                }

                List {
                    if searchText.isEmpty {
                        profileHeaderSection
                        encryptionStatusSection
                        plusSection
                        privacyTogglesSection
                        appearanceSection
                        inviteSection
                        accountActionsSection
                    }
                    settingsLinksSection
                }
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .background(palette.bg)
            }
            .background(palette.bg.ignoresSafeArea())
            .searchable(
                text: $searchText,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(store.tr("search_settings"))
            )
            .sheet(isPresented: $showEditProfileSheet) {
                EditProfileSheet()
            }
            .sheet(isPresented: $showQRSheet) {
                ProfileQRCodeSheetView()
            }
            .confirmationDialog(
                store.tr("logout_confirm"),
                isPresented: $showLogoutConfirmation,
                titleVisibility: .visible
            ) {
                Button(store.tr("logout"), role: .destructive) { store.logout() }
                Button(store.tr("cancel"), role: .cancel) { }
            }
            .alert(
                store.tr("delete_account"),
                isPresented: $showDeleteConfirmation
            ) {
                Button(store.tr("cancel"), role: .cancel) { }
                Button(store.tr("delete"), role: .destructive) {
                    Task { await store.deleteCurrentAccount() }
                }
            } message: {
                Text(store.tr("delete_account_confirm"))
            }
        }
    }

    @ViewBuilder
    private var profileHeaderSection: some View {
        Section {
            HStack(spacing: 16) {
                LuxuryAvatarView(
                    name: currentUser?.name ?? "VelCall User",
                    size: 72,
                    isOnline: currentUser?.isOnline ?? false,
                    palette: palette,
                    userId: currentUser?.id ?? 0,
                    avatarUrl: currentUser?.avatar,
                    hasRing: true,
                    ringSeen: false
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(currentUser?.name ?? store.tr("velcall_user"))
                        .font(.system(size: 20, weight: .bold, design: .serif))
                        .foregroundColor(palette.textPrimary)
                    if let phone = currentUser?.phone, !phone.isEmpty {
                        Text(phone)
                            .font(.system(size: 14, weight: .regular))
                            .foregroundColor(palette.textSecondary)
                    }
                    if let about = currentUser?.about, !about.isEmpty {
                        Text(about)
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(palette.textTertiary)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Button {
                    showQRSheet = true
                } label: {
                    Image(systemName: "qrcode")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(palette.goldInk)
                        .frame(width: 44, height: 44)
                        .background(palette.goldSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)

            Button {
                showEditProfileSheet = true
            } label: {
                HStack {
                    Image(systemName: "pencil")
                    Text(store.tr("edit_profile"))
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)
        }

        Section(
            header: Text("MULTI-ACCOUNT SWITCHER")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(palette.textSecondary)
        ) {
            ForEach(store.savedAccounts) { acc in
                let isCurrent = acc.user.id == currentUser?.id
                Button {
                    if !isCurrent {
                        store.switchToSavedAccount(acc)
                    }
                } label: {
                    HStack(spacing: 12) {
                        LuxuryAvatarView(
                            name: acc.user.name,
                            size: 38,
                            isOnline: isCurrent,
                            palette: palette,
                            userId: acc.user.id,
                            avatarUrl: acc.user.avatar,
                            hasRing: false,
                            ringSeen: true
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.user.name)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(palette.textPrimary)
                            if let ph = acc.user.phone, !ph.isEmpty {
                                Text(ph)
                                    .font(.system(size: 12))
                                    .foregroundColor(palette.textSecondary)
                            }
                        }
                        Spacer()
                        if isCurrent {
                            Text("Active")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(palette.goldInk)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(palette.goldSoft, in: Capsule())
                        } else {
                            Text("Switch")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(palette.onGold)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(palette.gold, in: Capsule())
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions {
                    if !isCurrent {
                        Button(role: .destructive) {
                            store.removeSavedAccount(acc.user.id)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                    }
                }
            }

            Button {
                VelCallHaptics.selection()
                store.logout(removeFromSavedAccounts: false)
            } label: {
                Label("Add or Switch Another VelCall Number", systemImage: "person.badge.plus")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(palette.gold)
            }
            .buttonStyle(.plain)
        }
    }

    private var encryptionStatusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 28))
                    .foregroundColor(palette.teal)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ECDH P-256 + AES-256-GCM")
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundColor(palette.textPrimary)
                    Text(store.tr("encryption_active"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(palette.teal)
                }
                Spacer()
                Image(systemName: "checkmark.seal.fill")
                    .foregroundColor(palette.gold)
            }
            .padding(.vertical, 4)
        }
    }

    private var plusSection: some View {
        Section(
            header: Text(store.tr("velcall_plus"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.textSecondary)
        ) {
            let plans = store.plusPlans.isEmpty ? defaultPlusPlans : store.plusPlans
            ForEach(plans) { plan in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(plan.name)
                            .font(.system(size: 17, weight: .bold, design: .serif))
                            .foregroundColor(palette.textPrimary)
                        Text("\(plan.priceAed) AED / \(plan.interval)")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(palette.gold)
                        if let badge = plan.savingsBadge, !badge.isEmpty {
                            Text(badge)
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(palette.goldInk)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(palette.goldSoft, in: Capsule())
                        }
                        ForEach(plan.features, id: \.self) { feature in
                            HStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(palette.teal)
                                Text(feature)
                                    .font(.system(size: 12))
                                    .foregroundColor(palette.textSecondary)
                            }
                        }
                    }
                    Spacer()
                    Button {
                        startPlusCheckout(plan: plan)
                    } label: {
                        if plusCheckoutInProgress {
                            ProgressView().tint(palette.onGold)
                        } else {
                            Text(store.tr("checkout"))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundColor(palette.onGold)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(palette.gold, in: Capsule())
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(plusCheckoutInProgress)
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var privacyTogglesSection: some View {
        Section(
            header: Text(store.tr("ghost_stealth_privacy"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.textSecondary)
        ) {
            privacyToggle(
                title: store.tr("hide_blue_ticks"),
                icon: "eye.slash.fill",
                isOn: Binding(
                    get: { store.privacy.hideBlueTicks },
                    set: { val in
                        store.privacy.hideBlueTicks = val
                        Task {
                            await store.togglePrivacy(
                                key: "hide_blue_ticks",
                                value: val,
                                revert: { store.privacy.hideBlueTicks = !val }
                            )
                        }
                    }
                )
            )
            privacyToggle(
                title: store.tr("hide_online_last_seen"),
                icon: "moon.zzz.fill",
                isOn: Binding(
                    get: { store.privacy.hideOnline },
                    set: { val in
                        store.privacy.hideOnline = val
                        Task {
                            await store.togglePrivacy(
                                key: "hide_online",
                                value: val,
                                revert: { store.privacy.hideOnline = !val }
                            )
                        }
                    }
                )
            )
            privacyToggle(
                title: store.tr("hide_typing_indicator"),
                icon: "keyboard.fill",
                isOn: Binding(
                    get: { store.privacy.hideTyping },
                    set: { val in
                        store.privacy.hideTyping = val
                        Task {
                            await store.togglePrivacy(
                                key: "hide_typing",
                                value: val,
                                revert: { store.privacy.hideTyping = !val }
                            )
                        }
                    }
                )
            )
            privacyToggle(
                title: store.tr("anti_delete_private_vault"),
                icon: "archivebox.fill",
                isOn: Binding(
                    get: { store.privacy.antiDeleteVault },
                    set: { val in
                        store.privacy.antiDeleteVault = val
                        Task {
                            await store.togglePrivacy(
                                key: "anti_delete_vault",
                                value: val,
                                revert: { store.privacy.antiDeleteVault = !val }
                            )
                        }
                    }
                )
            )
        }
    }

    private func privacyToggle(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack {
                Image(systemName: icon)
                    .foregroundColor(palette.gold)
                Text(title)
                    .foregroundColor(palette.textPrimary)
            }
        }
        .tint(palette.gold)
    }

    private var appearanceSection: some View {
        Section(
            header: Text(store.tr("appearance"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(palette.textSecondary)
        ) {
            Picker(selection: $store.appearanceMode) {
                Text(store.tr("system")).tag(0)
                Text(store.tr("glacier_pearl")).tag(1)
                Text(store.tr("noir_titanium")).tag(2)
            } label: {
                HStack {
                    Image(systemName: "circle.lefthalf.filled")
                        .foregroundColor(palette.gold)
                    Text(store.tr("appearance"))
                }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 4)
        }
    }

    private var inviteSection: some View {
        Section {
            ShareLink(item: URL(string: "https://velcall.com")!) {
                HStack {
                    Image(systemName: "gift.fill")
                        .foregroundColor(palette.gold)
                    Text(store.tr("invite_friend"))
                        .foregroundColor(palette.textPrimary)
                    Spacer()
                    Image(systemName: "square.and.arrow.up")
                        .foregroundColor(palette.textTertiary)
                }
            }
        }
    }

    private var accountActionsSection: some View {
        Section {
            Button {
                showLogoutConfirmation = true
            } label: {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                        .foregroundColor(palette.danger)
                    Text(store.tr("logout"))
                        .foregroundColor(palette.danger)
                }
            }
            Button {
                showDeleteConfirmation = true
            } label: {
                HStack {
                    Image(systemName: "trash.fill")
                        .foregroundColor(palette.danger)
                    Text(store.tr("delete_account"))
                        .foregroundColor(palette.danger)
                }
            }
        }
    }

    private var settingsLinksSection: some View {
        Section {
            ForEach(filteredSettingsItems) { item in
                NavigationLink {
                    destination(for: item.route)
                } label: {
                    SettingsRow(title: item.title, icon: item.icon, palette: palette)
                }
            }
        }
    }

    @ViewBuilder
    private func destination(for route: SettingsRoute) -> some View {
        switch route {
        case .chats:
            ChatsSettingsDetailView()
        case .notifications:
            NotificationsSettingsDetailView()
        case .twoStep:
            TwoStepPinSettingsView()
        case .backup:
            EncryptedChatBackupView()
        case .storage:
            StorageAndDataDetailView()
        case .starred:
            StarredMessagesDetailView()
        case .statusHub:
            StatusHubSheetView()
        case .callHistory:
            CallHistoryView(showBackButton: true)
        case .channels:
            ChannelsAndCommunitiesView(showBackButton: true)
        case .linkedDevices:
            LinkedDevicesDetailView()
        case .language:
            LanguageSettingsDetailView()
        case .help:
            HelpAndDiagnosticsDetailView()
        }
    }

    private func startPlusCheckout(plan: VCPlusPlan) {
        plusCheckoutInProgress = true
        Task {
            if let url = try? await VelCallAPI.shared.createPlusCheckout(planCode: plan.code) {
                await MainActor.run {
                    UIApplication.shared.open(url)
                    plusCheckoutInProgress = false
                }
            } else {
                await MainActor.run {
                    plusCheckoutInProgress = false
                    store.showToast(store.tr("checkout_failed"))
                }
            }
        }
    }
}

private enum SettingsRoute {
    case chats
    case notifications
    case twoStep
    case backup
    case storage
    case starred
    case statusHub
    case callHistory
    case channels
    case linkedDevices
    case language
    case help
}

private struct SettingsItem: Identifiable {
    let id = UUID()
    let title: String
    let icon: String
    let route: SettingsRoute
}

private struct SettingsRow: View {
    let title: String
    let icon: String
    let palette: VelCallPalette

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundColor(palette.gold)
                .frame(width: 24)
            Text(title)
                .foregroundColor(palette.textPrimary)
        }
        .padding(.vertical, 4)
    }
}

private struct EditProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var name = ""
    @State private var about = ""

    private var palette: VelCallPalette { VelCallTheme.palette(for: colorScheme) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextField("Full Name", text: $name)
                    .textFieldStyle(.plain)
                    .padding(14)
                    .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundColor(palette.textPrimary)

                TextEditor(text: $about)
                    .frame(minHeight: 120)
                    .padding(10)
                    .background(palette.surface2, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundColor(palette.textPrimary)

                Button {
                    store.updateProfile(name: name, about: about)
                    dismiss()
                } label: {
                    Text(store.tr("save"))
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundColor(palette.goldInk)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(palette.gold, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Spacer()
            }
            .padding(16)
            .background(palette.bg.ignoresSafeArea())
            .navigationTitle("Edit Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundColor(palette.textPrimary)
                }
            }
            .onAppear {
                name = store.currentUser?.name ?? ""
                about = store.currentUser?.about ?? ""
            }
        }
    }
}
