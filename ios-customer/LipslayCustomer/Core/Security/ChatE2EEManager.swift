import Foundation
import CryptoKit
import Security
import SwiftUI
import UIKit

/// LOCK-207 P3 Enterprise E2EE Key Manager (`CryptoKit` P-256 ECDH + HKDF-SHA256 + AES-256-GCM).
/// Mirrors Android `:core-chat` `LipslayE2eeKeyManager.kt`:
///  - Hardware-safe Keychain storage (`com.lipslay.e2ee.p256.priv`)
///  - Wire format: `"enc:v1:" + base64(nonce[12] + ciphertext + tag[16])` (supports empty plaintext `>= 28` bytes)
///  - Off-main-thread 60-digit deterministic SHA-256 Safety Number verification
final class ChatE2EEManager {
    static let shared = ChatE2EEManager()

    private static let keychainAccount = "com.lipslay.e2ee.p256.priv"
    private static let keychainService = "com.lipslay.Customerapp.e2ee"
    private static let hkdfInfo = Data("lipslay-e2ee-v1".utf8)
    private static let envelopePrefix = "enc:v1:"

    private let lock = NSLock()
    private var cachedPrivateKey: P256.KeyAgreement.PrivateKey?
    private var peerKeyCache: [Int: String] = [:]
    private var hasPublishedOwnKey = false

    private init() {}

    // MARK: - Keychain Identity Keypair

    private func loadOrCreatePrivateKey() -> P256.KeyAgreement.PrivateKey {
        lock.lock()
        defer { lock.unlock() }
        if let existing = cachedPrivateKey { return existing }

        if let data = Self.readKeychain(),
           let restored = try? P256.KeyAgreement.PrivateKey(rawRepresentation: data) {
            cachedPrivateKey = restored
            return restored
        }

        let created = P256.KeyAgreement.PrivateKey()
        Self.saveKeychain(created.rawRepresentation)
        cachedPrivateKey = created
        return created
    }

    var ownPublicKeyBase64: String {
        loadOrCreatePrivateKey().publicKey.rawRepresentation.base64EncodedString()
    }

    var ownPublicKeyRaw: Data {
        loadOrCreatePrivateKey().publicKey.rawRepresentation
    }

    func resetPublishedFlag() {
        lock.lock()
        hasPublishedOwnKey = false
        peerKeyCache.removeAll()
        lock.unlock()
    }

    // MARK: - Backend Key Exchange

    func publishOwnPublicKey(api: ApiClient = AppEnvironment.shared.api, force: Bool = false) async {
        guard SessionStore.shared.isLoggedIn else { return }
        let shouldSkip = lock.withLock { () -> Bool in
            if !force && hasPublishedOwnKey { return true }
            return false
        }
        if shouldSkip { return }

        let pubB64 = ownPublicKeyBase64
        let payload: [String: Any] = [
            "public_key": pubB64,
            "algorithm": "ECDH-P256-HKDF-SHA256-AES256GCM",
            "platform": "ios"
        ]
        if (try? await api.post("/v1/chat/e2ee/keys", payload)) != nil {
            lock.withLock {
                hasPublishedOwnKey = true
            }
        }
    }

    func fetchPeerPublicKey(userId: Int, api: ApiClient = AppEnvironment.shared.api) async -> String? {
        guard userId > 0 else { return nil }
        if let cached = lock.withLock({ peerKeyCache[userId] }), !cached.isEmpty {
            return cached
        }
        guard let res = try? await api.get("/v1/chat/e2ee/keys/\(userId)") else {
            return nil
        }
        let keyObj = res.json("key").object != nil ? res.json("key") : res.json("data")
        let candidates = [
            res.string("public_key"),
            keyObj.string("public_key"),
            res.jsonArray("keys").first?.string("public_key") ?? ""
        ]
        if let found = candidates.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            lock.withLock {
                peerKeyCache[userId] = found
            }
            return found
        }
        return nil
    }

    // MARK: - ECDH + HKDF-SHA256 + AES-256-GCM

    private func deriveSymmetricKey(peerPublicKeyBase64: String) -> SymmetricKey? {
        guard let peerRaw = Data(base64Encoded: peerPublicKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines)),
              let peerKey = try? P256.KeyAgreement.PublicKey(rawRepresentation: peerRaw) else {
            return nil
        }
        let priv = loadOrCreatePrivateKey()
        guard let sharedSecret = try? priv.sharedSecretFromKeyAgreement(with: peerKey) else {
            return nil
        }
        return sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(),
            sharedInfo: Self.hkdfInfo,
            outputByteCount: 32
        )
    }

    func encrypt(_ plaintext: String, peerPublicKeyBase64: String) -> String? {
        guard let key = deriveSymmetricKey(peerPublicKeyBase64: peerPublicKeyBase64),
              let data = plaintext.data(using: .utf8),
              let sealed = try? AES.GCM.seal(data, using: key),
              let combined = sealed.combined,
              combined.count >= 28 else {
            return nil
        }
        return Self.envelopePrefix + combined.base64EncodedString()
    }

    func decrypt(_ envelope: String, peerPublicKeyBase64: String) -> String? {
        guard envelope.hasPrefix(Self.envelopePrefix) else { return nil }
        let b64 = String(envelope.dropFirst(Self.envelopePrefix.count))
        guard let combined = Data(base64Encoded: b64),
              combined.count >= 28,
              let key = deriveSymmetricKey(peerPublicKeyBase64: peerPublicKeyBase64),
              let box = try? AES.GCM.SealedBox(combined: combined),
              let opened = try? AES.GCM.open(box, using: key) else {
            return nil
        }
        return String(data: opened, encoding: .utf8)
    }

    // MARK: - Deterministic 60-Digit Safety Number (Off Main Thread)

    func computeSafetyNumber(peerPublicKeyBase64: String?) async -> String {
        let ownRaw = ownPublicKeyRaw
        return await Task.detached(priority: .userInitiated) {
            var material = Data()
            if let b64 = peerPublicKeyBase64?.trimmingCharacters(in: .whitespacesAndNewlines),
               let peerRaw = Data(base64Encoded: b64), !peerRaw.isEmpty {
                let pair = [ownRaw, peerRaw].sorted { lhs, rhs in
                    lhs.lexicographicallyPrecedes(rhs)
                }
                material.append(pair[0])
                material.append(pair[1])
            } else {
                material.append(ownRaw)
            }

            let digest = Array(SHA256.hash(data: material)) // 32 bytes
            var digits = ""
            digits.reserveCapacity(60)
            var idx = 0
            while digits.count < 60 {
                let a = UInt32(digest[idx % digest.count])
                let b = UInt32(digest[(idx + 1) % digest.count])
                let c = UInt32(digest[(idx + 2) % digest.count])
                let chunk = ((a << 16) | (b << 8) | c) % 100_000
                digits += String(format: "%05u", chunk)
                idx += 2
            }
            let clean = String(digits.prefix(60))
            return stride(from: 0, to: clean.count, by: 5).map { offset -> String in
                let start = clean.index(clean.startIndex, offsetBy: offset)
                let end = clean.index(start, offsetBy: 5)
                return String(clean[start..<end])
            }.joined(separator: " ")
        }.value
    }

    // MARK: - Keychain Helpers

    private static func readKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return data
    }

    private static func saveKeychain(_ data: Data) {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}

/// SwiftUI Safety Number Verification Sheet (parity with Android `ChatP1P3ParitySheets.kt`).
struct CustomerE2EESafetyNumberSheet: View {
    let peerName: String
    let peerUserId: Int

    @Environment(\.dismiss) private var dismiss
    @State private var safetyNumber: String = ""
    @State private var peerKeyFound: Bool = false
    @State private var isLoading: Bool = true
    @State private var copiedBanner: Bool = false

    private var groups: [String] {
        safetyNumber.split(separator: " ").map(String.init)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    ZStack {
                        Circle()
                            .fill(Color(hex: 0x10B981).opacity(0.16))
                            .frame(width: 78, height: 78)
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundColor(Color(hex: 0x10B981))
                    }
                    .padding(.top, 12)

                    VStack(spacing: 6) {
                        Text("Verify Security Code")
                            .font(.headlineMedium)
                            .foregroundColor(LipslayPalette.ink)
                        Text("End-to-End Encrypted with \(peerName.isEmpty ? "Lipslay User" : peerName)")
                            .font(.bodySmall)
                            .foregroundColor(LipslayPalette.mute)
                            .multilineTextAlignment(.center)
                    }

                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundColor(Color(hex: 0x10B981))
                        Text("ECDH P-256 · HKDF-SHA256 · AES-256-GCM")
                            .font(.system(size: 11.5, weight: .bold))
                            .foregroundColor(Color(hex: 0x10B981))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(hex: 0x10B981).opacity(0.12))
                    .clipShape(Capsule())

                    if isLoading {
                        ProgressView("Computing 60-digit Safety Number…")
                            .padding(.vertical, 24)
                    } else {
                        LazyVGrid(columns: [
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10),
                            GridItem(.flexible(), spacing: 10)
                        ], spacing: 12) {
                            ForEach(Array(groups.enumerated()), id: \.offset) { _, g in
                                Text(g)
                                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                                    .foregroundColor(LipslayPalette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(LipslayPalette.surface2)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                        .padding(14)
                        .background(LipslayPalette.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(LipslayPalette.border, lineWidth: 1)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                        Text(
                            peerKeyFound
                                ? "Compare these 60 digits with \(peerName)'s device to confirm your chat is cryptographically verified."
                                : "Showing your device's P-256 identity fingerprint. When \(peerName) opens this chat on an E2EE-enabled build, their key pairs automatically."
                        )
                        .font(.caption)
                        .foregroundColor(LipslayPalette.mute)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                    }

                    Button {
                        UIPasteboard.general.string = safetyNumber
                        withAnimation(.easeInOut(duration: 0.2)) { copiedBanner = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                            withAnimation(.easeOut(duration: 0.2)) { copiedBanner = false }
                        }
                    } label: {
                        Label(copiedBanner ? "Fingerprint Copied" : "Copy Safety Number", systemImage: copiedBanner ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(Color(hex: 0x10B981))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(safetyNumber.isEmpty)
                }
                .padding(20)
            }
            .background(LipslayPalette.pageBg.ignoresSafeArea())
            .navigationTitle("Encryption")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                isLoading = true
                await ChatE2EEManager.shared.publishOwnPublicKey()
                let peerKey = await ChatE2EEManager.shared.fetchPeerPublicKey(userId: peerUserId)
                peerKeyFound = (peerKey != nil)
                safetyNumber = await ChatE2EEManager.shared.computeSafetyNumber(peerPublicKeyBase64: peerKey)
                isLoading = false
            }
        }
    }
}
