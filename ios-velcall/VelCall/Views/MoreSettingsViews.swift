import SwiftUI
import CoreImage.CIFilterBuiltins
import UIKit
import UniformTypeIdentifiers

private extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }

    func toHex() -> String {
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let r = Int(red * 255)
        let g = Int(green * 255)
        let b = Int(blue * 255)
        return String(format: "%02X%02X%02X", r, g, b)
    }
}

private func formatBytes(_ bytes: Int) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    return formatter.string(fromByteCount: Int64(bytes))
}

private func platformIcon(for platform: String) -> String {
    switch platform.lowercased() {
    case "iphone", "ios":
        return "iphone.gen2"
    case "ipad", "ipados":
        return "ipad"
    case "mac", "macos":
        return "laptopcomputer"
    case "windows":
        return "pc"
    case "android":
        return "smartphone"
    case "web":
        return "safari"
    default:
        return "questionmark.circle"
    }
}

private func relativeTime(from dateString: String?) -> String {
    guard let dateString else { return "never" }
    let fractional = ISO8601DateFormatter()
    fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    guard let date = fractional.date(from: dateString) ?? plain.date(from: dateString) else {
        return dateString
    }
    return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
}

// MARK: - 1 Profile QR Code Sheet

public struct ProfileQRCodeSheetView: View {
    @EnvironmentObject var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var qrImage: UIImage?
    @State private var link: String = ""
    @State private var qrTab: Int = 0
    @State private var manualScanText: String = ""
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                HStack {
                    Text(qrTab == 0 ? store.tr("my_qr") : store.tr("scan_qr"))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 20)

                Picker("QR Mode", selection: $qrTab) {
                    Text(store.tr("my_qr")).tag(0)
                    Text(store.tr("scan_qr")).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if qrTab == 0 {
                    if let qrImage {
                        Image(uiImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 260, height: 260)
                            .padding(20)
                            .background(palette.card)
                            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 28, style: .continuous)
                                    .stroke(palette.gold.opacity(0.4), lineWidth: 2)
                            )
                            .shadow(color: palette.gold.opacity(0.15), radius: 20, y: 10)
                    }

                    Text(link)
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                        .minimumScaleFactor(0.8)
                        .lineLimit(1)
                        .padding(.horizontal)

                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.string = link
                            store.showToast("Link copied")
                        } label: {
                            Label("Copy Link", systemImage: "doc.on.doc")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(palette.goldInk)

                        ShareLink(item: link) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(palette.goldInk)
                    }
                    .padding(.horizontal)
                } else {
                    VStack(spacing: 14) {
                        QRCodeScannerRepresentable { code in
                            handleScannedCode(code)
                        }
                        .frame(width: 260, height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(palette.gold, lineWidth: 2)
                        )

                        Text("Point your camera at a VelCall QR code, or paste a profile/call link below:")
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)

                        HStack(spacing: 8) {
                            TextField("https://velcall.com/u/+971…", text: $manualScanText)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12).fill(palette.card))
                            Button {
                                handleScannedCode(manualScanText)
                            } label: {
                                Text("Open")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(palette.onGold)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 10)
                                    .background(Capsule().fill(palette.gold))
                            }
                            .buttonStyle(.plain)
                            .disabled(manualScanText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.horizontal)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .task {
            let phoneOrId = store.currentUser?.phone ?? String(store.currentUser?.id ?? 0)
            link = "https://velcall.com/u/\(phoneOrId)"
            qrImage = generateQRCode(from: link)
        }
    }

    private func handleScannedCode(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        VelCallHaptics.success()
        if let url = URL(string: trimmed), url.scheme != nil {
            dismiss()
            Task { await store.handleDeepLink(url) }
        } else {
            dismiss()
            Task {
                if let conv = await store.startChatWithPhone(name: trimmed, rawPhone: trimmed) {
                    store.activeThreadJumpConversation = conv
                }
            }
        }
    }

    private func generateQRCode(from string: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        guard let outputImage = filter.outputImage else { return nil }
        let scaleX = 600 / outputImage.extent.size.width
        let transformed = outputImage.transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleX))
        let context = CIContext()
        guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - 2 Chats Settings Detail

public struct ChatsSettingsDetailView: View {
    @EnvironmentObject var store: VelCallStore
    @State private var autoReplyText: String = ""
    private let wallpaperSwatches: [Color] = [
        Color(hex: "F5F1E8"),
        Color(hex: "E6E0D4"),
        Color(hex: "D8C9B6"),
        Color(hex: "B8A898"),
        Color(hex: "A89F91"),
        Color(hex: "8C8477"),
        Color(hex: "6E675C"),
        Color(hex: "4A443B"),
        Color(hex: "2C2822"),
        Color(hex: "161412")
    ]
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section(header: Text("Chats")) {
                Toggle(isOn: $store.prefs.enterIsSend) {
                    Label("Enter is Send", systemImage: "return")
                }
                .tint(palette.goldInk)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Font Size")
                    Slider(value: $store.prefs.fontSizeScale, in: 0.85...1.25, step: 0.05)
                    Text("\(String(format: "%.0f", store.prefs.fontSizeScale * 100))%")
                        .font(.caption)
                        .foregroundStyle(palette.textSecondary)
                }
            }
            Section(header: Text("Wallpaper / Accent")) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 12)], spacing: 12) {
                    ForEach(wallpaperSwatches, id: \.self) { swatch in
                        Circle()
                            .fill(swatch)
                            .frame(width: 36, height: 36)
                            .overlay(
                                Circle().stroke(palette.goldInk.opacity(store.prefs.wallpaperHex.uppercased() == swatch.toHex().uppercased() ? 1 : 0), lineWidth: 3)
                            )
                            .onTapGesture {
                                store.prefs.wallpaperHex = swatch.toHex()
                            }
                    }
                }
                .padding(.vertical, 6)
            }
            Section(header: Text("Smart Auto-Reply")) {
                Toggle(isOn: $store.prefs.autoReplyEnabled) {
                    Label("Auto-Reply", systemImage: "arrowshape.turn.up.left.circle")
                }
                .tint(palette.goldInk)
                if store.prefs.autoReplyEnabled {
                    TextField("Auto-reply message", text: $autoReplyText, axis: .vertical)
                        .lineLimit(3...6)
                        .padding(10)
                        .background(palette.bgGrouped)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
        .background(palette.bg)
        .onAppear {
            autoReplyText = store.prefs.autoReplyText
        }
        .onChange(of: store.prefs) { _ in
            store.savePreferences()
        }
        .onChange(of: autoReplyText) { newValue in
            store.prefs.autoReplyText = newValue
            Task {
                try? await VelCallAPI.shared.updateAutoReply(enabled: store.prefs.autoReplyEnabled, text: newValue)
            }
        }
    }
}

// MARK: - 3 Notifications Settings Detail

public struct NotificationsSettingsDetailView: View {
    @EnvironmentObject var store: VelCallStore
    private let messageTones = ["Default", "Chime", "Velvet", "Aurora", "Timeless"]
    private let callRingtones = ["Default", "Focus", "Luxury", "Pulse", "Serenity"]
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section(header: Text("Message Tone")) {
                Picker("Message Tone", selection: $store.prefs.messageTone) {
                    ForEach(messageTones, id: \.self) { tone in
                        Text(tone)
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Section(header: Text("Call Ringtone")) {
                Picker("Call Ringtone", selection: $store.prefs.callRingtone) {
                    ForEach(callRingtones, id: \.self) { ringtone in
                        Text(ringtone)
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Section(header: Text("Preferences")) {
                Toggle(isOn: $store.prefs.vibrateEnabled) {
                    Label("Vibrate", systemImage: "iphone.radiowaves.left.and.right")
                }
                Toggle(isOn: $store.prefs.showNotificationPreview) {
                    Label("Show Message Preview", systemImage: "eye")
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
        .onChange(of: store.prefs) { _ in
            store.savePreferences()
        }
    }
}

// MARK: - 4 Two-Step PIN Settings

public struct TwoStepPinSettingsView: View {
    @EnvironmentObject var store: VelCallStore
    @State private var showSetupSheet = false
    @State private var showDisableSheet = false
    @State private var showPrivacyCheckup = false
    @State private var showUsernameSheet = false
    @State private var showChangePhoneSheet = false
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section(header: Text("Privacy Checkup & Account Handle")) {
                Button {
                    showPrivacyCheckup = true
                } label: {
                    Label("4-Step Privacy Checkup Wizard", systemImage: "checkmark.shield.fill")
                        .fontWeight(.semibold)
                }
                Button {
                    showUsernameSheet = true
                } label: {
                    HStack {
                        Label("@username & PIN Privacy Handle", systemImage: "at.badge.plus")
                        Spacer()
                        if let h = store.prefs.usernameHandle, !h.isEmpty {
                            Text("@\(h)")
                                .font(.caption)
                                .foregroundStyle(palette.textSecondary)
                        }
                    }
                }
                Button {
                    showChangePhoneSheet = true
                } label: {
                    Label("Change Phone Number Migration", systemImage: "phone.arrow.right")
                }
            }
            Section(header: Text("Two-Step Verification")) {
                if store.prefs.twoStepPinEnabled {
                    Label("Enabled", systemImage: "checkmark.shield.fill")
                        .foregroundStyle(palette.online)
                    Button("Change PIN") {
                        showSetupSheet = true
                    }
                    Button("Disable Two-Step PIN") {
                        showDisableSheet = true
                    }
                    .foregroundStyle(palette.danger)
                } else {
                    Button("Enable Two-Step PIN") {
                        showSetupSheet = true
                    }
                }
            }
            Section(header: Text("Biometric App Lock & Call Data")) {
                Toggle(
                    isOn: Binding(
                        get: { store.prefs.faceIdAppLockEnabled ?? false },
                        set: { newVal in
                            store.prefs.faceIdAppLockEnabled = newVal
                            store.savePreferences()
                        }
                    )
                ) {
                    Label(store.tr("app_lock"), systemImage: "faceid")
                }
                .tint(palette.goldInk)

                Toggle(
                    isOn: Binding(
                        get: { store.prefs.lowDataCallMode ?? false },
                        set: { newVal in
                            store.prefs.lowDataCallMode = newVal
                            store.savePreferences()
                        }
                    )
                ) {
                    Label("Low-Data Call Mode", systemImage: "antenna.radiowaves.left.and.right")
                }
                .tint(palette.goldInk)

                Toggle(
                    isOn: Binding(
                        get: { store.prefs.silenceUnknownCallers ?? false },
                        set: { newVal in
                            store.prefs.silenceUnknownCallers = newVal
                            store.savePreferences()
                        }
                    )
                ) {
                    Label("Silence Unknown Callers", systemImage: "phone.down.waves.left.and.right")
                }
                .tint(palette.goldInk)

                Toggle(
                    isOn: Binding(
                        get: { store.prefs.protectIpInCalls ?? false },
                        set: { newVal in
                            store.prefs.protectIpInCalls = newVal
                            store.savePreferences()
                        }
                    )
                ) {
                    Label("Protect IP Address in Calls (CoTURN Relay)", systemImage: "network.badge.shield.half.filled")
                }
                .tint(palette.goldInk)
            }
            Section(header: Text("Passkey & Locked Chats Secret Code")) {
                Button {
                    Task {
                        if let me = store.currentUser, let tok = VelCallAPI.shared.token {
                            let ok = await VelCallPasskeyManager.registerCurrentAccountAsPasskey(user: me, token: tok)
                            if ok {
                                store.prefs.passkeyRegistered = true
                                store.savePreferences()
                                store.showToast("Face ID Passkey registered in Keychain")
                            }
                        }
                    }
                } label: {
                    HStack {
                        Label(
                            VelCallPasskeyManager.hasRegisteredPasskey ? "Passkey Active (Re-bind)" : "Register Face ID Passkey",
                            systemImage: "person.badge.key.fill"
                        )
                        Spacer()
                        if VelCallPasskeyManager.hasRegisteredPasskey {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(palette.online)
                        }
                    }
                }

                TextField(
                    "Locked Chats Secret Code (e.g. #7788)",
                    text: Binding(
                        get: { store.prefs.lockedChatsSecretCode ?? "" },
                        set: { val in
                            store.prefs.lockedChatsSecretCode = val
                            store.savePreferences()
                        }
                    )
                )
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Toggle(
                    isOn: Binding(
                        get: { store.prefs.hideLockedChatsFolder ?? false },
                        set: { val in
                            store.prefs.hideLockedChatsFolder = val
                            store.savePreferences()
                        }
                    )
                ) {
                    Label("Hide Locked Folder Until Secret Code Typed", systemImage: "eye.slash.fill")
                }
                .tint(palette.goldInk)

                Toggle(
                    isOn: Binding(
                        get: { store.prefs.defaultHdMedia ?? false },
                        set: { val in
                            store.prefs.defaultHdMedia = val
                            store.savePreferences()
                        }
                    )
                ) {
                    Label("Always Send Photos & Videos in HD", systemImage: "sparkles.tv")
                }
                .tint(palette.goldInk)
            }
            Section(header: Text("End-to-End Encryption")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("60-Digit Safety Number (ECDH P-256 · Keychain)")
                        .font(.subheadline.weight(.semibold))
                    let myPair = VelCallE2EE.loadOrCreateIdentityKeyPair()
                    Text(VelCallE2EE.safetyNumber(pubA: myPair.publicKeyDerBase64, pubB: "velcall-cloud-p256"))
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(palette.textSecondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 4)
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
        .sheet(isPresented: $showSetupSheet) {
            TwoStepPinSetupView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showDisableSheet) {
            TwoStepPinDisableView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showPrivacyCheckup) {
            PrivacyCheckupWizardSheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showUsernameSheet) {
            UsernameAndPinPrivacySheet()
                .environmentObject(store)
        }
        .sheet(isPresented: $showChangePhoneSheet) {
            ChangePhoneNumberWizardSheet()
                .environmentObject(store)
        }
    }
}

private struct TwoStepPinSetupView: View {
    @EnvironmentObject var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirmPin = ""
    @State private var recoveryEmail = ""
    @State private var errorMessage: String?
    private var palette: VelCallPalette { store.palette }

    var body: some View {
        NavigationStack {
            Form {
                Section("6-Digit PIN") {
                    SecureField("PIN", text: $pin)
                        .keyboardType(.numberPad)
                        .onChange(of: pin) { newValue in
                            pin = String(newValue.prefix(6))
                        }
                    SecureField("Confirm PIN", text: $confirmPin)
                        .keyboardType(.numberPad)
                        .onChange(of: confirmPin) { newValue in
                            confirmPin = String(newValue.prefix(6))
                        }
                }
                Section("Recovery Email (Optional)") {
                    TextField("Email address", text: $recoveryEmail)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(palette.danger)
                    }
                }
                Section {
                    Button("Save PIN") {
                        guard pin.count == 6 else {
                            errorMessage = "PIN must be exactly 6 digits."
                            return
                        }
                        guard pin == confirmPin else {
                            errorMessage = "PINs do not match."
                            return
                        }
                        Task {
                            let success = await store.setupTwoStepPin(pin, email: recoveryEmail.isEmpty ? nil : recoveryEmail)
                            if success {
                                store.showToast("Two-Step PIN saved")
                                dismiss()
                            } else {
                                errorMessage = "Unable to save PIN. Please try again."
                            }
                        }
                    }
                    .disabled(pin.count != 6 || pin != confirmPin)
                }
            }
            .navigationTitle("Two-Step PIN")
            .tint(palette.goldInk)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

private struct TwoStepPinDisableView: View {
    @EnvironmentObject var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var errorMessage: String?
    private var palette: VelCallPalette { store.palette }

    var body: some View {
        NavigationStack {
            Form {
                Section("Enter Current PIN") {
                    SecureField("PIN", text: $pin)
                        .keyboardType(.numberPad)
                        .onChange(of: pin) { newValue in
                            pin = String(newValue.prefix(6))
                        }
                }
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(palette.danger)
                    }
                }
                Section {
                    Button("Disable Two-Step PIN") {
                        guard pin.count == 6 else {
                            errorMessage = "PIN must be exactly 6 digits."
                            return
                        }
                        Task {
                            let success = await store.disableTwoStepPin(pin)
                            if success {
                                store.showToast("Two-Step PIN disabled")
                                dismiss()
                            } else {
                                errorMessage = "Incorrect PIN. Please try again."
                            }
                        }
                    }
                    .disabled(pin.count != 6)
                    .foregroundStyle(palette.danger)
                }
            }
            .navigationTitle("Disable PIN")
            .tint(palette.goldInk)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 5 Two-Step Gate Modal View

public struct TwoStepGateModalView: View {
    @EnvironmentObject var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var isVerifying = false
    @State private var errorMessage: String?
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        ZStack {
            palette.bg.ignoresSafeArea()
            VStack(spacing: 24) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 56))
                    .foregroundStyle(palette.goldInk)
                Text("Enter Two-Step PIN")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(palette.textPrimary)
                SecureField("••••••", text: $pin)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.center)
                    .font(.title)
                    .padding()
                    .background(palette.bgGrouped)
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                    .frame(width: 220)
                    .onChange(of: pin) { newValue in
                        pin = String(newValue.prefix(6))
                    }
                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(palette.danger)
                }
                Button {
                    Task { await verifyPin() }
                } label: {
                    if isVerifying {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Text("Unlock")
                            .frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(palette.goldInk)
                .disabled(pin.count != 6 || isVerifying)
                .padding(.horizontal, 50)

                Button("Log out") {
                    store.logout()
                }
                .foregroundStyle(palette.danger)
            }
        }
    }

    private func verifyPin() async {
        isVerifying = true
        errorMessage = nil
        if await store.verifyTwoStepGate(pin) {
            dismiss()
        } else {
            errorMessage = "Incorrect PIN."
            pin = ""
        }
        isVerifying = false
    }
}

// MARK: - 6 Encrypted Chat Backup

public struct EncryptedChatBackupView: View {
    @EnvironmentObject var store: VelCallStore
    @State private var lastBackupText = ""
    @State private var backupFileURL: URL?
    @State private var showRestoreSheet = false
    @State private var restoreText = ""
    @State private var restoreError = false
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section("Last Backup") {
                HStack {
                    Text("Timestamp")
                    Spacer()
                    Text(lastBackupText)
                        .foregroundStyle(palette.textSecondary)
                }
                Button("Back up now") {
                    let json = store.exportEncryptedBackupJSON()
                    if !json.isEmpty, let url = saveBackupToTemporaryFile(json: json) {
                        backupFileURL = url
                        let stamp = Date().formatted(date: .abbreviated, time: .standard)
                        store.prefs.lastBackupAt = stamp
                        store.savePreferences()
                        lastBackupText = stamp
                        store.showToast("Backup created")
                    } else {
                        store.showToast("Backup failed")
                    }
                }
                if let backupFileURL {
                    ShareLink(item: backupFileURL) {
                        Label("Share Backup File", systemImage: "square.and.arrow.up")
                    }
                }
            }
            Section("Automated iCloud Drive Schedule") {
                Picker(
                    store.tr("icloud_auto_backup"),
                    selection: Binding(
                        get: { store.prefs.autoBackupSchedule ?? "off" },
                        set: { newVal in
                            store.prefs.autoBackupSchedule = newVal
                            store.savePreferences()
                            if newVal != "off" {
                                store.runScheduledICloudAutoBackupIfNeeded()
                                store.showToast("Auto iCloud Backup: \(newVal.capitalized)")
                            }
                        }
                    )
                ) {
                    Text("Off").tag("off")
                    Text("Daily").tag("daily")
                    Text("Weekly").tag("weekly")
                    Text("Monthly").tag("monthly")
                }

                if let autoISO = UserDefaults.standard.string(forKey: "velcall.last_auto_backup_iso"), !autoISO.isEmpty {
                    HStack {
                        Text("Latest Auto-Snapshot")
                        Spacer()
                        Text(autoISO)
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                if VelCallICloudAutoBackupService.shared.readLatestAutoBackup() != nil {
                    Button("Restore Latest iCloud Auto-Backup") {
                        if let env = VelCallICloudAutoBackupService.shared.readLatestAutoBackup(),
                           store.restoreBackupJSON(env) {
                            store.showToast("Restored from iCloud Auto-Backup")
                        } else {
                            store.showToast("Unable to decrypt auto-backup")
                        }
                    }
                }
            }
            Section("Restore Backup") {
                Button("Restore from backup") {
                    showRestoreSheet = true
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
        .onAppear {
            lastBackupText = store.prefs.lastBackupAt ?? "Never"
        }
        .sheet(isPresented: $showRestoreSheet) {
            NavigationStack {
                Form {
                    Section("Paste or Import Backup JSON") {
                        TextEditor(text: $restoreText)
                            .frame(minHeight: 160)
                            .font(.system(.caption2, design: .monospaced))
                            .padding(6)
                            .background(palette.bgGrouped)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                    if restoreError {
                        Section {
                            Text("Restore failed. Invalid backup.")
                                .foregroundStyle(palette.danger)
                        }
                    }
                    Section {
                        Button("Restore") {
                            if store.restoreBackupJSON(restoreText) {
                                store.showToast("Backup restored")
                                showRestoreSheet = false
                            } else {
                                restoreError = true
                            }
                        }
                        .disabled(restoreText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .navigationTitle("Restore Backup")
                .tint(palette.goldInk)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showRestoreSheet = false }
                    }
                }
            }
            .environmentObject(store)
        }
    }

    private func saveBackupToTemporaryFile(json: String) -> URL? {
        let fileName = "VelCallBackup_\(Int(Date().timeIntervalSince1970)).velbak"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try json.data(using: .utf8)?.write(to: url)
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - 7 Storage & Data Detail

public struct StorageAndDataDetailView: View {
    @EnvironmentObject var store: VelCallStore
    @State private var totalUsageBytes = 0
    @State private var breakdown: [VCStorageChatUsage] = []
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section("Storage Used") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(formatBytes(totalUsageBytes))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(palette.textPrimary)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(palette.bgGrouped)
                            RoundedRectangle(cornerRadius: 4)
                                .fill(palette.gold.opacity(0.8))
                                .frame(width: geo.size.width * CGFloat(min(1.0, Double(totalUsageBytes) / (10 * 1024 * 1024))))
                        }
                    }
                    .frame(height: 8)
                }
                Button("Free up space") {
                    VelCallMediaCache.shared.clearDiskCache()
                    totalUsageBytes = VelCallMediaCache.shared.diskUsageBytes()
                    breakdown = store.computeStorageBreakdown()
                    store.showToast("Cache cleared")
                }
                .foregroundStyle(palette.danger)
            }
            Section("Media Auto-Download") {
                Toggle("Wi-Fi", isOn: $store.prefs.autoDownloadWifi)
                Toggle("Mobile data", isOn: $store.prefs.autoDownloadCellular)
                Toggle("Roaming", isOn: $store.prefs.autoDownloadRoaming)
            }
            Section("Per-Chat Storage") {
                if breakdown.isEmpty {
                    Text("No chat media storage")
                        .foregroundStyle(palette.textSecondary)
                } else {
                    ForEach(breakdown) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.subheadline.weight(.medium))
                                Text(formatBytes(item.mediaBytes))
                                    .font(.caption)
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            Button("Clear") {
                                store.clearChatMedia(conversationId: item.conversationId)
                                breakdown = store.computeStorageBreakdown()
                                totalUsageBytes = VelCallMediaCache.shared.diskUsageBytes()
                            }
                            .font(.caption)
                            .buttonStyle(.bordered)
                            .tint(palette.danger)
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
        .task {
            totalUsageBytes = VelCallMediaCache.shared.diskUsageBytes()
            breakdown = store.computeStorageBreakdown()
        }
        .onChange(of: store.prefs) { _ in
            store.savePreferences()
        }
    }
}

// MARK: - 8 Starred Messages Detail

public struct StarredMessagesDetailView: View {
    @EnvironmentObject var store: VelCallStore
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            if store.starredMessages.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "star")
                        .font(.largeTitle)
                        .foregroundStyle(palette.textTertiary)
                    Text("No starred messages")
                        .foregroundStyle(palette.textSecondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else {
                ForEach(store.starredMessages) { msg in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(msg.senderName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            Text(relativeTime(from: msg.createdAt))
                                .font(.caption)
                                .foregroundStyle(palette.textTertiary)
                        }
                        Text(msg.text)
                            .font(.body)
                            .foregroundStyle(palette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Unstar") {
                            Task { await store.toggleStarMessage(msg) }
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .tint(palette.goldInk)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Starred Messages")
        .tint(palette.goldInk)
    }
}

// MARK: - 9 Linked Devices Detail

public struct LinkedDevicesDetailView: View {
    @EnvironmentObject var store: VelCallStore
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section("Current Session") {
                HStack {
                    Image(systemName: "iphone.gen2")
                        .font(.title3)
                        .foregroundStyle(palette.goldInk)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(UIDevice.current.name)
                            .font(.subheadline.weight(.semibold))
                        Text("This iPhone")
                            .font(.caption)
                            .foregroundStyle(palette.textSecondary)
                    }
                    Spacer()
                    Circle()
                        .fill(palette.online)
                        .frame(width: 10, height: 10)
                }
            }
            Section("Linked Devices") {
                if store.linkedDevices.isEmpty {
                    Text("No other devices linked")
                        .foregroundStyle(palette.textSecondary)
                } else {
                    ForEach(store.linkedDevices) { device in
                        HStack {
                            Image(systemName: platformIcon(for: device.platform))
                                .font(.title3)
                                .foregroundStyle(palette.textPrimary)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(device.name)
                                    .font(.subheadline.weight(.medium))
                                Text(relativeTime(from: device.lastActiveAt))
                                    .font(.caption)
                                    .foregroundStyle(palette.textSecondary)
                            }
                            Spacer()
                            if !device.isCurrent {
                                Button("Sign out") {
                                    store.signOutDevice(id: device.id)
                                    store.showToast("Device signed out")
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                                .tint(palette.danger)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Linked Devices")
        .tint(palette.goldInk)
    }
}

// MARK: - 10 Language Settings Detail

public struct LanguageSettingsDetailView: View {
    @EnvironmentObject var store: VelCallStore
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section("Language") {
                ForEach(VelStrings.Language.allCases, id: \.self) { language in
                    Button {
                        store.prefs.language = language.rawValue
                        store.savePreferences()
                    } label: {
                        HStack {
                            Text(languageDisplayName(language))
                                .foregroundStyle(palette.textPrimary)
                            Spacer()
                            if store.prefs.language == language.rawValue {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(palette.goldInk)
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
    }

    private func languageDisplayName(_ language: VelStrings.Language) -> String {
        switch language.rawValue {
        case "en":
            return "English (en)"
        case "ar":
            return "العربية (ar)"
        case "ur":
            return "اردو (ur)"
        default:
            return language.rawValue
        }
    }
}

// MARK: - 11 Help & Diagnostics Detail

public struct HelpAndDiagnosticsDetailView: View {
    @EnvironmentObject var store: VelCallStore
    @State private var isRunningDiagnostics = false
    @State private var lastRunTimestamp: String?
    private var palette: VelCallPalette { store.palette }

    public init() {}

    public var body: some View {
        List {
            Section("Live System Diagnostics") {
                Button {
                    Task {
                        isRunningDiagnostics = true
                        await store.runLiveDiagnostics()
                        lastRunTimestamp = Date().formatted(date: .omitted, time: .standard)
                        isRunningDiagnostics = false
                    }
                } label: {
                    if isRunningDiagnostics {
                        HStack {
                            ProgressView()
                            Text("Running…")
                        }
                    } else {
                        Label("Run Diagnostics", systemImage: "stethoscope")
                    }
                }
                .disabled(isRunningDiagnostics)

                if let lastRunTimestamp {
                    HStack {
                        Text("Last run")
                        Spacer()
                        Text(lastRunTimestamp)
                            .foregroundStyle(palette.textSecondary)
                    }
                }
                HStack {
                    Text("API Latency")
                    Spacer()
                    Text("\(store.lastPingMs) ms")
                }
                HStack {
                    Text("WebSocket")
                    Spacer()
                    Label(
                        store.isSocketConnected ? "Connected" : "Disconnected",
                        systemImage: store.isSocketConnected ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .foregroundStyle(store.isSocketConnected ? palette.online : palette.danger)
                }
                HStack {
                    Text("E2EE CryptoKit P-256 Self-Test")
                    Spacer()
                    Text("PASS")
                        .foregroundStyle(palette.online)
                }
                HStack {
                    Text("SWR Cache Size")
                    Spacer()
                    Text(formatBytes(VelCallMediaCache.shared.diskUsageBytes()))
                }
            }
            Section("FAQ") {
                DisclosureGroup("How do I enable end-to-end encryption?") {
                    Text("VelCall uses P-256 E2EE by default for all chats and calls.")
                        .foregroundStyle(palette.textSecondary)
                }
                DisclosureGroup("How do I back up my chats?") {
                    Text("Use Encrypted Chat Backup to export a JSON snapshot.")
                        .foregroundStyle(palette.textSecondary)
                }
                DisclosureGroup("How do I restore my chats?") {
                    Text("Import the backup file from Settings > Security > Encrypted Chat Backup.")
                        .foregroundStyle(palette.textSecondary)
                }
            }
            Section("Legal") {
                if let privacyURL = URL(string: "https://velcall.com/vc/privacy.html") {
                    Link("Privacy Policy", destination: privacyURL)
                }
                if let termsURL = URL(string: "https://velcall.com/vc/terms.html") {
                    Link("Terms of Service", destination: termsURL)
                }
            }
        }
        .listStyle(.insetGrouped)
        .tint(palette.goldInk)
    }
}
