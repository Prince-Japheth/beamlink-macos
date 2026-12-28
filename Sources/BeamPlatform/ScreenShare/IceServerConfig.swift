import Foundation
import WebRTC

public struct IceServerConfig: Sendable, Equatable {
    public let turnUrl: String
    public let turnUsername: String
    public let turnPassword: String

    public init(turnUrl: String = "", turnUsername: String = "", turnPassword: String = "") {
        self.turnUrl = turnUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        self.turnUsername = turnUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        self.turnPassword = turnPassword
    }

    public func makeRTCIceServers() -> [RTCIceServer] {
        var servers: [RTCIceServer] = [
            RTCIceServer(urlStrings: [
                "stun:stun.l.google.com:19302",
                "stun:stun1.l.google.com:19302"
            ])
        ]
        if !turnUrl.isEmpty {
            servers.append(RTCIceServer(
                urlStrings: [turnUrl],
                username: turnUsername.isEmpty ? nil : turnUsername,
                credential: turnPassword.isEmpty ? nil : turnPassword
            ))
        }
        return servers
    }
}

