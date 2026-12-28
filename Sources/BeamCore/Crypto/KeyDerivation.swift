import CryptoKit
import Foundation

public struct DerivedKeys: Sendable {
    public let channelTopic: String
    public let encryptionKey: SymmetricKey
    public let encryptionKeyBytes: Data
    public let authKey: SymmetricKey
    public let authKeyBytes: Data
    public let fingerprint: String

    public func presenceKey(for deviceId: String) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data(deviceId.utf8), using: authKey)
        return String(Data(mac).hexString.prefix(24))
    }
}

public enum PairingCodeError: Error, LocalizedError, Equatable {
    case invalidPrefix
    case invalidBase64
    case invalidKeyLength(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidPrefix:
            return "Pairing code must start with \(ProtocolConstants.pairingPrefix)."
        case .invalidBase64:
            return "Pairing code contains invalid characters."
        case .invalidKeyLength(let length):
            return "Expected a 32-byte secret, received \(length) bytes."
        }
    }
}

public enum KeyDerivation {
    public static func generateMasterSecret() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "Failed to generate cryptographically secure random bytes")
        return Data(bytes)
    }

    public static func derive(from masterSecret: Data) throws -> DerivedKeys {
        guard masterSecret.count == 32 else {
            throw PairingCodeError.invalidKeyLength(masterSecret.count)
        }
        let ikm = SymmetricKey(data: masterSecret)
        let salt = Data(ProtocolConstants.hkdfSalt.utf8)

        let topicBytes = hkdfDerive(ikm: ikm, salt: salt, info: ProtocolConstants.topicInfo)
        let encBytes = hkdfDerive(ikm: ikm, salt: salt, info: ProtocolConstants.aeadKeyInfo)
        let macBytes = hkdfDerive(ikm: ikm, salt: salt, info: ProtocolConstants.macKeyInfo)

        let topicHex = String(topicBytes.hexString.prefix(32))
        let fingerprint = String(SHA256.hash(data: masterSecret).hexString.prefix(8)).uppercased()

        return DerivedKeys(
            channelTopic: "kdeonline-v1-\(topicHex)",
            encryptionKey: SymmetricKey(data: encBytes),
            encryptionKeyBytes: encBytes,
            authKey: SymmetricKey(data: macBytes),
            authKeyBytes: macBytes,
            fingerprint: fingerprint
        )
    }

    private static func hkdfDerive(ikm: SymmetricKey, salt: Data, info: String) -> Data {
        let derived = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: salt,
            info: Data(info.utf8),
            outputByteCount: 32
        )
        return derived.withUnsafeBytes { Data($0) }
    }
}

public enum PairingCode {
    public static func encode(_ masterSecret: Data) -> String {
        precondition(masterSecret.count == 32, "Master secret must be 32 bytes")
        let b64url = masterSecret.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return ProtocolConstants.pairingPrefix + b64url
    }

    public static func decode(_ code: String) throws -> Data {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(ProtocolConstants.pairingPrefix) else {
            throw PairingCodeError.invalidPrefix
        }
        var b64 = String(trimmed.dropFirst(ProtocolConstants.pairingPrefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder != 0 {
            b64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: b64) else {
            throw PairingCodeError.invalidBase64
        }
        guard data.count == 32 else {
            throw PairingCodeError.invalidKeyLength(data.count)
        }
        return data
    }
}

public extension Sequence where Element == UInt8 {
    var hexString: String {
        var result = ""
        for byte in self {
            result.append(hexAlphabet[Int(byte >> 4)])
            result.append(hexAlphabet[Int(byte & 0x0f)])
        }
        return result
    }
}

private let hexAlphabet: [Character] = Array("0123456789abcdef")

public extension Data {
    var sha256Hex: String {
        SHA256.hash(data: self).hexString
    }

    init?(hexString: String) {
        let clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        self.init(bytes)
    }
}

