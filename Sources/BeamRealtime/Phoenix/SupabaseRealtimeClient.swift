import Foundation
import BeamCore
import Network

public enum RealtimeEvent: Sendable {
    case connected
    case disconnected(String?)
    case joined
    case broadcast(event: String, payloadJSON: Data)
    case presenceChanged(onlineKeys: Set<String>)
    case error(String)
}

public actor SupabaseRealtimeClient {
    private let session: URLSession
    private var config: SupabaseConfig?
    private var channelTopic: String?
    private var presenceKey: String?
    private var webSocketTask: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var heartbeatTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var pathMonitor: NWPathMonitor?
    private let pathQueue = DispatchQueue(label: "com.beamlink.pathmonitor")

    private var refCounter: Int = 0
    private var shouldRun = false
    private var isJoined = false
    private var isHeartbeatPending = false
    private var reconnectAttempt = 0
    private var presenceKeys: Set<String> = []

    private nonisolated let eventContinuation: AsyncStream<RealtimeEvent>.Continuation
    public nonisolated let events: AsyncStream<RealtimeEvent>

    public init() {
        let cfg = URLSessionConfiguration.default
        cfg.waitsForConnectivity = true
        cfg.timeoutIntervalForRequest = 30
        self.session = URLSession(configuration: cfg)

        let (stream, cont) = AsyncStream.makeStream(of: RealtimeEvent.self)
        self.events = stream
        self.eventContinuation = cont
    }

    public func start(config: SupabaseConfig, channelTopic: String, presenceKey: String) {
        self.config = config
        self.channelTopic = channelTopic
        self.presenceKey = presenceKey
        self.shouldRun = true
        self.reconnectAttempt = 0
        startPathMonitorIfNeeded()
        openSocket()
    }

    public func stop() {
        shouldRun = false
        isJoined = false
        reconnectTask?.cancel()
        reconnectTask = nil
        heartbeatTask?.cancel()
        heartbeatTask = nil
        receiveTask?.cancel()
        receiveTask = nil
        pathMonitor?.cancel()
        pathMonitor = nil
        webSocketTask?.cancel(with: .normalClosure, reason: nil)
        webSocketTask = nil
        presenceKeys.removeAll()
        eventContinuation.yield(.disconnected("stopped"))
    }

    public func sendBroadcast(event: String, payloadObject: [String: Any]) async throws {
        guard let task = webSocketTask, let topic = channelTopic, isJoined else {
            throw NSError(
                domain: "SupabaseRealtimeClient",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "Realtime channel not joined."]
            )
        }
        let frame = PhoenixFrame.broadcast(
            channelTopic: topic,
            eventName: event,
            innerPayload: payloadObject,
            ref: nextRef()
        )
        let text = try frame.encodeToString()
        try await task.send(.string(text))
    }

    public func sendEncodableBroadcast<T: Encodable>(event: String, value: T) async throws {
        let data = try JSONEncoder().encode(value)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(
                domain: "SupabaseRealtimeClient",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: "Broadcast payload must be JSON object."]
            )
        }
        try await sendBroadcast(event: event, payloadObject: obj)
    }

    private func nextRef() -> String {
        refCounter &+= 1
        return String(refCounter)
    }

    private func openSocket() {
        heartbeatTask?.cancel()
        receiveTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        isJoined = false
        isHeartbeatPending = false

        guard shouldRun,
              let config,
              let url = config.realtimeWebSocketURL,
              let topic = channelTopic,
              let presenceKey else {
            eventContinuation.yield(.error("Invalid Supabase Realtime WSS URL."))
            return
        }

        let task = session.webSocketTask(with: url)
        task.maximumMessageSize = 4 * 1024 * 1024
        self.webSocketTask = task
        task.resume()
        eventContinuation.yield(.connected)

        receiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task)
        }

        let joinRef = nextRef()
        let joinFrame = PhoenixFrame.join(channelTopic: topic, presenceKey: presenceKey, ref: joinRef)
        Task { [weak self] in
            guard let self else { return }
            do {
                let text = try joinFrame.encodeToString()
                try await task.send(.string(text))
            } catch {
                await self.handleSocketFailure(error.localizedDescription)
            }
        }

        startHeartbeat(task: task)
    }

    private func startHeartbeat(task: URLSessionWebSocketTask) {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: ProtocolConstants.heartbeatIntervalSeconds * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                // A dead network doesn't fail sends for over a minute; a missing reply shows it sooner.
                guard await self.beginHeartbeat() else {
                    await self.handleSocketFailure("No response from relay")
                    return
                }
                let ref = await self.nextRef()
                if let text = try? PhoenixFrame.heartbeat(ref: ref).encodeToString() {
                    do {
                        try await task.send(.string(text))
                    } catch {
                        await self.handleSocketFailure(error.localizedDescription)
                        return
                    }
                }
            }
        }
    }

    /// Returns false if the previous heartbeat was never answered.
    private func beginHeartbeat() -> Bool {
        guard !isHeartbeatPending else { return false }
        isHeartbeatPending = true
        return true
    }

    private func receiveLoop(task: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                switch message {
                case .string(let text):
                    handleIncomingText(text)
                case .data(let data):
                    if let text = String(data: data, encoding: .utf8) {
                        handleIncomingText(text)
                    }
                @unknown default:
                    break
                }
            } catch {
                if !Task.isCancelled {
                    handleSocketFailure(error.localizedDescription)
                }
                return
            }
        }
    }

    private func handleIncomingText(_ text: String) {
        guard let frame = PhoenixFrame.decode(from: text) else { return }
        switch frame.event {
        case "phx_reply":
            if frame.topic == "phoenix" { isHeartbeatPending = false }
            if let status = frame.payload["status"] as? String {
                if frame.topic.hasPrefix("realtime:") && status == "ok" && !isJoined {
                    isJoined = true
                    reconnectAttempt = 0
                    eventContinuation.yield(.joined)
                } else if status == "error" {
                    let msg = String(describing: frame.payload["response"] ?? "join error")
                    if !frame.topic.hasPrefix("phoenix") {
                        eventContinuation.yield(.error("Realtime error: \(msg)"))
                    }
                }
            }
        case "broadcast":
            guard let eventName = frame.payload["event"] as? String,
                  let inner = frame.payload["payload"],
                  let data = try? JSONSerialization.data(withJSONObject: inner, options: []) else {
                return
            }
            eventContinuation.yield(.broadcast(event: eventName, payloadJSON: data))
        case "presence_state":
            presenceKeys = Set(frame.payload.keys)
            eventContinuation.yield(.presenceChanged(onlineKeys: presenceKeys))
        case "presence_diff":
            if let joins = frame.payload["joins"] as? [String: Any] {
                presenceKeys.formUnion(joins.keys)
            }
            if let leaves = frame.payload["leaves"] as? [String: Any] {
                presenceKeys.subtract(leaves.keys)
            }
            eventContinuation.yield(.presenceChanged(onlineKeys: presenceKeys))
        case "phx_close", "phx_error":
            handleSocketFailure("Channel \(frame.event)")
        default:
            break
        }
    }

    private func handleSocketFailure(_ reason: String) {
        guard shouldRun else { return }
        isJoined = false
        heartbeatTask?.cancel()
        receiveTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        eventContinuation.yield(.disconnected(reason))
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        reconnectTask?.cancel()
        let attempt = min(reconnectAttempt, 6)
        reconnectAttempt += 1
        let delaySeconds = min(30.0, pow(2.0, Double(attempt)) * 0.75)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySeconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            await self.openSocket()
        }
    }

    private func startPathMonitorIfNeeded() {
        guard pathMonitor == nil else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { [weak self] in
                await self?.onNetworkSatisfied()
            }
        }
        monitor.start(queue: pathQueue)
        self.pathMonitor = monitor
    }

    private func onNetworkSatisfied() {
        guard shouldRun, !isJoined, webSocketTask == nil else { return }
        reconnectTask?.cancel()
        reconnectAttempt = 0
        openSocket()
    }
}
