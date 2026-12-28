import Foundation
import BeamCore
import XCTest

final class CryptoInteropTests: XCTestCase {
    // Fixed 32-byte test vector shared identically with Android CryptoInteropTest.kt
    private let vectorHex = "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"

    func testKeyDerivationVectorAndPrint() throws {
        let secret = try XCTUnwrap(Data(hexString: vectorHex))
        let keys = try KeyDerivation.derive(from: secret)

        // Emit vector values for cross-platform verification log
        print("VECTOR_TOPIC=\(keys.channelTopic)")
        print("VECTOR_ENC=\(keys.encryptionKeyBytes.hexString)")
        print("VECTOR_MAC=\(keys.authKeyBytes.hexString)")
        print("VECTOR_FP=\(keys.fingerprint)")
        print("VECTOR_PRESENCE=\(keys.presenceKey(for: "device-a"))")
        print("VECTOR_CODE=\(PairingCode.encode(secret))")

        XCTAssertEqual(keys.channelTopic, "beamlink-v1-caf8b12c2c3dbc312f6902c0be298e25")
        XCTAssertEqual(keys.encryptionKeyBytes.hexString, "eb38d26808c20a30409a010bc5a7f1fcff2272f397a8284480170ffaa3232fef")
        XCTAssertEqual(keys.authKeyBytes.hexString, "cc61f9ebd970d660575ea5048f4afaf65089a202015a65c61165e29ed984d782")
        XCTAssertEqual(keys.fingerprint, "630DCD29")
        XCTAssertEqual(keys.presenceKey(for: "device-a"), "d591dad7fd38f30ae006be14")
        XCTAssertEqual(PairingCode.encode(secret), "BL1-AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8")
        XCTAssertEqual(try PairingCode.decode(PairingCode.encode(secret)), secret)
    }

    func testEnvelopeSealOpenAndTamperRejection() throws {
        let secret = try XCTUnwrap(Data(hexString: vectorHex))
        let keys = try KeyDerivation.derive(from: secret)
        let msg = ControlMessage.clipText(ClipTextPayload(
            text: "Hello from BeamLink 🔒",
            hash: "abc123",
            originTs: 1_700_000_000_000,
            forceNotify: true
        ))
        let plaintext = try msg.encode()
        let env = try EnvelopeCipher.sealEnvelope(
            plaintext: plaintext,
            keys: keys,
            senderId: "mac-1",
            messageId: "msg-1",
            timestampMs: 1_700_000_000_000
        )

        let opened = try EnvelopeCipher.openEnvelope(env, keys: keys)
        let decoded = try ControlMessage.decode(from: opened)
        XCTAssertEqual(decoded, msg)

        // Tamper timestamp -> AAD mismatch must fail
        let tampered = EncryptedEnvelope(v: env.v, id: env.id, sid: env.sid, ts: env.ts + 1, n: env.n, ct: env.ct)
        XCTAssertThrowsError(try EnvelopeCipher.openEnvelope(tampered, keys: keys))
    }

    func testReplayGuardRejectsDuplicatesAndStaleTimestamps() async {
        let guardActor = ReplayGuard(maxSkewMs: 300_000, capacity: 16)
        let now: Int64 = 1_700_000_000_000
        let first = await guardActor.validateAndRecord(messageId: "m1", timestampMs: now, nowMs: now)
        let dup = await guardActor.validateAndRecord(messageId: "m1", timestampMs: now, nowMs: now)
        let stale = await guardActor.validateAndRecord(messageId: "m2", timestampMs: now - 301_000, nowMs: now)
        XCTAssertTrue(first)
        XCTAssertFalse(dup)
        XCTAssertFalse(stale)
    }
}
