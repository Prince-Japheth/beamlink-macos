import Foundation

public struct PhoenixFrame: @unchecked Sendable {
    public let topic: String
    public let event: String
    public let payload: [String: Any]
    public let ref: String?
    public let joinRef: String?

    public init(
        topic: String,
        event: String,
        payload: [String: Any],
        ref: String? = nil,
        joinRef: String? = nil
    ) {
        self.topic = topic
        self.event = event
        self.payload = payload
        self.ref = ref
        self.joinRef = joinRef
    }

    public func encodeToString() throws -> String {
        var obj: [String: Any] = [
            "topic": topic,
            "event": event,
            "payload": payload
        ]
        if let ref { obj["ref"] = ref } else { obj["ref"] = NSNull() }
        if let joinRef { obj["join_ref"] = joinRef }
        let data = try JSONSerialization.data(withJSONObject: obj, options: [])
        guard let str = String(data: data, encoding: .utf8) else {
            throw NSError(domain: "PhoenixFrame", code: -1, userInfo: [NSLocalizedDescriptionKey: "Failed UTF-8 encode"])
        }
        return str
    }

    public static func decode(from text: String) -> PhoenixFrame? {
        guard let data = text.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let topic = dict["topic"] as? String,
              let event = dict["event"] as? String else {
            return nil
        }
        let payload = dict["payload"] as? [String: Any] ?? [:]
        let ref = dict["ref"] as? String
        let joinRef = dict["join_ref"] as? String
        return PhoenixFrame(topic: topic, event: event, payload: payload, ref: ref, joinRef: joinRef)
    }

    public static func heartbeat(ref: String) -> PhoenixFrame {
        PhoenixFrame(topic: "phoenix", event: "heartbeat", payload: [:], ref: ref)
    }

    public static func join(channelTopic: String, presenceKey: String, ref: String) -> PhoenixFrame {
        PhoenixFrame(
            topic: "realtime:\(channelTopic)",
            event: "phx_join",
            payload: [
                "config": [
                    "broadcast": ["self": false, "ack": true],
                    "presence": ["key": presenceKey]
                ]
            ],
            ref: ref,
            joinRef: ref
        )
    }

    public static func broadcast(
        channelTopic: String,
        eventName: String,
        innerPayload: [String: Any],
        ref: String
    ) -> PhoenixFrame {
        PhoenixFrame(
            topic: "realtime:\(channelTopic)",
            event: "broadcast",
            payload: [
                "type": "broadcast",
                "event": eventName,
                "payload": innerPayload
            ],
            ref: ref
        )
    }
}
