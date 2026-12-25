import SwiftUI

public struct ContactsView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme
    @State private var syncing = false

    private var palette: VelCallPalette { .forScheme(scheme) }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                List {
                    Section {
                        Button {
                            syncing = true
                            Task {
                                await store.syncPhoneContacts()
                                syncing = false
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Find Contacts on VelCall")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(palette.textOnOut)
                                    Text("Discover friends on VelCall privately")
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.textOnOut.opacity(0.75))
                                }
                                Spacer()
                                if syncing {
                                    ProgressView().tint(palette.gold)
                                } else {
                                    Text("FIND")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(Color(hex: 0x0E0F13))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(palette.gold))
                                }
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 16).fill(palette.bubbleOut))
                            .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.gold, lineWidth: 1))
                        }
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    }

                    Section("People on VelCall") {
                        if store.syncedContacts.isEmpty {
                            Text("Tap Find Contacts on VelCall to connect with people you know.")
                                .font(.system(size: 14))
                                .foregroundColor(palette.textSecondary)
                                .listRowBackground(palette.card)
                        } else {
                            ForEach(store.syncedContacts) { person in
                                HStack(spacing: 12) {
                                    LuxuryAvatarView(name: person.name, size: 42, isOnline: person.isOnline, palette: palette)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(person.name).font(.system(size: 15, weight: .semibold)).foregroundColor(palette.textPrimary)
                                        Text(person.phone ?? "on VelCall").font(.system(size: 12)).foregroundColor(palette.textSecondary)
                                    }
                                }
                                .listRowBackground(palette.card)
                            }
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Contacts")
        }
    }
}

public struct ProfileSettingsView: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.colorScheme) private var scheme
    @State private var showDeleteConfirm = false

    private var palette: VelCallPalette { .forScheme(scheme) }

    public var body: some View {
        NavigationStack {
            ZStack {
                palette.bg.ignoresSafeArea()
                List {
                    Section {
                        HStack(spacing: 14) {
                            LuxuryAvatarView(name: store.currentUser?.name ?? "VelCall", size: 58, isOnline: true, palette: palette)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.currentUser?.name ?? "Your Profile")
                                    .font(.system(size: 17, weight: .bold))
                                    .foregroundColor(palette.textPrimary)
                                Text(store.currentUser?.phone ?? "VelCall Atelier Account")
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundColor(palette.textSecondary)
                            }
                        }
                        .padding(.vertical, 6)
                        .listRowBackground(palette.card)
                    }

                    Section("Encryption & Cloud Security") {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("ECDH P-256 + AES-256-GCM")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundColor(palette.textOnOut)
                                Text("End-to-end encrypted messaging & HD voice/video calls")
                                    .font(.system(size: 12))
                                    .foregroundColor(palette.textOnOut.opacity(0.75))
                            }
                            Spacer()
                            Text("ACTIVE")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(Color(hex: 0x0E0F13))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(palette.gold))
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: 16).fill(palette.bubbleOut))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(palette.gold, lineWidth: 1))
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                    }

                    Section("Ghost & Stealth Privacy") {
                        Toggle("Hide Blue Ticks", isOn: Binding(
                            get: { store.privacy.hideBlueTicks },
                            set: { v in
                                store.privacy.hideBlueTicks = v
                                Task { await store.togglePrivacy(key: "hide_blue_ticks", value: v) { store.privacy.hideBlueTicks = !v } }
                            }
                        ))
                        .tint(palette.gold)
                        .listRowBackground(palette.card)

                        Toggle("Hide Online & Last Seen", isOn: Binding(
                            get: { store.privacy.hideOnline },
                            set: { v in
                                store.privacy.hideOnline = v
                                Task { await store.togglePrivacy(key: "hide_online", value: v) { store.privacy.hideOnline = !v } }
                            }
                        ))
                        .tint(palette.gold)
                        .listRowBackground(palette.card)

                        Toggle("Hide Typing Indicator", isOn: Binding(
                            get: { store.privacy.hideTyping },
                            set: { v in
                                store.privacy.hideTyping = v
                                Task { await store.togglePrivacy(key: "hide_typing", value: v) { store.privacy.hideTyping = !v } }
                            }
                        ))
                        .tint(palette.gold)
                        .listRowBackground(palette.card)

                        Toggle("Anti-Delete Private Vault", isOn: Binding(
                            get: { store.privacy.antiDeleteVault },
                            set: { v in
                                store.privacy.antiDeleteVault = v
                                Task { await store.togglePrivacy(key: "anti_delete_vault", value: v) { store.privacy.antiDeleteVault = !v } }
                            }
                        ))
                        .tint(palette.gold)
                        .listRowBackground(palette.card)
                    }

                    Section("Appearance") {
                        Picker("Theme", selection: $store.appearanceMode) {
                            Text("System").tag(0)
                            Text("Glacier Pearl").tag(1)
                            Text("Noir Titanium").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(palette.card)
                    }

                    Section("Account") {
                        Button("Log out") { store.logout() }
                            .foregroundColor(palette.textPrimary)
                            .listRowBackground(palette.card)

                        Button("Delete Account", role: .destructive) {
                            showDeleteConfirm = true
                        }
                        .listRowBackground(palette.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Profile")
            .alert("Delete VelCall Account?", isPresented: $showDeleteConfirm) {
                Button("Delete Permanently", role: .destructive) {
                    Task { await store.deleteCurrentAccount() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This permanently deletes your VelCall account, profile, and local session data.")
            }
        }
    }
}
