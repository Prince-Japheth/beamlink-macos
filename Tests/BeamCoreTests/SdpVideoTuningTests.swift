import BeamCore
import XCTest

final class SdpVideoTuningTests: XCTestCase {
    private let sampleSdp = [
        "v=0",
        "o=- 123 2 IN IP4 127.0.0.1",
        "s=-",
        "t=0 0",
        "m=audio 9 UDP/TLS/RTP/SAVPF 111",
        "c=IN IP4 0.0.0.0",
        "a=rtpmap:111 opus/48000/2",
        "a=fmtp:111 minptime=10;useinbandfec=1",
        "m=video 9 UDP/TLS/RTP/SAVPF 96 97 98 99 102 103",
        "c=IN IP4 0.0.0.0",
        "b=AS:1200",
        "a=rtpmap:96 VP8/90000",
        "a=rtpmap:97 rtx/90000",
        "a=fmtp:97 apt=96",
        "a=rtpmap:98 VP9/90000",
        "a=rtpmap:99 rtx/90000",
        "a=fmtp:99 apt=98",
        "a=rtpmap:102 H264/90000",
        "a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f",
        "a=rtpmap:103 rtx/90000",
        "a=fmtp:103 apt=102",
        "m=application 9 UDP/DTLS/SCTP webrtc-datachannel",
        "c=IN IP4 0.0.0.0"
    ].joined(separator: "\r\n") + "\r\n"

    func testPrefersH264AndPairedRtxAndInjectsBitrate() {
        let tuned = SdpVideoTuning.tune(
            sampleSdp,
            preferH264: true,
            minBitrateKbps: 3000,
            startBitrateKbps: 8000,
            maxBitrateKbps: 16000
        )

        XCTAssertTrue(tuned.contains("m=video 9 UDP/TLS/RTP/SAVPF 102 103 96 97 98 99\r\n"))
        XCTAssertTrue(tuned.contains("b=AS:16000\r\n"))
        XCTAssertFalse(tuned.contains("b=AS:1200\r\n"))
        XCTAssertTrue(
            tuned.contains("a=fmtp:102 level-asymmetry-allowed=1;packetization-mode=1;profile-level-id=42e01f;x-google-min-bitrate=3000;x-google-start-bitrate=8000;x-google-max-bitrate=16000\r\n")
        )
        XCTAssertTrue(
            tuned.contains("a=fmtp:96 x-google-min-bitrate=3000;x-google-start-bitrate=8000;x-google-max-bitrate=16000\r\n")
        )
        // RTX and audio must not get x-google-*-bitrate injected
        XCTAssertTrue(tuned.contains("a=fmtp:103 apt=102\r\n"))
        XCTAssertTrue(tuned.contains("a=fmtp:111 minptime=10;useinbandfec=1\r\n"))
        XCTAssertTrue(tuned.contains("m=application 9 UDP/DTLS/SCTP webrtc-datachannel"))
    }

    func testIdempotentOnRepeatedCalls() {
        let once = SdpVideoTuning.tune(sampleSdp, minBitrateKbps: 2500, startBitrateKbps: 6000, maxBitrateKbps: 14000)
        let twice = SdpVideoTuning.tune(once, minBitrateKbps: 2500, startBitrateKbps: 6000, maxBitrateKbps: 14000)
        XCTAssertEqual(once, twice)
        XCTAssertEqual(twice.components(separatedBy: "x-google-start-bitrate=").count - 1, 3)
        XCTAssertEqual(twice.components(separatedBy: "b=AS:").count - 1, 1)
    }

    func testHandlesNoVideoSectionAndPreservesContent() {
        let audioOnly = "v=0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\n"
        XCTAssertEqual(SdpVideoTuning.tune(audioOnly), audioOnly)
    }
}

