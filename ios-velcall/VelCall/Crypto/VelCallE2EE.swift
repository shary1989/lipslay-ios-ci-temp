import Foundation
import CryptoKit

/// Native Apple CryptoKit E2EE Engine (ECDH P-256 + HKDF-SHA256 + AES-256-GCM + 60-digit Safety Number).
/// Mirrors VelCall Web (e2ee.ts) and Android (E2eeCryptoEngine.kt).
public enum VelCallE2EE {
    private static let envelopePrefix = "e2ee:v1:"
    private static let salt = Data("velcall-e2ee-v1".utf8)
    private static let info = Data("velcall-aes256-gcm".utf8)

    public static func generateIdentityKeyPair() -> (privateKey: P256.KeyAgreement.PrivateKey, publicKeyBase64: String) {
        let priv = P256.KeyAgreement.PrivateKey()
        return (priv, priv.publicKey.x963Representation.base64EncodedString())
    }

    public static func deriveSharedKey(
        privateKey: P256.KeyAgreement.PrivateKey,
        peerPublicKeyBase64: String
    ) throws -> SymmetricKey {
        guard let raw = Data(base64Encoded: peerPublicKeyBase64) else {
            throw NSError(domain: "VelCallE2EE", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid peer public key"])
        }
        let peerPub = try P256.KeyAgreement.PublicKey(x963Representation: raw)
        let secret = try privateKey.sharedSecretFromKeyAgreement(with: peerPub)
        return secret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: salt,
            sharedInfo: info,
            outputByteCount: 32
        )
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

    /// Deterministic 60-digit Safety Number formatted as 12 groups of 5 digits.
    public static func safetyNumber(pubA: String, pubB: String) -> String {
        let sorted = [pubA, pubB].sorted()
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
