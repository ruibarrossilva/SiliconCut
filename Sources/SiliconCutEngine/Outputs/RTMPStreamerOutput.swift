import Foundation
import Network
import CoreMedia
import os
import SiliconCutCore

/// Native Apple Network.framework RTMP 1.0 Publisher + FLV/H.264 packetizer.
/// Connects directly to YouTube Live, Twitch, or custom RTMP ingest servers using VideoToolbox H.264 output.
public final class RTMPStreamerOutput: @unchecked Sendable {
    public enum StreamState: String, Sendable {
        case disconnected
        case connecting
        case handshaking
        case publishing
        case failed
    }

    private let queue = DispatchQueue(label: "com.siliconcut.rtmp", qos: .userInitiated)
    private var connection: NWConnection?
    private var target: StreamTarget?
    private var startDate: Date?
    private var sentSequenceHeader = false
    private var bytesSentInWindow: Int = 0
    private var lastBitrateTick = CFAbsoluteTimeGetCurrent()
    private var measuredBitrateKbps: Double = 0
    private var basePTS: CMTime?

    public private(set) var state: StreamState = .disconnected
    public var onStateChanged: ((StreamState, String?) -> Void)?

    public init() {}

    public func start(target: StreamTarget) {
        stop()
        guard let parsed = Self.parseRTMPURL(target.rtmpURL) else {
            state = .failed
            onStateChanged?(.failed, "URL RTMP inválida: \(target.rtmpURL)")
            return
        }

        self.target = target
        self.sentSequenceHeader = false
        self.basePTS = nil
        self.state = .connecting
        onStateChanged?(.connecting, "Conectando a \(parsed.host):\(parsed.port)...")

        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(parsed.host),
            port: NWEndpoint.Port(integerLiteral: UInt16(parsed.port))
        )
        let params: NWParameters = parsed.isTLS ? .tls : .tcp
        let conn = NWConnection(to: endpoint, using: params)
        self.connection = conn

        conn.stateUpdateHandler = { [weak self] nwState in
            guard let self else { return }
            switch nwState {
            case .ready:
                self.performRTMPHandshake(appName: parsed.app, streamKey: target.streamKey)
            case .failed(let error):
                self.state = .failed
                self.onStateChanged?(.failed, error.localizedDescription)
            case .cancelled:
                self.state = .disconnected
                self.onStateChanged?(.disconnected, nil)
            default:
                break
            }
        }

        conn.start(queue: queue)
    }

    public func stop() {
        connection?.cancel()
        connection = nil
        state = .disconnected
        startDate = nil
        sentSequenceHeader = false
        basePTS = nil
        measuredBitrateKbps = 0
        onStateChanged?(.disconnected, nil)
    }

    /// Consumes encoded H.264 CMSampleBuffers from HardwareEncoder and streams them as RTMP/FLV video chunks.
    public func sendEncodedVideoSampleBuffer(_ sampleBuffer: CMSampleBuffer, isKeyframe: Bool) {
        guard state == .publishing, let conn = connection else { return }

        queue.async { [weak self] in
            guard let self, self.state == .publishing else { return }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            if self.basePTS == nil { self.basePTS = pts }
            let relSeconds = max(0.0, CMTimeGetSeconds(CMTimeSubtract(pts, self.basePTS ?? pts)))
            let timestampMs = UInt32(relSeconds * 1000.0)

            // 1. Send AVC Sequence Header (SPS/PPS) on first keyframe
            if !self.sentSequenceHeader, isKeyframe,
               let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
               let avcConfig = Self.extractAVCDecoderConfig(formatDesc: formatDesc) {
                var flvHeader = Data([0x17, 0x00, 0x00, 0x00, 0x00]) // Keyframe + AVC + Sequence Header
                flvHeader.append(avcConfig)
                let chunk = Self.wrapRTMPMessage(csid: 6, typeID: 9, streamID: 1, timestamp: 0, payload: flvHeader)
                self.transmit(data: chunk, over: conn)
                self.sentSequenceHeader = true
            }

            guard self.sentSequenceHeader else { return }

            // 2. Extract AVCC NAL payload from CMBlockBuffer
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
            var totalLength = 0
            var dataPointer: UnsafeMutablePointer<Int8>?
            guard CMBlockBufferGetDataPointer(
                blockBuffer,
                atOffset: 0,
                lengthAtOffsetOut: nil,
                totalLengthOut: &totalLength,
                dataPointerOut: &dataPointer
            ) == noErr, let ptr = dataPointer, totalLength > 0 else { return }

            let nalData = Data(bytes: ptr, count: totalLength)
            var flvTag = Data(capacity: 5 + totalLength)
            flvTag.append(isKeyframe ? 0x17 : 0x27) // 1=keyframe, 2=interframe; 7=AVC
            flvTag.append(0x01)                     // AVC NALU
            flvTag.append(contentsOf: [0x00, 0x00, 0x00]) // Composition time offset
            flvTag.append(nalData)

            let rtmpPacket = Self.wrapRTMPMessage(
                csid: 6,
                typeID: 9,
                streamID: 1,
                timestamp: timestampMs,
                payload: flvTag
            )
            self.transmit(data: rtmpPacket, over: conn)
        }
    }

    public func currentStats() -> (durationSeconds: Double, bitrateKbps: Double) {
        guard state == .publishing, let start = startDate else { return (0, 0) }
        return (Date().timeIntervalSince(start), measuredBitrateKbps)
    }

    // MARK: - RTMP 1.0 Handshake & AMF0 Control

    private func performRTMPHandshake(appName: String, streamKey: String) {
        guard let conn = connection else { return }
        state = .handshaking

        // C0 (version 3) + C1 (1536 bytes: 4-byte time + 4-byte zero + 1528 random)
        var c0c1 = Data(count: 1 + 1536)
        c0c1[0] = 0x03
        for i in 9..<c0c1.count {
            c0c1[i] = UInt8.random(in: 0...255)
        }

        conn.send(content: c0c1, completion: .contentProcessed { [weak self] error in
            guard let self, error == nil else {
                self?.state = .failed
                return
            }
            // Read S0 + S1 + S2 (3073 bytes)
            conn.receive(minimumIncompleteLength: 3073, maximumLength: 3073) { [weak self] data, _, _, err in
                guard let self, err == nil, let sData = data, sData.count >= 1537 else {
                    self?.state = .failed
                    self?.onStateChanged?(.failed, "Handshake RTMP falhou.")
                    return
                }
                // Echo S1 back as C2
                let c2 = sData.subdata(in: 1..<1537)
                conn.send(content: c2, completion: .contentProcessed { [weak self] sendErr in
                    guard let self, sendErr == nil else { return }
                    self.sendConnectAndPublish(appName: appName, streamKey: streamKey)
                })
            }
        })
    }

    private func sendConnectAndPublish(appName: String, streamKey: String) {
        guard let conn = connection else { return }
        let tcUrl = target?.rtmpURL ?? ""

        // Send Set Chunk Size (4096 bytes) for efficient HD video streaming
        var chunkSizePayload = Data([0x00, 0x00, 0x10, 0x00])
        let setChunkMsg = Self.wrapRTMPMessage(csid: 2, typeID: 1, streamID: 0, timestamp: 0, payload: chunkSizePayload)

        // AMF0 connect command
        var connectAMF = Data()
        connectAMF.append(Self.amf0String("connect"))
        connectAMF.append(Self.amf0Number(1.0))
        connectAMF.append(Self.amf0Object([
            ("app", appName),
            ("type", "nonprivate"),
            ("flashVer", "FMLE/3.0 (compatible; SiliconCut/1.0)"),
            ("tcUrl", tcUrl)
        ]))
        let connectMsg = Self.wrapRTMPMessage(csid: 3, typeID: 20, streamID: 0, timestamp: 0, payload: connectAMF)

        // AMF0 createStream
        var createStreamAMF = Data()
        createStreamAMF.append(Self.amf0String("createStream"))
        createStreamAMF.append(Self.amf0Number(2.0))
        createStreamAMF.append(0x05) // AMF0 null
        let createMsg = Self.wrapRTMPMessage(csid: 3, typeID: 20, streamID: 0, timestamp: 0, payload: createStreamAMF)

        // AMF0 publish
        var publishAMF = Data()
        publishAMF.append(Self.amf0String("publish"))
        publishAMF.append(Self.amf0Number(3.0))
        publishAMF.append(0x05)
        publishAMF.append(Self.amf0String(streamKey))
        publishAMF.append(Self.amf0String("live"))
        let publishMsg = Self.wrapRTMPMessage(csid: 8, typeID: 20, streamID: 1, timestamp: 0, payload: publishAMF)

        var handshakeBatch = Data()
        handshakeBatch.append(setChunkMsg)
        handshakeBatch.append(connectMsg)
        handshakeBatch.append(createMsg)
        handshakeBatch.append(publishMsg)

        chunkSizePayload.removeAll()
        conn.send(content: handshakeBatch, completion: .contentProcessed { [weak self] err in
            guard let self else { return }
            if let err {
                self.state = .failed
                self.onStateChanged?(.failed, err.localizedDescription)
            } else {
                self.state = .publishing
                self.startDate = Date()
                self.onStateChanged?(.publishing, "Transmitindo ao vivo para \(self.target?.name ?? "RTMP")")
            }
        })
    }

    private func transmit(data: Data, over conn: NWConnection) {
        bytesSentInWindow += data.count
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = now - lastBitrateTick
        if elapsed >= 1.0 {
            measuredBitrateKbps = (Double(bytesSentInWindow) * 8.0 / 1000.0) / elapsed
            bytesSentInWindow = 0
            lastBitrateTick = now
        }
        conn.send(content: data, completion: .idempotent)
    }

    // MARK: - Helpers (RTMP Chunk Framing, AMF0 & AVCDecoderConfigurationRecord)

    private static func wrapRTMPMessage(
        csid: UInt8,
        typeID: UInt8,
        streamID: UInt32,
        timestamp: UInt32,
        payload: Data,
        chunkSize: Int = 4096
    ) -> Data {
        var out = Data()
        let len = payload.count

        // Type 0 Basic Header + 11-byte Message Header
        out.append(csid & 0x3F)
        out.append(UInt8((timestamp >> 16) & 0xFF))
        out.append(UInt8((timestamp >> 8) & 0xFF))
        out.append(UInt8(timestamp & 0xFF))
        out.append(UInt8((len >> 16) & 0xFF))
        out.append(UInt8((len >> 8) & 0xFF))
        out.append(UInt8(len & 0xFF))
        out.append(typeID)
        // Little-endian stream ID
        out.append(UInt8(streamID & 0xFF))
        out.append(UInt8((streamID >> 8) & 0xFF))
        out.append(UInt8((streamID >> 16) & 0xFF))
        out.append(UInt8((streamID >> 24) & 0xFF))

        var offset = 0
        while offset < len {
            if offset > 0 {
                // Type 3 continuation chunk header
                out.append(0xC0 | (csid & 0x3F))
            }
            let end = min(len, offset + chunkSize)
            out.append(payload[offset..<end])
            offset = end
        }
        return out
    }

    private static func extractAVCDecoderConfig(formatDesc: CMFormatDescription) -> Data? {
        guard let extensions = CMFormatDescriptionGetExtensions(formatDesc) as? [String: Any],
              let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any],
              let avcC = atoms["avcC"] as? Data else {
            return nil
        }
        return avcC
    }

    private static func amf0String(_ value: String) -> Data {
        let utf8 = Data(value.utf8)
        var d = Data([0x02])
        let len = UInt16(utf8.count)
        d.append(UInt8((len >> 8) & 0xFF))
        d.append(UInt8(len & 0xFF))
        d.append(utf8)
        return d
    }

    private static func amf0Number(_ value: Double) -> Data {
        var bits = value.bitPattern.bigEndian
        var d = Data([0x00])
        withUnsafeBytes(of: &bits) { d.append(contentsOf: $0) }
        return d
    }

    private static func amf0Object(_ pairs: [(String, String)]) -> Data {
        var d = Data([0x03])
        for (k, v) in pairs {
            let kData = Data(k.utf8)
            let kLen = UInt16(kData.count)
            d.append(UInt8((kLen >> 8) & 0xFF))
            d.append(UInt8(kLen & 0xFF))
            d.append(kData)
            d.append(amf0String(v))
        }
        d.append(contentsOf: [0x00, 0x00, 0x09]) // Object end marker
        return d
    }

    private static func parseRTMPURL(_ raw: String) -> (host: String, port: Int, app: String, isTLS: Bool)? {
        guard let url = URL(string: raw), let host = url.host else { return nil }
        let isTLS = (url.scheme?.lowercased() == "rtmps")
        let port = url.port ?? (isTLS ? 443 : 1935)
        let app = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return (host, port, app.isEmpty ? "live" : app, isTLS)
    }
}
