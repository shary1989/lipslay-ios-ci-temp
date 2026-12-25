import Foundation
import CryptoKit

/// Native Apple CryptoKit E2EE Engine (ECDH P-256 + HKDF-SHA256 / Android X.509 DER SHA-256 + AES-256-GCM + 60-digit Safety Number).
/// Mirrors VelCall Web (e2ee.ts) and Android (E2eeCryptoEngine.kt) with full cross-platform wire compatibility.
public enum VelCallE2EE {
    private static let envelopePrefix = "e2ee:v1:"
    private static let androidEnvelopePrefix = "e2ee:a1:"
    private static let salt = Data("velcall-e2ee-v1".utf8)
    private static let info = Data("velcall-aes256-gcm".utf8)
    private static let privKeyVaultSlot = "velcall.e2ee.identity_priv_raw"
    private static let pubKeyVaultSlot = "velcall.e2ee.identity_pub_der_b64"

    public static func generateIdentityKeyPair() -> (privateKey: P256.KeyAgreement.PrivateKey, publicKeyBase64: String) {
        let priv = P256.KeyAgreement.PrivateKey()
        return (priv, priv.publicKey.x963Representation.base64EncodedString())
    }

    /// Generates an Android-interoperable P-256 key pair whose public key is X.509 DER base64.
    public static func generateCrossPlatformKeyPair() -> (privateKey: P256.KeyAgreement.PrivateKey, publicKeyDerBase64: String) {
        let priv = P256.KeyAgreement.PrivateKey()
        return (priv, priv.publicKey.derRepresentation.base64EncodedString())
    }

    /// Loads or creates the device's persistent P-256 identity key pair inside iOS Keychain.
    public static func loadOrCreateIdentityKeyPair() -> (privateKey: P256.KeyAgreement.PrivateKey, publicKeyDerBase64: String, publicKeyX963Base64: String) {
        if let rawPriv = VelCallKeychainVault.readData(forKey: privKeyVaultSlot),
           let restored = try? P256.KeyAgreement.PrivateKey(rawRepresentation: rawPriv) {
            let derB64 = restored.publicKey.derRepresentation.base64EncodedString()
            let x963B64 = restored.publicKey.x963Representation.base64EncodedString()
            return (restored, derB64, x963B64)
        }
        let fresh = P256.KeyAgreement.PrivateKey()
        VelCallKeychainVault.saveData(fresh.rawRepresentation, forKey: privKeyVaultSlot)
        let derB64 = fresh.publicKey.derRepresentation.base64EncodedString()
        VelCallKeychainVault.saveString(derB64, forKey: pubKeyVaultSlot)
        return (fresh, derB64, fresh.publicKey.x963Representation.base64EncodedString())
    }

    public static func parsePeerPublicKey(_ base64: String) throws -> P256.KeyAgreement.PublicKey {
        guard let raw = Data(base64Encoded: base64) else {
            throw NSError(domain: "VelCallE2EE", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid peer public key"])
        }
        if let derPub = try? P256.KeyAgreement.PublicKey(derRepresentation: raw) {
            return derPub
        }
        if let x963Pub = try? P256.KeyAgreement.PublicKey(x963Representation: raw) {
            return x963Pub
        }
        return try P256.KeyAgreement.PublicKey(compactRepresentation: raw)
    }

    public static func deriveSharedKey(
        privateKey: P256.KeyAgreement.PrivateKey,
        peerPublicKeyBase64: String
    ) throws -> SymmetricKey {
        let peerPub = try parsePeerPublicKey(peerPublicKeyBase64)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: peerPub)
        return secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
    }

    /// Android `E2eeCryptoEngine.deriveSharedSecret` compatible key: `SHA-256(ECDH_raw_secret)`.
    public static func deriveAndroidCompatibleKey(
        privateKey: P256.KeyAgreement.PrivateKey,
        peerPublicKeyBase64: String
    ) throws -> SymmetricKey {
        let peerPub = try parsePeerPublicKey(peerPublicKeyBase64)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: peerPub)
        let digest = secret.withUnsafeBytes { ptr in
            SHA256.hash(data: Data(ptr))
        }
        return SymmetricKey(data: Data(digest))
    }

    public static func encryptAndroidCompatible(key: SymmetricKey, plaintext: String) throws -> String {
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key)
        guard let combined = sealed.combined else {
            throw NSError(domain: "VelCallE2EE", code: 2, userInfo: [NSLocalizedDescriptionKey: "AES-GCM seal failed"])
        }
        return androidEnvelopePrefix + combined.base64EncodedString()
    }

    public static func decryptAuto(
        privateKey: P256.KeyAgreement.PrivateKey,
        peerPublicKeyBase64: String,
        envelope: String
    ) throws -> String {
        if envelope.hasPrefix(androidEnvelopePrefix) {
            let key = try deriveAndroidCompatibleKey(privateKey: privateKey, peerPublicKeyBase64: peerPublicKeyBase64)
            let b64 = String(envelope.dropFirst(androidEnvelopePrefix.count))
            guard let combined = Data(base64Encoded: b64), combined.count >= 28 else {
                throw NSError(domain: "VelCallE2EE", code: 4, userInfo: [NSLocalizedDescriptionKey: "Envelope too short"])
            }
            let box = try AES.GCM.SealedBox(combined: combined)
            let plain = try AES.GCM.open(box, using: key)
            return String(decoding: plain, as: UTF8.self)
        }
        if envelope.hasPrefix(envelopePrefix) {
            if let hkdfKey = try? deriveSharedKey(privateKey: privateKey, peerPublicKeyBase64: peerPublicKeyBase64),
               let opened = try? decrypt(key: hkdfKey, envelope: envelope) {
                return opened
            }
            let androidKey = try deriveAndroidCompatibleKey(privateKey: privateKey, peerPublicKeyBase64: peerPublicKeyBase64)
            return try decrypt(key: androidKey, envelope: envelope)
        }
        return envelope
    }

    /// Android `E2eeCryptoEngine.fingerprint` 8-byte hex fingerprint (`A1:B2:...:F0`).
    public static func keyFingerprint(_ encodedKey: Data) -> String {
        let digest = Array(SHA256.hash(data: encodedKey).prefix(8))
        return digest.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    public static func encrypt(key: SymmetricKey, plaintext: String) throws -> String {
        let sealed = try AES.GCM.seal(Data(plaintext.utf8), using: key)
        guard let combined = sealed.combined else {
            throw NSError(domain: "VelCallE2EE", code: 2, userInfo: [NSLocalizedDescriptionKey: "AES-GCM seal failed"])
        }
        return envelopePrefix + combined.base64EncodedString()
    }

    public static func decrypt(key: SymmetricKey, envelope: String) throws -> String {
        guard envelope.hasPrefix(envelopePrefix) else {
            throw NSError(domain: "VelCallE2EE", code: 3, userInfo: [NSLocalizedDescriptionKey: "Invalid E2EE prefix"])
        }
        let b64 = String(envelope.dropFirst(envelopePrefix.count))
        guard let combined = Data(base64Encoded: b64), combined.count >= 28 else {
            throw NSError(domain: "VelCallE2EE", code: 4, userInfo: [NSLocalizedDescriptionKey: "Envelope too short"])
        }
        let box = try AES.GCM.SealedBox(combined: combined)
        let plain = try AES.GCM.open(box, using: key)
        return String(decoding: plain, as: UTF8.self)
    }

    /// Normalizes any supported P-256 public key (65-byte x963, 32-byte compact, or 91-byte X.509 DER) to X.509 DER base64.
    public static func normalizePublicKeyToDerBase64(_ base64: String) -> String {
        guard let parsed = try? parsePeerPublicKey(base64) else { return base64 }
        return parsed.derRepresentation.base64EncodedString()
    }

    /// Deterministic 60-digit Safety Number formatted as 12 groups of 5 digits (X.509 DER normalized — bit-identical to Android!).
    public static func safetyNumber(pubA: String, pubB: String) -> String {
        let normA = normalizePublicKeyToDerBase64(pubA)
        let normB = normalizePublicKeyToDerBase64(pubB)
        let sorted = [normA, normB].sorted()
        let material = Data((sorted[0] + "|" + sorted[1]).utf8)
        var block = Data(SHA256.hash(data: material))
        var groups: [String] = []
        var offset = 0
        while groups.count < 12 {
            if offset + 4 > block.count {
                var next = block
                next.append(material)
                block = Data(SHA256.hash(data: next))
                offset = 0
            }
            let val = (UInt32(block[offset]) << 24)
                | (UInt32(block[offset + 1]) << 16)
                | (UInt32(block[offset + 2]) << 8)
                | UInt32(block[offset + 3])
            groups.append(String(format: "%05u", val % 100_000))
            offset += 4
        }
        return groups.joined(separator: " ")
    }
}
