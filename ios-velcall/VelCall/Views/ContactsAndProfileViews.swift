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
                                    Text("Sync Phone Contacts")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundColor(palette.textOnOut)
                                    Text("Find friends on VelCall privately")
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.textOnOut.opacity(0.75))
                                }
                                Spacer()
                                if syncing {
                                    ProgressView().tint(palette.gold)
                                } else {
                                    Text("SYNC")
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
                            Text("Tap Sync Phone Contacts to find people on VelCall.")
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
    @Environment(\.openURL) private var openURL
    @State private var loadingCheckout = false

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

                    Section("VelCall Plus · 50% Off") {
                        Button {
                            loadingCheckout = true
                            Task {
                                if let url = try? await VelCallAPI.shared.createPlusCheckout(planCode: "plus_monthly") {
                                    openURL(url)
                                } else {
                                    store.showToast("Could not open checkout right now")
                                }
                                loadingCheckout = false
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Upgrade to VelCall Plus")
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundColor(palette.textOnOut)
                                    Text("AED 9/mo ($2.49) · Ghost Mode, Anti-Delete, 2GB HD")
                                        .font(.system(size: 12))
                                        .foregroundColor(palette.textOnOut.opacity(0.75))
                                }
                                Spacer()
                                if loadingCheckout {
                                    ProgressView().tint(palette.gold)
                                } else {
                                    Text("AED 9")
                                        .font(.system(size: 11, weight: .bold))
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

                    Section {
                        Button("Log out", role: .destructive) { store.logout() }
                            .listRowBackground(palette.card)
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Profile")
        }
    }
}
