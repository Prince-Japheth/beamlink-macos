import Foundation

/// Reorders WebRTC video SDP codecs to prefer hardware H.264 and injects explicit
/// bandwidth hints so local/LAN screen shares start crisp instead of at ~300 kbps.
public enum SdpVideoTuning {
    private static let nonVideoPayloadCodecs: Set<String> = ["rtx", "red", "ulpfec", "flexfec-03"]

    public static func tune(
        _ sdp: String,
        preferH264: Bool = true,
        minBitrateKbps: Int = 2500,
        startBitrateKbps: Int = 6000,
        maxBitrateKbps: Int = 14000
    ) -> String {
        guard !sdp.isEmpty else { return sdp }
        let normalized = sdp.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let hadTrailingNewline = normalized.hasSuffix("\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if hadTrailingNewline, lines.last == "" {
            lines.removeLast()
        }

        // Locate m=video section boundaries
        guard let videoStart = lines.firstIndex(where: { $0.hasPrefix("m=video ") }) else {
            return sdp
        }
        let videoEnd = lines[(videoStart + 1)...].firstIndex(where: { $0.hasPrefix("m=") }) ?? lines.count

        var section = Array(lines[videoStart..<videoEnd])

        // 1. Parse payload types from a=rtpmap:<pt> <codec>/...
        var codecByPt: [String: String] = [:]
        var rtpmapIndexByPt: [String: Int] = [:]
        var h264Pts: [String] = []
        var aptByRtxPt: [String: String] = [:]

        for (idx, line) in section.enumerated() {
            if line.hasPrefix("a=rtpmap:") {
                let body = line.dropFirst("a=rtpmap:".count)
                let parts = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                if parts.count == 2 {
                    let pt = String(parts[0])
                    let codec = String(parts[1].split(separator: "/").first ?? "")
                    let lower = codec.lowercased()
                    codecByPt[pt] = lower
                    rtpmapIndexByPt[pt] = idx
                    if lower == "h264" {
                        h264Pts.append(pt)
                    }
                }
            } else if line.hasPrefix("a=fmtp:") {
                let body = line.dropFirst("a=fmtp:".count)
                let parts = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
                if parts.count == 2 {
                    let pt = String(parts[0])
                    let params = String(parts[1])
                    if let apt = extractParam(named: "apt", from: params) {
                        aptByRtxPt[pt] = apt
                    }
                }
            }
        }

        // 2. Reorder m=video payload types to prefer H.264 (+ paired RTX PTs)
        if preferH264, !h264Pts.isEmpty {
            let mParts = section[0].split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            if mParts.count > 3 {
                let header = mParts[0..<3]
                let allPts = Array(mParts[3...])
                let h264Set = Set(h264Pts)

                var preferred: [String] = []
                var preferredSet = Set<String>()
                for hpt in h264Pts where allPts.contains(hpt) {
                    if preferredSet.insert(hpt).inserted {
                        preferred.append(hpt)
                    }
                    for (rtxPt, apt) in aptByRtxPt where apt == hpt && allPts.contains(rtxPt) {
                        if preferredSet.insert(rtxPt).inserted {
                            preferred.append(rtxPt)
                        }
                    }
                }
                // Keep any other H264 RTX just in case order differed
                for pt in allPts where h264Set.contains(aptByRtxPt[pt] ?? "") && !preferredSet.contains(pt) {
                    preferredSet.insert(pt)
                    preferred.append(pt)
                }
                let rest = allPts.filter { !preferredSet.contains($0) }
                section[0] = (Array(header) + preferred + rest).joined(separator: " ")
            }
        }

        // 3. Remove existing b=AS: / b=TIAS: lines inside video section and insert b=AS:<max>
        section.removeAll { $0.hasPrefix("b=AS:") || $0.hasPrefix("b=TIAS:") }
        let insertAt: Int
        if let cIndex = section.firstIndex(where: { $0.hasPrefix("c=") }) {
            insertAt = cIndex + 1
        } else {
            insertAt = 1
        }
        section.insert("b=AS:\(maxBitrateKbps)", at: min(insertAt, section.count))

        // 4. Inject/update x-google-*-bitrate on video codec a=fmtp lines
        let bitrateParams = "x-google-min-bitrate=\(minBitrateKbps);x-google-start-bitrate=\(startBitrateKbps);x-google-max-bitrate=\(maxBitrateKbps)"
        let targetPts = codecByPt.compactMap { pt, codec -> String? in
            nonVideoPayloadCodecs.contains(codec) ? nil : pt
        }
        let targetSet = Set(targetPts)
        var fmtpHandled = Set<String>()

        for idx in section.indices where section[idx].hasPrefix("a=fmtp:") {
            let body = section[idx].dropFirst("a=fmtp:".count)
            let parts = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2 else { continue }
            let pt = String(parts[0])
            guard targetSet.contains(pt) else { continue }
            let cleaned = stripGoogleBitrateParams(String(parts[1]))
            section[idx] = cleaned.isEmpty
                ? "a=fmtp:\(pt) \(bitrateParams)"
                : "a=fmtp:\(pt) \(cleaned);\(bitrateParams)"
            fmtpHandled.insert(pt)
        }

        // Create missing a=fmtp lines directly after matching a=rtpmap lines (walk in reverse to keep indices valid)
        let missingPts = targetPts.filter { !fmtpHandled.contains($0) }
        if !missingPts.isEmpty {
            let missingSet = Set(missingPts)
            var idx = section.count - 1
            while idx >= 0 {
                let line = section[idx]
                if line.hasPrefix("a=rtpmap:") {
                    let body = line.dropFirst("a=rtpmap:".count)
                    if let pt = body.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init),
                       missingSet.contains(pt) {
                        section.insert("a=fmtp:\(pt) \(bitrateParams)", at: idx + 1)
                    }
                }
                idx -= 1
            }
        }

        lines.replaceSubrange(videoStart..<videoEnd, with: section)
        let result = lines.joined(separator: "\r\n")
        return hadTrailingNewline ? result + "\r\n" : result
    }

    private static func extractParam(named name: String, from params: String) -> String? {
        for token in params.split(separator: ";") {
            let trimmed = token.trimmingCharacters(in: .whitespaces)
            let kv = trimmed.split(separator: "=", maxSplits: 1)
            if kv.count == 2 && kv[0].trimmingCharacters(in: .whitespaces).lowercased() == name {
                return kv[1].trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    private static func stripGoogleBitrateParams(_ params: String) -> String {
        let filtered = params.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { token in
                guard !token.isEmpty else { return false }
                let lower = token.lowercased()
                return !lower.hasPrefix("x-google-min-bitrate=")
                    && !lower.hasPrefix("x-google-start-bitrate=")
                    && !lower.hasPrefix("x-google-max-bitrate=")
            }
        return filtered.joined(separator: ";")
    }
}

