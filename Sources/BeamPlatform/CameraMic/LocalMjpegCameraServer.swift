import CoreImage
import CoreVideo
import Foundation
import Network
@preconcurrency import WebRTC

/// Zero-latency loopback MJPEG HTTP server (`http://127.0.0.1:47470/` & `/video`)
/// so OBS Studio (Browser Source or Media Source) can feed the phone camera directly
/// into OBS Virtual Camera for Zoom, Google Meet, FaceTime, and Chrome.
public final class LocalMjpegCameraServer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    public static let defaultPort: UInt16 = 47470
    private static let boundary = "beamlinkframe"

    private let serverQueue = DispatchQueue(label: "com.beamlink.mjpeg.server")
    private let encodeQueue = DispatchQueue(label: "com.beamlink.mjpeg.encode")
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    private let lock = NSLock()
    private var listener: NWListener?
    private var streamClients: [ObjectIdentifier: NWConnection] = [:]
    private var isEncoding = false
    private var lastFrameTime: TimeInterval = 0
    private var activePort: UInt16 = defaultPort

    public var feedURLString: String { "http://127.0.0.1:\(activePort)/" }
    public var mjpegURLString: String { "http://127.0.0.1:\(activePort)/video" }

    public override init() {
        super.init()
    }

    public func start() {
        lock.lock()
        if listener != nil {
            lock.unlock()
            return
        }
        lock.unlock()
        startListener(on: Self.defaultPort, allowFallback: true)
    }

    private func startListener(on port: UInt16, allowFallback: Bool) {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: port) ?? .any
        )
        params.allowLocalEndpointReuse = true

        guard let nwListener = try? NWListener(using: params) else {
            if allowFallback { startListener(on: 0, allowFallback: false) }
            return
        }

        nwListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if let boundPort = nwListener.port?.rawValue {
                    self.lock.lock()
                    self.activePort = boundPort
                    self.lock.unlock()
                }
            case .failed:
                if allowFallback {
                    nwListener.cancel()
                    self.startListener(on: 0, allowFallback: false)
                }
            default:
                break
            }
        }

        nwListener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }

        lock.lock()
        self.listener = nwListener
        lock.unlock()
        nwListener.start(queue: serverQueue)
    }

    public func stop() {
        lock.lock()
        let l = listener
        listener = nil
        let clients = Array(streamClients.values)
        streamClients.removeAll()
        lock.unlock()

        l?.cancel()
        for c in clients {
            c.cancel()
        }
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: serverQueue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, _, error in
            guard let self, error == nil, let data, let req = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let firstLine = req.split(separator: "\r\n").first.map(String.init) ?? ""
            let path = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"

            if path.hasPrefix("/video") {
                let header = "HTTP/1.1 200 OK\r\n" +
                    "Cache-Control: no-store, no-cache, must-revalidate\r\n" +
                    "Pragma: no-cache\r\n" +
                    "Connection: close\r\n" +
                    "Content-Type: multipart/x-mixed-replace; boundary=\(Self.boundary)\r\n\r\n"
                conn.send(content: header.data(using: .utf8), completion: .contentProcessed { [weak self] sendErr in
                    guard let self else { conn.cancel(); return }
                    if sendErr != nil {
                        conn.cancel()
                        return
                    }
                    let key = ObjectIdentifier(conn)
                    conn.stateUpdateHandler = { [weak self] st in
                        if case .failed = st { self?.removeClient(key) }
                        if case .cancelled = st { self?.removeClient(key) }
                    }
                    self.lock.lock()
                    self.streamClients[key] = conn
                    self.lock.unlock()
                })
            } else {
                let html = """
                <!doctype html>
                <html><head><meta charset="utf-8"><title>BeamLink Phone Camera</title>
                <style>
                html,body{margin:0;padding:0;width:100%;height:100%;background:#000;overflow:hidden;display:flex;align-items:center;justify-content:center;}
                img{width:100%;height:100%;object-fit:contain;}
                </style></head>
                <body><img src="/video" alt="BeamLink Camera"></body></html>
                """
                let bodyData = html.data(using: .utf8) ?? Data()
                let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
                var payload = header.data(using: .utf8) ?? Data()
                payload.append(bodyData)
                conn.send(content: payload, completion: .contentProcessed { _ in
                    conn.cancel()
                })
            }
        }
    }

    private func removeClient(_ key: ObjectIdentifier) {
        lock.lock()
        let c = streamClients.removeValue(forKey: key)
        lock.unlock()
        c?.cancel()
    }

    // MARK: - RTCVideoRenderer

    public func setSize(_ size: CGSize) {}

    public func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }

        lock.lock()
        let hasClients = !streamClients.isEmpty
        let now = Date().timeIntervalSinceReferenceDate
        let busy = isEncoding
        if !hasClients || busy || (now - lastFrameTime) < 0.030 {
            lock.unlock()
            return
        }
        isEncoding = true
        lastFrameTime = now
        lock.unlock()

        let rotation = frame.rotation
        let buffer = frame.buffer

        encodeQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.isEncoding = false
                self.lock.unlock()
            }
            guard let jpeg = self.encodeJpeg(from: buffer, rotation: rotation) else { return }
            self.broadcastFrame(jpeg)
        }
    }

    private func encodeJpeg(from buffer: RTCVideoFrameBuffer, rotation: RTCVideoRotation) -> Data? {
        var ciImage: CIImage?
        if let cvBuf = buffer as? RTCCVPixelBuffer {
            ciImage = CIImage(cvPixelBuffer: cvBuf.pixelBuffer)
        } else {
            let i420 = buffer.toI420()
            let w = Int(i420.width)
            let h = Int(i420.height)
            guard w > 0, h > 0 else { return nil }
            var pixelBuffer: CVPixelBuffer?
            let attrs: [String: Any] = [
                kCVPixelBufferCGImageCompatibilityKey as String: true,
                kCVPixelBufferCGBitmapContextCompatibilityKey as String: true
            ]
            guard CVPixelBufferCreate(
                kCFAllocatorDefault,
                w,
                h,
                kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                attrs as CFDictionary,
                &pixelBuffer
            ) == kCVReturnSuccess, let pb = pixelBuffer else {
                return nil
            }
            CVPixelBufferLockBaseAddress(pb, [])
            if let yDst = CVPixelBufferGetBaseAddressOfPlane(pb, 0)?.assumingMemoryBound(to: UInt8.self) {
                let yStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 0)
                let srcY = i420.dataY
                let srcYStride = Int(i420.strideY)
                for row in 0..<h {
                    memcpy(yDst.advanced(by: row * yStride), srcY.advanced(by: row * srcYStride), w)
                }
            }
            if let uvDst = CVPixelBufferGetBaseAddressOfPlane(pb, 1)?.assumingMemoryBound(to: UInt8.self) {
                let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pb, 1)
                let cw = (w + 1) / 2
                let ch = (h + 1) / 2
                let srcU = i420.dataU
                let srcV = i420.dataV
                let srcUStride = Int(i420.strideU)
                let srcVStride = Int(i420.strideV)
                for row in 0..<ch {
                    let dstRow = uvDst.advanced(by: row * uvStride)
                    let uRow = srcU.advanced(by: row * srcUStride)
                    let vRow = srcV.advanced(by: row * srcVStride)
                    for col in 0..<cw {
                        dstRow[col * 2] = uRow[col]
                        dstRow[col * 2 + 1] = vRow[col]
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            ciImage = CIImage(cvPixelBuffer: pb)
        }

        guard var img = ciImage else { return nil }
        switch rotation {
        case ._90: img = img.oriented(.right)
        case ._180: img = img.oriented(.down)
        case ._270: img = img.oriented(.left)
        default: break
        }
        return ciContext.jpegRepresentation(
            of: img,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.78]
        )
    }

    private func broadcastFrame(_ jpeg: Data) {
        lock.lock()
        let clients = Array(streamClients)
        lock.unlock()
        guard !clients.isEmpty else { return }

        let header = "--\(Self.boundary)\r\nContent-Type: image/jpeg\r\nContent-Length: \(jpeg.count)\r\n\r\n"
        var packet = header.data(using: .utf8) ?? Data()
        packet.append(jpeg)
        packet.append(contentsOf: [0x0D, 0x0A])

        for (key, conn) in clients {
            conn.send(content: packet, completion: .contentProcessed { [weak self] err in
                if err != nil {
                    self?.removeClient(key)
                }
            })
        }
    }
}

