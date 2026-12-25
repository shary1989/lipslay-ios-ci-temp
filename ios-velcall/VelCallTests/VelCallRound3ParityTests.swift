import XCTest
@testable import VelCall

final class VelCallRound3ParityTests: XCTestCase {

    func testCrossPlatformAndroidAndIosE2EERoundTrip() throws {
        let alice = VelCallE2EE.generateCrossPlatformKeyPair()
        let bob = VelCallE2EE.generateCrossPlatformKeyPair()

        // Android-compatible X.509 DER + SHA-256(ECDH) + AES-256-GCM ("e2ee:a1:")
        let aliceKey = try VelCallE2EE.deriveAndroidCompatibleKey(
            privateKey: alice.privateKey,
            peerPublicKeyBase64: bob.publicKeyDerBase64
        )
        let plaintext = "Salam from VelCall iOS Build 9 · 100% Android Parity 🔒"
        let envelope = try VelCallE2EE.encryptAndroidCompatible(key: aliceKey, plaintext: plaintext)
        XCTAssertTrue(envelope.hasPrefix("e2ee:a1:"))

        let decryptedByBob = try VelCallE2EE.decryptAuto(
            privateKey: bob.privateKey,
            peerPublicKeyBase64: alice.publicKeyDerBase64,
            envelope: envelope
        )
        XCTAssertEqual(decryptedByBob, plaintext)

        // iOS x963 + HKDF ("e2ee:v1:") round-trip
        let iosKeyA = try VelCallE2EE.deriveSharedKey(
            privateKey: alice.privateKey,
            peerPublicKeyBase64: bob.publicKeyDerBase64
        )
        let v1Envelope = try VelCallE2EE.encrypt(key: iosKeyA, plaintext: plaintext)
        XCTAssertTrue(v1Envelope.hasPrefix("e2ee:v1:"))
        let decryptedV1 = try VelCallE2EE.decryptAuto(
            privateKey: bob.privateKey,
            peerPublicKeyBase64: alice.publicKeyDerBase64,
            envelope: v1Envelope
        )
        XCTAssertEqual(decryptedV1, plaintext)

        // Deterministic symmetric 60-digit Safety Number (12 groups of 5 digits) & DER vs x963 bit-equality
        let sn1 = VelCallE2EE.safetyNumber(pubA: alice.publicKeyDerBase64, pubB: bob.publicKeyDerBase64)
        let sn2 = VelCallE2EE.safetyNumber(pubA: bob.publicKeyDerBase64, pubB: alice.publicKeyDerBase64)
        let aliceX963 = alice.privateKey.publicKey.x963Representation.base64EncodedString()
        let bobX963 = bob.privateKey.publicKey.x963Representation.base64EncodedString()
        let snX963 = VelCallE2EE.safetyNumber(pubA: aliceX963, pubB: bobX963)
        let snMixed = VelCallE2EE.safetyNumber(pubA: aliceX963, pubB: bob.publicKeyDerBase64)
        XCTAssertEqual(sn1, sn2)
        XCTAssertEqual(sn1, snX963)
        XCTAssertEqual(sn1, snMixed)
        XCTAssertEqual(sn1.split(separator: " ").count, 12)
    }

    func testSnakeCaseToCamelCaseArabicAndUrduLocalization() {
        // Previously snake_case keys missed camelCase VelStrings enum cases and fell back to English
        let arSearch = VelStrings.tr("ar", "search_chats")
        let urSearch = VelStrings.tr("ur", "search_chats")
        let enSearch = VelStrings.tr("en", "search_chats")
        XCTAssertNotEqual(arSearch, enSearch)
        XCTAssertNotEqual(urSearch, enSearch)

        let arLocked = VelStrings.tr("ar", "locked_chats")
        let urLocked = VelStrings.tr("ur", "locked_chats")
        XCTAssertNotEqual(arLocked, "Locked Chats")
        XCTAssertNotEqual(urLocked, "Locked Chats")

        let arMissed = VelStrings.tr("ar", "missed")
        let urMissed = VelStrings.tr("ur", "missed")
        XCTAssertEqual(arMissed, "فائتة")
        XCTAssertEqual(urMissed, "مس کالز")
    }

    func testDeterministicFNV1aAvatarHashStability() {
        let h1 = LuxuryAvatarView.deterministicStableHash("Simran Atelier")
        let h2 = LuxuryAvatarView.deterministicStableHash("Simran Atelier")
        let h3 = LuxuryAvatarView.deterministicStableHash("Sheraz Aslam")
        XCTAssertEqual(h1, h2)
        XCTAssertGreaterThan(h1, 0)
        XCTAssertNotEqual(h1, h3)
    }

    func testSQLiteWALPersistenceAndFullTextSearch() {
        let tempDBPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("velcall_test_\(UUID().uuidString).sqlite3").path
        defer { try? FileManager.default.removeItem(atPath: tempDBPath) }

        let db = VelCallSQLiteDatabase(customPath: tempDBPath)
        let conv = VCConversation(id: 901, uuid: "u-901", title: "Dubai VIP Desk", lastMessage: "Ready")
        db.saveConversations([conv])

        let msg1 = VCMessage(id: 5001, conversationId: 901, senderId: 7, senderName: "Ali", text: "Encrypted CoTURN video call active")
        let msg2 = VCMessage(id: 5002, conversationId: 901, senderId: 8, senderName: "Sara", text: "HD photo received")
        db.saveMessages(conversationId: 901, messages: [msg1, msg2])

        // Queue sync barrier happens inside load methods
        let loadedConvs = db.loadConversations()
        XCTAssertEqual(loadedConvs.count, 1)
        XCTAssertEqual(loadedConvs.first?.title, "Dubai VIP Desk")

        let loadedMsgs = db.loadMessages(conversationId: 901)
        XCTAssertEqual(loadedMsgs.count, 2)

        let ftsHits = db.searchMessagesFTS(query: "CoTURN")
        XCTAssertEqual(ftsHits.count, 1)
        XCTAssertEqual(ftsHits.first?.id, 5001)
    }

    func testPKZipChatExportArchiveMagicBytes() throws {
        let zipURL = try VelCallZipExporter.writeChatExportZip(
            chatTitle: "VelCall Executive",
            transcriptText: "Ali: Marhaba\nSara: Wa Alaikum Salam",
            includeMedia: true,
            mediaFiles: [("note.txt", Data("attachment-payload".utf8))]
        )
        defer { try? FileManager.default.removeItem(at: zipURL) }

        let bytes = try Data(contentsOf: zipURL)
        XCTAssertGreaterThan(bytes.count, 64)
        // PKZIP Local File Header signature: 0x50 0x4B 0x03 0x04 ("PK\x03\x04")
        XCTAssertEqual(bytes[0], 0x50)
        XCTAssertEqual(bytes[1], 0x4B)
        XCTAssertEqual(bytes[2], 0x03)
        XCTAssertEqual(bytes[3], 0x04)
    }
}
