import CryptoKit
import Foundation

public enum EnvelopeCipherError: Error, LocalizedError, Equatable {
    case unsupportedVersion(Int)
    case invalidNonce
    case invalidCiphertext
    case authenticationFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return "Unsupported wire protocol version: \(version)"
        case .invalidNonce:
            return "Invalid AES-GCM nonce length."
        case .invalidCiphertext:
            return "Ciphertext is missing or too short for authentication tag."
        case .authenticationFailed:
            return "AES-256-GCM authentication failed."
        }
    }
}

public enum EnvelopeCipher {
    private static let nonceLength = 12
    private static let tagLength = 16

    public static func messageAAD(
        channelTopic: String,
        senderId: String,
        messageId: String,
        timestampMs: Int64
    ) -> Data {
        Data("kdeonline:v1|\(channelTopic)|\(senderId)|\(messageId)|\(timestampMs)".utf8)
    }

    public static func chunkAAD(
        channelTopic: String,
        senderId: String,
        transferId: String,
        index: Int,
        total: Int
    ) -> Data {
        Data("kdeonline:v1|\(channelTopic)|\(senderId)|\(transferId)|\(index)|\(total)".utf8)
    }

    public static func sealEnvelope(
        plaintext: Data,
        keys: DerivedKeys,
        senderId: String,
        messageId: String = UUID().uuidString.lowercased(),
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> EncryptedEnvelope {
        let aad = messageAAD(
            channelTopic: keys.channelTopic,
            senderId: senderId,
            messageId: messageId,
            timestampMs: timestampMs
        )
        let (nonce, ctWithTag) = try encrypt(plaintext: plaintext, key: keys.encryptionKey, aad: aad)
        return EncryptedEnvelope(
            v: ProtocolConstants.protocolVersion,
            id: messageId,
            sid: senderId,
            ts: timestampMs,
            n: nonce.base64EncodedString(),
            ct: ctWithTag.base64EncodedString()
        )
    }

    public static func openEnvelope(
        _ envelope: EncryptedEnvelope,
        keys: DerivedKeys
    ) throws -> Data {
        guard envelope.v == ProtocolConstants.protocolVersion else {
            throw EnvelopeCipherError.unsupportedVersion(envelope.v)
        }
        let aad = messageAAD(
            channelTopic: keys.channelTopic,
            senderId: envelope.sid,
            messageId: envelope.id,
            timestampMs: envelope.ts
        )
        return try decrypt(
            nonceBase64: envelope.n,
            ctWithTagBase64: envelope.ct,
            key: keys.encryptionKey,
            aad: aad
        )
    }

    public static func sealChunk(
        rawBytes: Data,
        keys: DerivedKeys,
        senderId: String,
        transferId: String,
        index: Int,
        total: Int,
        timestampMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> EncryptedChunkFrame {
        let aad = chunkAAD(
            channelTopic: keys.channelTopic,
            senderId: senderId,
            transferId: transferId,
            index: index,
            total: total
        )
        let (nonce, ctWithTag) = try encrypt(plaintext: rawBytes, key: keys.encryptionKey, aad: aad)
        return EncryptedChunkFrame(
            v: ProtocolConstants.protocolVersion,
            tid: transferId,
            sid: senderId,
            i: index,
            t: total,
            ts: timestampMs,
            n: nonce.base64EncodedString(),
            ct: ctWithTag.base64EncodedString()
        )
    }

    public static func openChunk(
        _ frame: EncryptedChunkFrame,
        keys: DerivedKeys
    ) throws -> Data {
        guard frame.v == ProtocolConstants.protocolVersion else {
            throw EnvelopeCipherError.unsupportedVersion(frame.v)
        }
        let aad = chunkAAD(
            channelTopic: keys.channelTopic,
            senderId: frame.sid,
            transferId: frame.tid,
            index: frame.i,
            total: frame.t
        )
        return try decrypt(
            nonceBase64: frame.n,
            ctWithTagBase64: frame.ct,
            key: keys.encryptionKey,
            aad: aad
        )
    }

    private static func encrypt(plaintext: Data, key: SymmetricKey, aad: Data) throws -> (Data, Data) {
        var nonceBytes = [UInt8](repeating: 0, count: nonceLength)
        let status = SecRandomCopyBytes(kSecRandomDefault, nonceBytes.count, &nonceBytes)
        guard status == errSecSuccess else {
            throw EnvelopeCipherError.invalidNonce
        }
        let nonceData = Data(nonceBytes)
        let nonce = try AES.GCM.Nonce(data: nonceData)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
        var combined = Data()
        combined.reserveCapacity(sealed.ciphertext.count + sealed.tag.count)
        combined.append(sealed.ciphertext)
        combined.append(sealed.tag)
        return (nonceData, combined)
    }

    private static func decrypt(
        nonceBase64: String,
        ctWithTagBase64: String,
        key: SymmetricKey,
        aad: Data
    ) throws -> Data {
        guard let nonceData = Data(base64Encoded: nonceBase64), nonceData.count == nonceLength else {
            throw EnvelopeCipherError.invalidNonce
        }
        guard let combined = Data(base64Encoded: ctWithTagBase64), combined.count >= tagLength else {
            throw EnvelopeCipherError.invalidCiphertext
        }
        let splitIndex = combined.endIndex - tagLength
        let ciphertext = combined[combined.startIndex..<splitIndex]
        let tag = combined[splitIndex..<combined.endIndex]
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
            return try AES.GCM.open(box, using: key, authenticating: aad)
        } catch {
            throw EnvelopeCipherError.authenticationFailed
        }
    }
}

