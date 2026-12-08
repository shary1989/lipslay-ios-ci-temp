import SwiftUI
import Security
import UIKit

// MARK: - 1. PIN-Locked Chat Vault Store & Sheets

@MainActor
final class CustomerChatVaultStore: ObservableObject {
    static let shared = CustomerChatVaultStore()

    private let d = UserDefaults.standard
    private let vaultedIdsKey = "cust_vault_conv_ids"
    private let pinSetFlagKey = "cust_vault_pin_configured"
    private let keychainService = "com.lipslay.Customerapp.chatvault"
    private let keychainAccount = "vault_pin"

    @Published var vaultedIds: Set<String>
    @Published var isUnlocked: Bool = false

    private init() {
        self.vaultedIds = Set(d.stringArray(forKey: vaultedIdsKey) ?? [])
    }

    var hasPinConfigured: Bool {
        if let pin = Self.readPinFromKeychain(service: keychainService, account: keychainAccount), pin.count == 4 {
            return true
        }
        return d.bool(forKey: pinSetFlagKey)
    }

    func isVaulted(_ conversationKey: String) -> Bool {
        !conversationKey.isEmpty && vaultedIds.contains(conversationKey)
    }

    func moveToVault(_ conversationKey: String) {
        guard !conversationKey.isEmpty else { return }
        vaultedIds.insert(conversationKey)
        d.set(Array(vaultedIds), forKey: vaultedIdsKey)
    }

    func removeFromVault(_ conversationKey: String) {
        guard !conversationKey.isEmpty else { return }
        vaultedIds.remove(conversationKey)
        d.set(Array(vaultedIds), forKey: vaultedIdsKey)
    }

    func setPin(_ pin: String) {
        let digits = pin.filter { $0.isNumber }
        guard digits.count == 4 else { return }
        Self.savePinToKeychain(digits, service: keychainService, account: keychainAccount)
        d.set(true, forKey: pinSetFlagKey)
        isUnlocked = true
    }

    func verifyPin(_ pin: String) -> Bool {
        let digits = pin.filter { $0.isNumber }
        guard digits.count == 4,
              let stored = Self.readPinFromKeychain(service: keychainService, account: keychainAccount) else {
            return false
        }
        let ok = (digits == stored)
        if ok {
            isUnlocked = true
        }
        return ok
    }

    func lockVault() {
        isUnlocked = false
    }

    private static func savePinToKeychain(_ pin: String, service: String, account: String) {
        guard let data = pin.data(using: .utf8) else { return }
        deletePinFromKeychain(service: service, account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private static func readPinFromKeychain(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deletePinFromKeychain(service: String, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct CustomerChatVaultPinSheet: View {
    enum Mode {
        case unlock
        case setup
        case changePin
    }

    let initialMode: Mode
    let onUnlocked: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vault = CustomerChatVaultStore.shared
    @ObservedObject private var biometric = BiometricService.shared

    @State private var mode: Mode = .unlock
    @State private var pinEntry: String = ""
    @State private var firstPinDraft: String = ""
    @State private var isConfirmingSetup: Bool = false
    @State private var errorMessage: String?
    @State private var isAuthenticatingBio = false

    private let digitsGrid: [[String]] = [
        ["1", "2", "3"],
        ["4", "5", "6"],
        ["7", "8", "9"]
    ]

    init(initialMode: Mode, onUnlocked: @escaping () -> Void) {
        self.initialMode = initialMode
        self.onUnlocked = onUnlocked
        _mode = State(initialValue: initialMode)
    }

    private var headerTitle: String {
        switch mode {
        case .unlock:
            return "Unlock Chat Vault"
        case .setup, .changePin:
            return isConfirmingSetup ? "Confirm 4-Digit PIN" : (mode == .changePin ? "Set New Vault PIN" : "Create 4-Digit Vault PIN")
        }
    }

    private var headerSubtitle: String {
        switch mode {
        case .unlock:
            return "Enter your 4-digit Vault PIN or use \(biometric.biometricLabel) to view hidden conversations."
        case .setup, .changePin:
            return isConfirmingSetup
                ? "Re-enter the same 4-digit PIN to confirm."
                : "Protect private chats inside your locked Vault."
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Spacer(minLength: 8)

                ZStack {
                    Circle()
                        .fill(LipslayGradients.heroNavy)
                        .frame(width: 72, height: 72)
                    Image(systemName: mode == .unlock ? "lock.shield.fill" : "key.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(LipslayPalette.luxeGoldChampagne)
                }

                VStack(spacing: 6) {
                    Text(headerTitle)
                        .font(.headlineSmall)
                        .foregroundStyle(LipslayPalette.ink)
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }

                // 4 PIN Dots
                HStack(spacing: 16) {
                    ForEach(0..<4, id: \.self) { idx in
                        let filled = idx < pinEntry.count
                        Circle()
                            .fill(filled ? LipslayPalette.coral : LipslayPalette.surface2)
                            .frame(width: 18, height: 18)
                            .overlay(
                                Circle()
                                    .stroke(filled ? LipslayPalette.coral : LipslayPalette.border, lineWidth: 1.5)
                            )
                    }
                }
                .padding(.vertical, 6)

                if let err = errorMessage {
                    Text(err)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(LipslayPalette.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }

                // Numeric Keypad
                VStack(spacing: 12) {
                    ForEach(digitsGrid, id: \.self) { row in
                        HStack(spacing: 18) {
                            ForEach(row, id: \.self) { digit in
                                keypadDigitButton(digit)
                            }
                        }
                    }

                    HStack(spacing: 18) {
                        if mode == .unlock && biometric.canAuthenticate {
                            Button {
                                Task { await triggerBiometricUnlock() }
                            } label: {
                                Image(systemName: biometric.biometricIcon)
                                    .font(.title2)
                                    .foregroundStyle(LipslayPalette.navBlue)
                                    .frame(width: 72, height: 56)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(isAuthenticatingBio)
                        } else {
                            Color.clear.frame(width: 72, height: 56)
                        }

                        keypadDigitButton("0")

                        Button {
                            if !pinEntry.isEmpty {
                                pinEntry.removeLast()
                                errorMessage = nil
                            }
                        } label: {
                            Image(systemName: "delete.left.fill")
                                .font(.title3)
                                .foregroundStyle(LipslayPalette.ink)
                                .frame(width: 72, height: 56)
                                .background(LipslayPalette.surface2)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()
            }
            .padding(20)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Chat Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func keypadDigitButton(_ digit: String) -> some View {
        Button {
            appendDigit(digit)
        } label: {
            Text(digit)
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .foregroundStyle(LipslayPalette.ink)
                .frame(width: 72, height: 56)
                .background(LipslayPalette.surface2)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(LipslayPalette.border, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
    }

    private func appendDigit(_ digit: String) {
        guard pinEntry.count < 4 else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        errorMessage = nil
        pinEntry.append(digit)
        guard pinEntry.count == 4 else { return }

        switch mode {
        case .unlock:
            if vault.verifyPin(pinEntry) {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
                onUnlocked()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                errorMessage = "Incorrect PIN. Try again or unlock with \(biometric.biometricLabel)."
                pinEntry = ""
            }
        case .setup, .changePin:
            if !isConfirmingSetup {
                firstPinDraft = pinEntry
                pinEntry = ""
                isConfirmingSetup = true
            } else if pinEntry == firstPinDraft {
                vault.setPin(pinEntry)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
                onUnlocked()
            } else {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                errorMessage = "PINs did not match. Please enter a new 4-digit PIN."
                firstPinDraft = ""
                pinEntry = ""
                isConfirmingSetup = false
            }
        }
    }

    private func triggerBiometricUnlock() async {
        guard !isAuthenticatingBio else { return }
        isAuthenticatingBio = true
        let ok = await biometric.authenticate(reason: "Unlock Lipslay Chat Vault")
        isAuthenticatingBio = false
        if ok {
            vault.isUnlocked = true
            dismiss()
            onUnlocked()
        } else {
            errorMessage = "\(biometric.biometricLabel) authentication cancelled. Enter your 4-digit PIN."
        }
    }
}

struct CustomerChatVaultSheet: View {
    let vaultedConversations: [LipslayJSON]
    let onOpenConversation: (LipslayJSON) -> Void
    let onRemoveFromVault: (LipslayJSON) -> Void
    let onChangePinTap: () -> Void

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var vault = CustomerChatVaultStore.shared

    var body: some View {
        NavigationStack {
            Group {
                if vaultedConversations.isEmpty {
                    LipslayEmptyState(
                        icon: "lock.open.fill",
                        title: "Chat Vault is empty",
                        subtitle: "Long-press any conversation in your inbox and choose \"Move to Vault\" to hide it behind your PIN or Face ID."
                    )
                    .padding(.top, 40)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(vaultedConversations, id: \.stableInboxRowId) { conv in
                                Button {
                                    dismiss()
                                    onOpenConversation(conv)
                                } label: {
                                    ConversationRow(item: conv, isPinned: false)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button {
                                        onRemoveFromVault(conv)
                                    } label: {
                                        Label("Remove from Vault", systemImage: "lock.open")
                                    }
                                }
                                Divider().padding(.leading, 78)
                            }
                        }
                    }
                }
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("🔒 Locked Chat Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Lock") {
                        vault.lockVault()
                        dismiss()
                    }
                    .foregroundStyle(LipslayPalette.coral)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        Button("PIN") {
                            dismiss()
                            onChangePinTap()
                        }
                        Button("Done") { dismiss() }
                    }
                }
            }
        }
        .presentationDetents([.large])
    }
}

// MARK: - 2. Cross-OS Interactive Polls (`core-chat` parity)

struct CustomerCreatePollSheet: View {
    let onSendPoll: (String, [String], Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var question: String = ""
    @State private var options: [String] = ["", ""]
    @State private var allowMultiple: Bool = false

    private var cleanOptions: [String] {
        options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    private var canSubmit: Bool {
        !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && cleanOptions.count >= 2
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Question")
                            .font(.titleSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        TextField("Ask a question (e.g. Which time slot works best?)", text: $question, axis: .vertical)
                            .lineLimit(2...4)
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("Options (2–6)")
                                .font(.titleSmall)
                                .foregroundStyle(LipslayPalette.ink)
                            Spacer()
                            if options.count < 6 {
                                Button {
                                    options.append("")
                                } label: {
                                    Label("Add Option", systemImage: "plus.circle.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(LipslayPalette.coral)
                                }
                            }
                        }

                        ForEach(options.indices, id: \.self) { idx in
                            HStack(spacing: 8) {
                                Text("\(idx + 1).")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LipslayPalette.mute)
                                    .frame(width: 20)
                                TextField(
                                    "Option \(idx + 1)",
                                    text: Binding(
                                        get: { idx < options.count ? options[idx] : "" },
                                        set: { if idx < options.count { options[idx] = $0 } }
                                    )
                                )
                                    .padding(11)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs))
                                if options.count > 2 {
                                    Button(role: .destructive) {
                                        if idx < options.count {
                                            options.remove(at: idx)
                                        }
                                    } label: {
                                        Image(systemName: "minus.circle.fill")
                                            .foregroundStyle(LipslayPalette.danger)
                                    }
                                }
                            }
                        }
                    }

                    Toggle(isOn: $allowMultiple) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Allow Multiple Answers")
                                .font(.bodyMedium.weight(.semibold))
                                .foregroundStyle(LipslayPalette.ink)
                            Text("Participants can vote for more than one option.")
                                .font(.caption)
                                .foregroundStyle(LipslayPalette.mute)
                        }
                    }
                    .tint(LipslayPalette.coral)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm))

                    LipslayPrimaryButton(
                        title: "Send Interactive Poll",
                        icon: "chart.bar.doc.horizontal",
                        enabled: canSubmit
                    ) {
                        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSendPoll(q, Array(cleanOptions.prefix(6)), allowMultiple)
                        dismiss()
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Create Poll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct CustomerChatPollCard: View {
    let item: LipslayJSON
    let isMine: Bool
    var onVoted: (() -> Void)? = nil

    @State private var localVotedIndices: Set<Int> = []
    @State private var isVoting = false
    @State private var voteError: String?

    private let api = AppEnvironment.shared.api

    private struct PollOptionRow: Identifiable {
        let index: Int
        let text: String
        let votes: Int
        let isServerVoted: Bool

        var id: Int { index }
    }

    private var msgUuid: String {
        let u = item.string("uuid")
        return u.isEmpty ? item.string("id") : u
    }

    private var rawText: String {
        item.string("message").isEmpty ? item.string("body") : item.string("message")
    }

    private var pollObject: LipslayJSON {
        if item.json("poll").object != nil { return item.json("poll") }
        let meta = item.json("meta")
        if meta.object != nil && (meta.string("type").lowercased() == "poll" || !meta.array("options").isEmpty || !meta.string("question").isEmpty) {
            return meta
        }
        return item
    }

    private var questionText: String {
        let q = pollObject.string("question", default: item.string("question"))
        if !q.isEmpty { return q }
        let firstLine = rawText.components(separatedBy: "\n").first ?? ""
        let cleaned = firstLine.replacingOccurrences(of: "📊 Poll:", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Poll" : cleaned
    }

    private var allowMultiple: Bool {
        pollObject.bool("allow_multiple", default: item.bool("allow_multiple"))
    }

    private var parsedOptions: [PollOptionRow] {
        let rawOptions = !pollObject.array("options").isEmpty ? pollObject.array("options") : item.array("options")
        let myVoteIndices = Set(pollObject.array("my_votes").map(\.int) + item.array("my_votes").map(\.int))
        let voteCountsMap = pollObject.json("vote_counts").object ?? pollObject.json("results").object ?? [:]

        if !rawOptions.isEmpty {
            return rawOptions.enumerated().compactMap { idx, optJson in
                if let str = optJson.string, !str.isEmpty {
                    let countFromMap = (voteCountsMap["\(idx)"] as? NSNumber)?.intValue
                        ?? (voteCountsMap[str] as? NSNumber)?.intValue
                        ?? 0
                    let voted = myVoteIndices.contains(idx)
                    return PollOptionRow(index: idx, text: str, votes: countFromMap, isServerVoted: voted)
                }
                let text = optJson.string("text", default: optJson.string("option", default: optJson.string("label", default: optJson.string("title"))))
                guard !text.isEmpty else { return nil }
                let votes = optJson.int("votes", default: optJson.int("vote_count", default: optJson.int("count")))
                let voted = optJson.bool("voted", default: optJson.bool("is_voted", default: myVoteIndices.contains(idx)))
                return PollOptionRow(index: idx, text: text, votes: votes, isServerVoted: voted)
            }
        }

        // Fallback parse from `"📊 Poll: Question\n1. Opt1\n2. Opt2"`
        let lines = rawText.components(separatedBy: "\n").dropFirst()
        return lines.enumerated().compactMap { idx, line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let cleaned = trimmed.replacingOccurrences(of: "^\\d+\\.\\s*", with: "", options: .regularExpression)
            return PollOptionRow(index: idx, text: cleaned, votes: 0, isServerVoted: false)
        }
    }

    var body: some View {
        let opts = parsedOptions
        let totalVotes = opts.reduce(0) { sum, opt in
            let extra = (!opt.isServerVoted && localVotedIndices.contains(opt.index)) ? 1 : 0
            return sum + max(0, opt.votes + extra)
        }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "chart.bar.doc.horizontal.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isMine ? LipslayPalette.luxeGoldChampagne : LipslayPalette.coral)
                Text("ATELIER POLL")
                    .font(.system(size: 10, weight: .heavy))
                    .kerning(0.7)
                    .foregroundStyle(isMine ? .white.opacity(0.85) : LipslayPalette.coral)
                Spacer()
                if isVoting {
                    ProgressView().scaleEffect(0.7)
                }
            }

            Text(questionText)
                .font(.system(size: 14.5, weight: .bold))
                .foregroundStyle(isMine ? .white : LipslayPalette.ink)

            VStack(spacing: 7) {
                ForEach(opts) { opt in
                    let isSelected = opt.isServerVoted || localVotedIndices.contains(opt.index)
                    let effectiveCount = opt.votes + ((!opt.isServerVoted && localVotedIndices.contains(opt.index)) ? 1 : 0)
                    let fraction = totalVotes > 0 ? Double(effectiveCount) / Double(totalVotes) : 0.0
                    let pct = Int((fraction * 100.0).rounded())

                    Button {
                        Task { await vote(optionIndex: opt.index, optionText: opt.text) }
                    } label: {
                        ZStack(alignment: .leading) {
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(isMine ? Color.white.opacity(0.24) : LipslayPalette.coral.opacity(0.16))
                                    .frame(width: max(0, geo.size.width * fraction))
                            }

                            HStack(spacing: 8) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isMine ? .white : (isSelected ? LipslayPalette.coral : LipslayPalette.mute))
                                Text(opt.text)
                                    .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                                    .foregroundStyle(isMine ? .white : LipslayPalette.ink)
                                    .multilineTextAlignment(.leading)
                                Spacer()
                                if totalVotes > 0 || isSelected {
                                    Text("\(effectiveCount) (\(pct)%)")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(isMine ? .white.opacity(0.9) : LipslayPalette.mute)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 9)
                        }
                        .background(isMine ? Color.white.opacity(0.12) : LipslayPalette.pageBg)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(isSelected ? (isMine ? Color.white : LipslayPalette.coral) : LipslayPalette.border.opacity(0.5), lineWidth: isSelected ? 1.4 : 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(isVoting)
                }
            }

            if let err = voteError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(isMine ? .white.opacity(0.9) : LipslayPalette.danger)
            }

            HStack {
                Text(allowMultiple ? "Multiple choices allowed" : "Single choice")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isMine ? .white.opacity(0.76) : LipslayPalette.mute)
                Spacer()
                Text("\(totalVotes) vote\(totalVotes == 1 ? "" : "s")")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isMine ? .white.opacity(0.85) : LipslayPalette.mute)
            }
        }
        .padding(13)
        .frame(width: 268, alignment: .leading)
        .background(isMine ? LipslayPalette.coral : LipslayPalette.surface2)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func vote(optionIndex: Int, optionText: String) async {
        guard !msgUuid.isEmpty else { return }
        voteError = nil
        isVoting = true
        defer { isVoting = false }

        if allowMultiple {
            if localVotedIndices.contains(optionIndex) {
                localVotedIndices.remove(optionIndex)
            } else {
                localVotedIndices.insert(optionIndex)
            }
        } else {
            localVotedIndices = [optionIndex]
        }

        do {
            _ = try await api.post("/v1/messenger/polls/\(msgUuid)/vote", [
                "option_index": optionIndex,
                "option": optionText
            ])
            onVoted?()
        } catch {
            voteError = (error as? ApiError)?.message ?? error.localizedDescription
        }
    }
}

// MARK: - 3. Scheduled Messages Outbox & Sheets

struct ScheduledChatMessageItem: Identifiable, Codable, Equatable {
    let id: String
    let conversationKey: String
    let convId: Int
    let uuid: String
    let isBroadcast: Bool
    let text: String
    let scheduledAt: Date
    let createdAt: Date
}

enum CustomerScheduledMessageOutbox {
    private static let storageKey = "lipslay_scheduled_chat_outbox"

    static func loadAll() -> [ScheduledChatMessageItem] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([ScheduledChatMessageItem].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.scheduledAt < $1.scheduledAt }
    }

    static func saveAll(_ items: [ScheduledChatMessageItem]) {
        if let encoded = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(encoded, forKey: storageKey)
        }
    }

    static func pending(forConversationKey key: String) -> [ScheduledChatMessageItem] {
        loadAll().filter { $0.conversationKey == key }
    }

    static func enqueue(_ item: ScheduledChatMessageItem) {
        var current = loadAll()
        current.append(item)
        saveAll(current)
    }

    static func remove(id: String) {
        var current = loadAll()
        current.removeAll { $0.id == id }
        saveAll(current)
    }

    static func dueItems(forConversationKey key: String, now: Date = Date()) -> [ScheduledChatMessageItem] {
        loadAll().filter { $0.conversationKey == key && $0.scheduledAt <= now }
    }
}

struct CustomerScheduleMessageSheet: View {
    let initialText: String
    let onSchedule: (String, Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var messageText: String
    @State private var scheduledDate: Date = Date().addingTimeInterval(900)

    init(initialText: String, onSchedule: @escaping (String, Date) -> Void) {
        self.initialText = initialText
        self.onSchedule = onSchedule
        _messageText = State(initialValue: initialText)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Message")
                            .font(.titleSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        TextField("Write the message to send automatically…", text: $messageText, axis: .vertical)
                            .lineLimit(3...6)
                            .padding(12)
                            .background(LipslayPalette.surface2)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.sm))
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Quick Presets")
                            .font(.titleSmall)
                            .foregroundStyle(LipslayPalette.ink)
                        HStack(spacing: 8) {
                            presetChip("In 15m") { scheduledDate = Date().addingTimeInterval(900) }
                            presetChip("In 1h") { scheduledDate = Date().addingTimeInterval(3600) }
                            presetChip("In 3h") { scheduledDate = Date().addingTimeInterval(10800) }
                            presetChip("Tomorrow 9 AM") {
                                let cal = Calendar.current
                                let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) ?? Date().addingTimeInterval(86400)
                                scheduledDate = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
                            }
                        }
                    }

                    DatePicker(
                        "Send Date & Time",
                        selection: $scheduledDate,
                        in: Date().addingTimeInterval(60)...,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .datePickerStyle(.graphical)
                    .padding(12)
                    .background(LipslayPalette.surface2)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.md))

                    LipslayPrimaryButton(
                        title: "Schedule Message",
                        icon: "calendar.badge.clock",
                        enabled: !messageText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ) {
                        let clean = messageText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty else { return }
                        onSchedule(clean, max(Date().addingTimeInterval(5), scheduledDate))
                        dismiss()
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Schedule Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
    }

    private func presetChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(LipslayPalette.navBlue)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(LipslayPalette.surface2)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(LipslayPalette.border, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }
}

struct CustomerScheduledMessagesSheet: View {
    let items: [ScheduledChatMessageItem]
    let onSendNow: (ScheduledChatMessageItem) -> Void
    let onCancelItem: (ScheduledChatMessageItem) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if items.isEmpty {
                    LipslayEmptyState(
                        icon: "calendar.badge.clock",
                        title: "No Scheduled Messages",
                        subtitle: "Schedule any reminder or follow-up message from the + attachment menu."
                    )
                    .padding(.top, 36)
                } else {
                    List {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Label(
                                        item.scheduledAt.formatted(date: .abbreviated, time: .shortened),
                                        systemImage: "clock.fill"
                                    )
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(LipslayPalette.coral)
                                    Spacer()
                                }
                                Text(item.text)
                                    .font(.bodyMedium)
                                    .foregroundStyle(LipslayPalette.ink)
                                HStack(spacing: 12) {
                                    Button {
                                        onSendNow(item)
                                    } label: {
                                        Label("Send Now", systemImage: "paperplane.fill")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(LipslayPalette.coral)
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)

                                    Button(role: .destructive) {
                                        onCancelItem(item)
                                    } label: {
                                        Label("Cancel", systemImage: "trash")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(LipslayPalette.danger)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(LipslayPalette.danger.opacity(0.1))
                                            .clipShape(Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            .navigationTitle("Scheduled Outbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
