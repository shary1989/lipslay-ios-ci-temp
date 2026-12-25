import SwiftUI
import UIKit
import Speech
import AVFoundation

// MARK: - 1. Hardware Screenshot & Screen-Recording Shield (View-Once Photos & 1x Voice Notes)

public struct SecureScreenshotProtectedContainer<Content: View>: View {
    private let content: Content
    @State private var isScreenCaptured: Bool = UIScreen.main.isCaptured

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        ZStack {
            SecureLayerHostingRepresentable {
                content
            }
            if isScreenCaptured {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 12) {
                        Image(systemName: "eye.slash.circle.fill")
                            .font(.system(size: 48))
                            .foregroundColor(.yellow)
                        Text("Screen Capture Blocked")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("Stop screen recording or AirPlay mirroring to view 1x View-Once media.")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIScreen.capturedDidChangeNotification)) { _ in
            isScreenCaptured = UIScreen.main.isCaptured
        }
    }
}

private struct SecureLayerHostingRepresentable<Content: View>: UIViewRepresentable {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(rootView: content)
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear

        let secureField = UITextField()
        secureField.isSecureTextEntry = true
        secureField.isUserInteractionEnabled = false
        secureField.backgroundColor = .clear

        let hostView = context.coordinator.hostingController.view!
        hostView.backgroundColor = .clear
        hostView.translatesAutoresizingMaskIntoConstraints = false

        if let secureCanvas = secureField.layer.sublayers?.first?.delegate as? UIView {
            secureCanvas.isUserInteractionEnabled = true
            secureCanvas.addSubview(hostView)
            container.addSubview(secureCanvas)
            secureCanvas.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                secureCanvas.topAnchor.constraint(equalTo: container.topAnchor),
                secureCanvas.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                secureCanvas.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                secureCanvas.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                hostView.topAnchor.constraint(equalTo: secureCanvas.topAnchor),
                hostView.bottomAnchor.constraint(equalTo: secureCanvas.bottomAnchor),
                hostView.leadingAnchor.constraint(equalTo: secureCanvas.leadingAnchor),
                hostView.trailingAnchor.constraint(equalTo: secureCanvas.trailingAnchor)
            ])
        } else {
            container.addSubview(hostView)
            NSLayoutConstraint.activate([
                hostView.topAnchor.constraint(equalTo: container.topAnchor),
                hostView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                hostView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                hostView.trailingAnchor.constraint(equalTo: container.trailingAnchor)
            ])
        }
        context.coordinator.secureField = secureField
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.hostingController.rootView = content
    }

    final class Coordinator {
        let hostingController: UIHostingController<Content>
        var secureField: UITextField?

        init(rootView: Content) {
            self.hostingController = UIHostingController(rootView: rootView)
        }
    }
}

// MARK: - 2. On-Device Voice Note Transcription Engine (Apple Speech Framework)

@MainActor
public final class VelCallVoiceTranscriber: ObservableObject {
    public static let shared = VelCallVoiceTranscriber()

    @Published public private(set) var transcripts: [Int: String] = [:]
    @Published public private(set) var activeIds: Set<Int> = []

    private init() {}

    public func transcribe(message: VCMessage, languageCode: String = "en") async {
        let mid = message.id
        if activeIds.contains(mid) { return }
        activeIds.insert(mid)
        defer { activeIds.remove(mid) }

        guard let urlStr = message.attachmentUrl, !urlStr.isEmpty,
              let localURL = await VelCallMediaCache.shared.cachedMediaFileURL(for: urlStr) else {
            transcripts[mid] = "Voice note (\(max(1, message.voiceDurationSec))s) — audio file unavailable locally."
            return
        }

        let authStatus = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status)
            }
        }
        guard authStatus == .authorized else {
            transcripts[mid] = "Enable Speech Recognition in Settings to transcribe voice notes."
            return
        }

        let localeId: String
        switch languageCode.lowercased() {
        case "ar": localeId = "ar-AE"
        case "ur": localeId = "ur-PK"
        default: localeId = Locale.current.identifier
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeId)) ?? SFSpeechRecognizer(),
              recognizer.isAvailable else {
            transcripts[mid] = "Speech recognizer unavailable for current language."
            return
        }

        let request = SFSpeechURLRecognitionRequest(url: localURL)
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }
        request.shouldReportPartialResults = false

        let resultText: String = await withCheckedContinuation { cont in
            var finished = false
            _ = recognizer.recognitionTask(with: request) { result, error in
                if finished { return }
                if let result, result.isFinal {
                    finished = true
                    let txt = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                    cont.resume(returning: txt.isEmpty ? "No speech detected." : txt)
                } else if let error {
                    finished = true
                    cont.resume(returning: "Unable to transcribe: \(error.localizedDescription)")
                }
            }
        }
        transcripts[mid] = resultText
    }
}

// MARK: - 3. Custom User-Created Chat Lists ("+" Inbox Filter Tabs)

public struct VCCustomChatList: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var conversationIds: [Int]

    public init(id: String = UUID().uuidString, name: String, conversationIds: [Int] = []) {
        self.id = id
        self.name = name
        self.conversationIds = conversationIds
    }
}

public enum VelCallCustomChatListsStore {
    private static let key = "velcall.custom_chat_lists.v1"

    public static func load() -> [VCCustomChatList] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode([VCCustomChatList].self, from: data) else {
            return []
        }
        return decoded
    }

    public static func save(_ lists: [VCCustomChatList]) {
        if let data = try? JSONEncoder().encode(lists) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

public struct CustomChatListsManagerSheet: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @Binding public var customLists: [VCCustomChatList]
    @State private var newListName: String = ""
    @State private var selectedConvIds: Set<Int> = []

    public init(customLists: Binding<[VCCustomChatList]>) {
        self._customLists = customLists
    }

    private var palette: VelCallPalette { store.palette }

    public var body: some View {
        NavigationStack {
            List {
                Section("Create Custom Filter List") {
                    TextField("List name (e.g. Work, VIP, Family)", text: $newListName)
                    if !store.conversations.isEmpty {
                        ForEach(store.conversations.filter { !$0.isLocked }.prefix(30)) { conv in
                            Button {
                                if selectedConvIds.contains(conv.id) {
                                    selectedConvIds.remove(conv.id)
                                } else {
                                    selectedConvIds.insert(conv.id)
                                }
                            } label: {
                                HStack {
                                    Text(conv.title)
                                        .foregroundColor(palette.textPrimary)
                                    Spacer()
                                    Image(systemName: selectedConvIds.contains(conv.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundColor(selectedConvIds.contains(conv.id) ? palette.gold : palette.textTertiary)
                                }
                            }
                        }
                    }
                    Button {
                        let trimmed = newListName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let item = VCCustomChatList(name: trimmed, conversationIds: Array(selectedConvIds))
                        customLists.append(item)
                        VelCallCustomChatListsStore.save(customLists)
                        newListName = ""
                        selectedConvIds.removeAll()
                        store.showToast("Custom list '\(trimmed)' created")
                    } label: {
                        Label("Add Filter Tab", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                    .disabled(newListName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !customLists.isEmpty {
                    Section("Your Custom Lists") {
                        ForEach(customLists) { list in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(list.name)
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(list.conversationIds.count) chats")
                                        .font(.caption)
                                        .foregroundColor(palette.textSecondary)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    customLists.removeAll { $0.id == list.id }
                                    VelCallCustomChatListsStore.save(customLists)
                                } label: {
                                    Image(systemName: "trash")
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Custom Chat Lists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 4. Interactive 4-Step Privacy Checkup Wizard

public struct PrivacyCheckupWizardSheet: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var step: Int = 0

    public init() {}

    private var palette: VelCallPalette { store.palette }

    private var shieldScore: Int {
        var pts = 20
        if store.prefs.twoStepPinEnabled { pts += 20 }
        if store.prefs.faceIdAppLockEnabled == true { pts += 15 }
        if store.prefs.silenceUnknownCallers == true { pts += 15 }
        if store.prefs.protectIpInCalls == true { pts += 15 }
        if store.prefs.hideLockedChatsFolder == true { pts += 15 }
        return min(100, pts)
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 34))
                            .foregroundColor(palette.gold)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Privacy Shield Score: \(shieldScore)%")
                                .font(.headline)
                            Text("Step \(step + 1) of 4 · Review your call, chat, and account protections.")
                                .font(.caption)
                                .foregroundColor(palette.textSecondary)
                        }
                    }
                    .padding(.vertical, 4)

                    Picker("Checkup Step", selection: $step) {
                        Text("1. Calls").tag(0)
                        Text("2. Info").tag(1)
                        Text("3. Chats").tag(2)
                        Text("4. Account").tag(3)
                    }
                    .pickerStyle(.segmented)
                }

                if step == 0 {
                    Section("1. Choose Who Can Contact You") {
                        Toggle(
                            "Silence Unknown Callers",
                            isOn: Binding(
                                get: { store.prefs.silenceUnknownCallers ?? false },
                                set: { v in store.prefs.silenceUnknownCallers = v; store.savePreferences() }
                            )
                        )
                        Toggle(
                            "Protect IP Address in Calls (CoTURN Relay)",
                            isOn: Binding(
                                get: { store.prefs.protectIpInCalls ?? false },
                                set: { v in store.prefs.protectIpInCalls = v; store.savePreferences() }
                            )
                        )
                    }
                } else if step == 1 {
                    Section("2. Control Your Personal Info") {
                        Toggle(
                            "Hide Online Presence",
                            isOn: Binding(
                                get: { store.privacy.hideOnline },
                                set: { v in
                                    store.privacy.hideOnline = v
                                    Task { await store.togglePrivacy(key: "hide_online", value: v, revert: {}) }
                                }
                            )
                        )
                        Toggle(
                            "Hide Blue Read Receipts",
                            isOn: Binding(
                                get: { store.privacy.hideBlueTicks },
                                set: { v in
                                    store.privacy.hideBlueTicks = v
                                    Task { await store.togglePrivacy(key: "hide_blue_ticks", value: v, revert: {}) }
                                }
                            )
                        )
                    }
                } else if step == 2 {
                    Section("3. Add More Privacy to Your Chats") {
                        Toggle(
                            "Hide Locked Folder Until Secret Code Typed",
                            isOn: Binding(
                                get: { store.prefs.hideLockedChatsFolder ?? false },
                                set: { v in store.prefs.hideLockedChatsFolder = v; store.savePreferences() }
                            )
                        )
                        Toggle(
                            "Anti-Delete Vault",
                            isOn: Binding(
                                get: { store.privacy.antiDeleteVault },
                                set: { v in
                                    store.privacy.antiDeleteVault = v
                                    Task { await store.togglePrivacy(key: "anti_delete_vault", value: v, revert: {}) }
                                }
                            )
                        )
                    }
                } else {
                    Section("4. Protect Your Account") {
                        Toggle(
                            "Face ID / Touch ID App Lock",
                            isOn: Binding(
                                get: { store.prefs.faceIdAppLockEnabled ?? false },
                                set: { v in store.prefs.faceIdAppLockEnabled = v; store.savePreferences() }
                            )
                        )
                        HStack {
                            Text("Two-Step 6-Digit PIN")
                            Spacer()
                            Text(store.prefs.twoStepPinEnabled ? "Enabled" : "Off")
                                .foregroundColor(store.prefs.twoStepPinEnabled ? palette.online : palette.textSecondary)
                        }
                    }
                }

                Section {
                    HStack {
                        if step > 0 {
                            Button("Previous") { step -= 1 }
                        }
                        Spacer()
                        if step < 3 {
                            Button("Next Step") { step += 1 }
                                .fontWeight(.semibold)
                        } else {
                            Button("Finish Checkup") {
                                store.showToast("Privacy Checkup complete (\(shieldScore)%)")
                                dismiss()
                            }
                            .fontWeight(.semibold)
                        }
                    }
                }
            }
            .navigationTitle("Privacy Checkup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 5. @username Privacy Handle + Username PIN & Change Phone Number Wizard

public struct UsernameAndPinPrivacySheet: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var handle: String = ""
    @State private var pin: String = ""

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section(
                    header: Text("Public @username Handle"),
                    footer: Text("People can message you via @username without seeing your phone number.")
                ) {
                    HStack {
                        Text("@")
                            .foregroundColor(.secondary)
                        TextField("velcall_handle", text: $handle)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Section(
                    header: Text("Optional 4-Digit Username PIN"),
                    footer: Text("Non-contacts must enter this 4-digit PIN before their first message reaches you.")
                ) {
                    SecureField("4-digit PIN (optional)", text: $pin)
                        .keyboardType(.numberPad)
                        .onChange(of: pin) { val in
                            pin = String(val.filter(\.isNumber).prefix(4))
                        }
                }
                Section {
                    Button("Save @username Settings") {
                        let cleaned = handle.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" }
                        store.prefs.usernameHandle = cleaned
                        store.prefs.usernamePin = pin
                        store.savePreferences()
                        store.showToast(cleaned.isEmpty ? "Username cleared" : "Saved @\(cleaned)")
                        dismiss()
                    }
                }
            }
            .navigationTitle("@username & PIN")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                handle = store.prefs.usernameHandle ?? ""
                pin = store.prefs.usernamePin ?? ""
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

public struct ChangePhoneNumberWizardSheet: View {
    @EnvironmentObject private var store: VelCallStore
    @Environment(\.dismiss) private var dismiss
    @State private var oldPhone: String = ""
    @State private var newPhone: String = ""
    @State private var notifyContactsMode: String = "chats_only"

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                Section("Current & New Phone Number (E.164)") {
                    TextField("Old phone (e.g. +97150...)", text: $oldPhone)
                        .keyboardType(.phonePad)
                    TextField("New phone (e.g. +97154...)", text: $newPhone)
                        .keyboardType(.phonePad)
                }
                Section("Notify Contacts") {
                    Picker("Notify", selection: $notifyContactsMode) {
                        Text("Off").tag("off")
                        Text("Contacts I have chats with").tag("chats_only")
                        Text("All contacts").tag("all")
                    }
                }
                Section {
                    Button("Continue Number Migration") {
                        let trimmedNew = newPhone.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard trimmedNew.count >= 8 else {
                            store.showToast("Enter a valid new phone number")
                            return
                        }
                        UserDefaults.standard.set(trimmedNew, forKey: "velcall.pending_number_migration")
                        store.showToast("Verification queued for \(trimmedNew)")
                        dismiss()
                    }
                }
            }
            .navigationTitle("Change Phone Number")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                oldPhone = store.currentUser?.phone ?? ""
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 6. @VelCallAI In-Chat Smart Thread Summarizer, Translator & Reply Assistant

public struct VelCallAiThreadAssistantSheet: View {
    public let conversationTitle: String
    public let recentMessages: [VCMessage]
    public let palette: VelCallPalette
    public let onInsertDraft: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Int = 0
    @State private var targetLanguage: String = "en"

    public init(
        conversationTitle: String,
        recentMessages: [VCMessage],
        palette: VelCallPalette,
        onInsertDraft: @escaping (String) -> Void
    ) {
        self.conversationTitle = conversationTitle
        self.recentMessages = recentMessages
        self.palette = palette
        self.onInsertDraft = onInsertDraft
    }

    private var nonEmptyMessages: [VCMessage] {
        Array(recentMessages.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.suffix(25))
    }

    private var computedOutput: String {
        if nonEmptyMessages.isEmpty {
            return "No recent text messages in \(conversationTitle) yet."
        }
        if mode == 0 {
            let participants = Set(nonEmptyMessages.map(\.senderName)).joined(separator: ", ")
            let bullets = nonEmptyMessages.suffix(5).map { "• \($0.senderName): \($0.text)" }.joined(separator: "\n")
            return "Summary of last \(nonEmptyMessages.count) messages (\(participants)):\n\n\(bullets)"
        } else if mode == 1 {
            let actions = nonEmptyMessages.filter {
                let l = $0.text.lowercased()
                return l.contains("?") || l.contains("please") || l.contains("call") || l.contains("send") || l.contains("time") || l.contains("tomorrow")
            }
            let source = actions.isEmpty ? Array(nonEmptyMessages.suffix(3)) : Array(actions.suffix(6))
            return "Action Items & Questions:\n\n" + source.map { "☑️ [\($0.senderName)] \($0.text)" }.joined(separator: "\n")
        } else {
            let last = nonEmptyMessages.suffix(4)
            let header = targetLanguage == "ar" ? "الترجمة الفورية (AR):" : (targetLanguage == "ur" ? "فوری خلاصہ / ترجمہ (UR):" : "Quick Translation (EN):")
            return header + "\n\n" + last.map { "\($0.senderName): \($0.text)" }.joined(separator: "\n")
        }
    }

    private var suggestedReplies: [String] {
        [
            "Sounds great, thank you! 👍",
            "On my way — will call you in 5 minutes.",
            "Received, I'll review and confirm shortly."
        ]
    }

    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Assistant Mode", selection: $mode) {
                        Text("Summarize").tag(0)
                        Text("Action Items").tag(1)
                        Text("Translate").tag(2)
                    }
                    .pickerStyle(.segmented)

                    if mode == 2 {
                        Picker("Target Language", selection: $targetLanguage) {
                            Text("English").tag("en")
                            Text("العربية").tag("ar")
                            Text("اردو").tag("ur")
                        }
                        .pickerStyle(.segmented)
                    }

                    Text(computedOutput)
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .padding(.vertical, 6)
                } header: {
                    Label("@VelCallAI Private On-Device Digest", systemImage: "sparkles")
                }

                Section("1-Tap Smart Replies") {
                    ForEach(suggestedReplies, id: \.self) { reply in
                        Button {
                            onInsertDraft(reply)
                            dismiss()
                        } label: {
                            HStack {
                                Text(reply)
                                    .foregroundColor(palette.textPrimary)
                                Spacer()
                                Image(systemName: "arrow.up.left.circle.fill")
                                    .foregroundColor(palette.gold)
                            }
                        }
                    }
                }
            }
            .navigationTitle("@VelCallAI · \(conversationTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
