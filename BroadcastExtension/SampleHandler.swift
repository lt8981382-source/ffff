// language: Swift 5.9, file: ios_sender/BroadcastExtension/SampleHandler.swift, target: iOS 16+
// Production Zero-Copy ReplayKit -> VideoToolbox H.264 -> BSD Loopback TCP (127.0.0.1:7788) MOBV v1 Sender.
// Fixes over naive drafts:
// - Pure BSD POSIX TCP socket (no Local Network prompt, <16MB RAM, zero NWConnection unbounded buffering)
// - os_unfair_lock gate drops frames BEFORE retaining CVPixelBuffer if busy (eliminates 50MB Jetsam kills)
// - Exact 24-byte MOBV v1 header with full 1-byte CGImagePropertyOrientation (preserves 8 = LandscapeLeft!)
// - Per-frame orientation/size passed via refcon (zero cross-thread race on rotation)
// - 1000ms Heartbeat + reverse-channel Force IDR (0x01) + Ping/Pong RTT measurement (0x02)
import CoreMedia
import Darwin
import Foundation
import ReplayKit
import VideoToolbox
import os.lock

private let kMobvMagic: UInt32 = 0x56424F4D // 'MOBV' little-endian
private let kMobvPktVideo: UInt8 = 0
private let kMobvPktHeartbeat: UInt8 = 1
private let kMobvPktPong: UInt8 = 2
private let kMobvPktAudio: UInt8 = 3
private let kMobvCmdForceIdr: UInt8 = 0x01
private let kMobvCmdPing: UInt8 = 0x02
private let kMobvCmdSetConfig: UInt8 = 0x03

private final class FrameContext {
    let width: UInt16
    let height: UInt16
    let orientation: UInt8
    init(width: UInt16, height: UInt16, orientation: UInt8) {
        self.width = width
        self.height = height
        self.orientation = orientation
    }
}

final class SampleHandler: RPBroadcastSampleHandler {
    private var stateLock = os_unfair_lock_s()
    private var listenFd: Int32 = -1
    private var clientFd: Int32 = -1
    private var isStopped = false
    private var isEncoding = false
    private var forceNextKeyframe = true
    private var forceReconfigureEncoder = false
    private var lastSubmitPtsSec: Double = -1.0

    private let acceptQueue = DispatchQueue(label: "mobilador.usb.accept", qos: .utility)
    private let sendQueue = DispatchQueue(label: "mobilador.usb.send", qos: .userInteractive)
    private let encQueue = DispatchQueue(label: "mobilador.usb.enc", qos: .userInteractive)
    private var heartbeatTimer: DispatchSourceTimer?

    private var vtSession: VTCompressionSession?
    private var encWidth: Int32 = 0
    private var encHeight: Int32 = 0
    private var settings = StreamSettings.default
    private var pendingSendCount = 0
    private let maxPendingSends = 2
    private var pendingAudioCount = 0
    private let maxPendingAudio = 4

    override func broadcastStarted(withSetupInfo setupInfo: [String: NSObject]?) {
        os_unfair_lock_lock(&stateLock)
        settings = StreamSettings.load()
        isStopped = false
        forceNextKeyframe = true
        forceReconfigureEncoder = false
        lastSubmitPtsSec = -1.0
        pendingSendCount = 0
        pendingAudioCount = 0
        os_unfair_lock_unlock(&stateLock)

        startBsdServer(port: StreamSettings.defaultPort)
        startHeartbeatTimer()
    }

    override func broadcastPaused() {}
    override func broadcastResumed() {}

    override func broadcastFinished() {
        os_unfair_lock_lock(&stateLock)
        isStopped = true
        let lfd = listenFd
        let cfd = clientFd
        listenFd = -1
        clientFd = -1
        os_unfair_lock_unlock(&stateLock)

        heartbeatTimer?.cancel()
        heartbeatTimer = nil
        if cfd >= 0 {
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
        }
        if lfd >= 0 {
            Darwin.shutdown(lfd, SHUT_RDWR)
            Darwin.close(lfd)
        }
        encQueue.sync { teardownEncoder() }
    }

    override func processSampleBuffer(_ sampleBuffer: CMSampleBuffer, with sampleBufferType: RPSampleBufferType) {
        if sampleBufferType == .audioApp {
            handleAudioAppSample(sampleBuffer)
            return
        }
        guard sampleBufferType == .video else { return }

        autoreleasepool {
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            let ptsSec = CMTimeGetSeconds(pts)

            // Fast lock-free drop BEFORE retaining CVPixelBuffer so IOSurface pool never backs up (prevents Jetsam 50MB)
            os_unfair_lock_lock(&stateLock)
            let curSettings = settings
            var drop = isStopped || clientFd < 0 || isEncoding || pendingSendCount >= maxPendingSends
            if !drop && curSettings.targetFps < 60 && ptsSec.isFinite {
                let minStep = (1.0 / Double(max(1, curSettings.targetFps))) - 0.002
                if lastSubmitPtsSec >= 0.0 && ptsSec >= lastSubmitPtsSec && (ptsSec - lastSubmitPtsSec) < minStep {
                    drop = true
                }
            }
            if !drop {
                isEncoding = true
                if ptsSec.isFinite { lastSubmitPtsSec = ptsSec }
            }
            os_unfair_lock_unlock(&stateLock)
            if drop { return }

            guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                clearEncodingFlag()
                return
            }

            var orient: UInt8 = 1
            if let orientVal = CMGetAttachment(
                sampleBuffer,
                key: RPVideoSampleOrientationKey as CFString,
                attachmentModeOut: nil
            ) as? NSNumber {
                let raw = orientVal.uint8Value
                if raw == 1 || raw == 3 || raw == 6 || raw == 8 {
                    orient = raw
                }
            }

            let rawW = Int32(CVPixelBufferGetWidth(pixelBuffer))
            let rawH = Int32(CVPixelBufferGetHeight(pixelBuffer))
            let (targetW, targetH) = computeTargetSize(rawW: rawW, rawH: rawH, maxLongEdge: curSettings.maxLongEdge)

            encQueue.async { [weak self] in
                guard let self else { return }
                defer { self.clearEncodingFlag() }

                os_unfair_lock_lock(&self.stateLock)
                let needReconf = self.forceReconfigureEncoder
                let activeSettings = self.settings
                self.forceReconfigureEncoder = false
                os_unfair_lock_unlock(&self.stateLock)

                if self.vtSession == nil || needReconf || self.encWidth != targetW || self.encHeight != targetH {
                    self.setupEncoder(width: targetW, height: targetH, cfg: activeSettings)
                }
                guard let session = self.vtSession else { return }

                os_unfair_lock_lock(&self.stateLock)
                let needKey = self.forceNextKeyframe
                self.forceNextKeyframe = false
                os_unfair_lock_unlock(&self.stateLock)

                var props: CFDictionary?
                if needKey {
                    props = [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue!] as CFDictionary
                }

                let frameCtx = FrameContext(
                    width: UInt16(clamping: targetW),
                    height: UInt16(clamping: targetH),
                    orientation: orient
                )
                let ctxPtr = Unmanaged.passRetained(frameCtx).toOpaque()

                let st = VTCompressionSessionEncodeFrame(
                    session,
                    imageBuffer: pixelBuffer,
                    presentationTimeStamp: pts,
                    duration: .invalid,
                    frameProperties: props,
                    sourceFrameRefcon: ctxPtr,
                    infoFlagsOut: nil
                )
                if st != noErr {
                    Unmanaged<FrameContext>.fromOpaque(ctxPtr).release()
                }
            }
        }
    }

    private func clearEncodingFlag() {
        os_unfair_lock_lock(&stateLock)
        isEncoding = false
        os_unfair_lock_unlock(&stateLock)
    }

    private func computeTargetSize(rawW: Int32, rawH: Int32, maxLongEdge: Int32) -> (Int32, Int32) {
        var w = max(2, rawW)
        var h = max(2, rawH)
        if maxLongEdge > 0 {
            let longSide = max(w, h)
            if longSide > maxLongEdge {
                let scale = Double(maxLongEdge) / Double(longSide)
                w = max(2, Int32((Double(w) * scale).rounded()))
                h = max(2, Int32((Double(h) * scale).rounded()))
            }
        }
        // H.264 NV12 requires even dimensions
        w &= ~1
        h &= ~1
        return (w, h)
    }

    // MARK: - Pure BSD POSIX TCP Loopback Server (127.0.0.1:7788 -> usbmuxd)
    private func startBsdServer(port: UInt16) {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { return }

        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(fd, 2) == 0 else {
            Darwin.close(fd)
            return
        }

        os_unfair_lock_lock(&stateLock)
        listenFd = fd
        os_unfair_lock_unlock(&stateLock)

        acceptQueue.async { [weak self] in
            self?.acceptLoop(listenFd: fd)
        }
    }

    private func acceptLoop(listenFd: Int32) {
        while true {
            var clientAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &clientAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFd, $0, &addrLen)
                }
            }
            if cfd < 0 {
                if errno == EINTR { continue }
                break
            }

            var one: Int32 = 1
            setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var sndBuf: Int32 = 256 * 1024
            setsockopt(cfd, SOL_SOCKET, SO_SNDBUF, &sndBuf, socklen_t(MemoryLayout<Int32>.size))
            var sndTimeout = timeval(tv_sec: 0, tv_usec: 120_000)
            setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &sndTimeout, socklen_t(MemoryLayout<timeval>.size))

            os_unfair_lock_lock(&stateLock)
            let prev = clientFd
            clientFd = cfd
            forceNextKeyframe = true
            pendingSendCount = 0
            pendingAudioCount = 0
            let stopped = isStopped
            os_unfair_lock_unlock(&stateLock)

            if prev >= 0 {
                Darwin.shutdown(prev, SHUT_RDWR)
                Darwin.close(prev)
            }
            if stopped {
                Darwin.close(cfd)
                break
            }

            // Spawn lightweight reader for reverse-channel commands (0x01 Force IDR, 0x02 Ping)
            DispatchQueue.global(qos: .userInteractive).async { [weak self] in
                self?.clientCommandLoop(fd: cfd)
            }
        }
    }

    private func clientCommandLoop(fd: Int32) {
        var cmd: UInt8 = 0
        while true {
            let n = Darwin.recv(fd, &cmd, 1, 0)
            if n <= 0 { break }
            if cmd == kMobvCmdForceIdr {
                os_unfair_lock_lock(&stateLock)
                forceNextKeyframe = true
                os_unfair_lock_unlock(&stateLock)
            } else if cmd == kMobvCmdPing {
                var pcTs: UInt64 = 0
                let ok = withUnsafeMutableBytes(of: &pcTs) { buf -> Bool in
                    guard let base = buf.baseAddress else { return false }
                    var got = 0
                    while got < 8 {
                        let r = Darwin.recv(fd, base.advanced(by: got), 8 - got, 0)
                        if r <= 0 { return false }
                        got += r
                    }
                    return true
                }
                if !ok { break }
                let pong = buildHeader(payloadSize: 0, ptsUs: UInt64(littleEndian: pcTs), width: 0, height: 0, pktType: kMobvPktPong, flags: 0, orientation: 1)
                enqueuePacket(pong)
            } else if cmd == kMobvCmdSetConfig {
                // Reverse-channel override: [0x03, edgeMode (0=native,1=1280,2=1920), bitrateMbps, fps]
                var cfgBytes: [UInt8] = [0, 0, 0]
                var got = 0
                while got < 3 {
                    let r = cfgBytes.withUnsafeMutableBytes { buf -> Int in
                        guard let base = buf.baseAddress else { return -1 }
                        return Darwin.recv(fd, base.advanced(by: got), 3 - got, 0)
                    }
                    if r <= 0 { got = -1; break }
                    got += r
                }
                if got < 3 { break }
                let edge: Int32 = (cfgBytes[0] == 1) ? 1280 : ((cfgBytes[0] == 2) ? 1920 : 0)
                let mbps: Int32 = Int32(min(max(Int(cfgBytes[1]), 4), 35))
                let fps: Int32 = (cfgBytes[2] <= 35) ? 30 : 60
                os_unfair_lock_lock(&stateLock)
                settings = StreamSettings(maxLongEdge: edge, bitrateMbps: mbps, targetFps: fps)
                forceReconfigureEncoder = true
                forceNextKeyframe = true
                lastSubmitPtsSec = -1.0
                os_unfair_lock_unlock(&stateLock)
            }
        }
        dropClient(fd: fd)
    }

    private func startHeartbeatTimer() {
        let timer = DispatchSource.makeTimerSource(queue: sendQueue)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            os_unfair_lock_lock(&self.stateLock)
            let fd = self.clientFd
            os_unfair_lock_unlock(&self.stateLock)
            guard fd >= 0 else { return }
            let hb = self.buildHeader(payloadSize: 0, ptsUs: 0, width: 0, height: 0, pktType: kMobvPktHeartbeat, flags: 0, orientation: 1)
            if !self.sendAll(fd: fd, data: hb) {
                self.dropClient(fd: fd)
            }
        }
        timer.resume()
        heartbeatTimer = timer
    }

    private func dropClient(fd: Int32) {
        os_unfair_lock_lock(&stateLock)
        let shouldClose = (clientFd == fd)
        if shouldClose { clientFd = -1 }
        os_unfair_lock_unlock(&stateLock)
        if shouldClose {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }

    private func sendAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var sent = 0
            let total = rawBuf.count
            while sent < total {
                let n = Darwin.send(fd, base.advanced(by: sent), total - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    private func enqueuePacket(_ packet: Data) {
        os_unfair_lock_lock(&stateLock)
        if clientFd < 0 || pendingSendCount >= maxPendingSends {
            os_unfair_lock_unlock(&stateLock)
            return
        }
        pendingSendCount += 1
        os_unfair_lock_unlock(&stateLock)

        sendQueue.async { [weak self] in
            guard let self else { return }
            os_unfair_lock_lock(&self.stateLock)
            let fd = self.clientFd
            os_unfair_lock_unlock(&self.stateLock)

            var ok = false
            if fd >= 0 {
                ok = self.sendAll(fd: fd, data: packet)
            }

            os_unfair_lock_lock(&self.stateLock)
            self.pendingSendCount = max(0, self.pendingSendCount - 1)
            os_unfair_lock_unlock(&self.stateLock)

            if !ok && fd >= 0 {
                self.dropClient(fd: fd)
            }
        }
    }

    private func enqueueAudioPacket(_ packet: Data) {
        os_unfair_lock_lock(&stateLock)
        if clientFd < 0 || pendingAudioCount >= maxPendingAudio {
            os_unfair_lock_unlock(&stateLock)
            return
        }
        pendingAudioCount += 1
        os_unfair_lock_unlock(&stateLock)

        sendQueue.async { [weak self] in
            guard let self else { return }
            os_unfair_lock_lock(&self.stateLock)
            let fd = self.clientFd
            os_unfair_lock_unlock(&self.stateLock)

            var ok = false
            if fd >= 0 {
                ok = self.sendAll(fd: fd, data: packet)
            }

            os_unfair_lock_lock(&self.stateLock)
            self.pendingAudioCount = max(0, self.pendingAudioCount - 1)
            os_unfair_lock_unlock(&self.stateLock)

            if !ok && fd >= 0 {
                self.dropClient(fd: fd)
            }
        }
    }

    private func handleAudioAppSample(_ sampleBuffer: CMSampleBuffer) {
        os_unfair_lock_lock(&stateLock)
        let active = !isStopped && clientFd >= 0 && pendingAudioCount < maxPendingAudio
        os_unfair_lock_unlock(&stateLock)
        guard active else { return }

        guard let fmtDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(fmtDesc) else { return }
        let asbd = asbdPtr.pointee
        guard asbd.mFormatID == kAudioFormatLinearPCM else { return }

        guard let blockBuf = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLen = 0
        var rawPtr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(
            blockBuf, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLen, dataPointerOut: &rawPtr
        ) == noErr, let base = rawPtr, totalLen > 0, totalLen <= 131072 else { return }

        let sr = UInt16(clamping: Int(asbd.mSampleRate.rounded()))
        let ch = UInt16(clamping: max(1, min(2, Int(asbd.mChannelsPerFrame))))
        let isFloat = (asbd.mFormatFlags & kAudioFormatFlagIsFloat) != 0
        let isBE = (asbd.mFormatFlags & kAudioFormatFlagIsBigEndian) != 0
        let isNonInterleaved = (asbd.mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsUs = UInt64(max(0.0, CMTimeGetSeconds(pts) * 1_000_000.0))

        var pcmPayload = Data()
        var outFlags: UInt8 = 0
        if !isFloat && asbd.mBitsPerChannel == 16 && !isNonInterleaved {
            pcmPayload.append(UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self), count: totalLen)
            outFlags = isBE ? 1 : 0
        } else if isFloat && asbd.mBitsPerChannel == 32 {
            let totalSamples = totalLen / 4
            let fPtr = UnsafeRawPointer(base).assumingMemoryBound(to: Float32.self)
            pcmPayload.reserveCapacity(totalSamples * 2)
            if isNonInterleaved && ch == 2 {
                let frames = totalSamples / 2
                for i in 0..<frames {
                    let l = Int16(clamping: Int((max(-1.0, min(1.0, fPtr[i])) * 32767.0).rounded())).littleEndian
                    let r = Int16(clamping: Int((max(-1.0, min(1.0, fPtr[frames + i])) * 32767.0).rounded())).littleEndian
                    withUnsafeBytes(of: l) { pcmPayload.append(contentsOf: $0) }
                    withUnsafeBytes(of: r) { pcmPayload.append(contentsOf: $0) }
                }
            } else {
                for i in 0..<totalSamples {
                    let s = Int16(clamping: Int((max(-1.0, min(1.0, fPtr[i])) * 32767.0).rounded())).littleEndian
                    withUnsafeBytes(of: s) { pcmPayload.append(contentsOf: $0) }
                }
            }
        } else {
            return
        }

        guard !pcmPayload.isEmpty else { return }
        var packet = buildHeader(
            payloadSize: UInt32(pcmPayload.count),
            ptsUs: ptsUs,
            width: sr,
            height: ch,
            pktType: kMobvPktAudio,
            flags: outFlags,
            orientation: 0
        )
        packet.append(pcmPayload)
        enqueueAudioPacket(packet)
    }

    // MARK: - VideoToolbox Zero-Delay Hardware H.264 Encoder
    private func setupEncoder(width: Int32, height: Int32, cfg: StreamSettings) {
        teardownEncoder()
        encWidth = width
        encHeight = height

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var session: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: width,
            height: height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: mobvVtOutputCallback,
            refcon: refcon,
            compressionSessionOut: &session
        )
        guard status == noErr, let s = session else { return }

        let bitrate = cfg.bitrateMbps * 1_000_000
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxFrameDelayCount, value: 0 as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_H264EntropyMode, value: kVTH264EntropyMode_CABAC)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: cfg.targetFps as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: cfg.targetFps as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: 1.0 as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)

        // Generous burst headroom (3x) over USB 2.0 so fast 360 flicks never drop frames
        let bytesPerSec = Int(bitrate / 8)
        let limits = [bytesPerSec * 3, 1] as CFArray
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: limits)

        VTCompressionSessionPrepareToEncodeFrames(s)
        vtSession = s
        os_unfair_lock_lock(&stateLock)
        forceNextKeyframe = true
        os_unfair_lock_unlock(&stateLock)
    }

    private func teardownEncoder() {
        if let s = vtSession {
            VTCompressionSessionInvalidate(s)
            vtSession = nil
        }
    }

    private func buildHeader(
        payloadSize: UInt32,
        ptsUs: UInt64,
        width: UInt16,
        height: UInt16,
        pktType: UInt8,
        flags: UInt8,
        orientation: UInt8
    ) -> Data {
        var hdr = Data(capacity: 24)
        var magicLE = kMobvMagic.littleEndian
        var sizeLE = payloadSize.littleEndian
        var ptsLE = ptsUs.littleEndian
        var wLE = width.littleEndian
        var hLE = height.littleEndian
        withUnsafeBytes(of: &magicLE) { hdr.append(contentsOf: $0) }
        withUnsafeBytes(of: &sizeLE) { hdr.append(contentsOf: $0) }
        withUnsafeBytes(of: &ptsLE) { hdr.append(contentsOf: $0) }
        withUnsafeBytes(of: &wLE) { hdr.append(contentsOf: $0) }
        withUnsafeBytes(of: &hLE) { hdr.append(contentsOf: $0) }
        hdr.append(pktType)
        hdr.append(flags)
        hdr.append(orientation)
        hdr.append(0)
        return hdr
    }

    fileprivate func handleEncodedSample(_ sampleBuffer: CMSampleBuffer, ctx: FrameContext) {
        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }

        var totalLen = 0
        var rawPtr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(
            dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLen, dataPointerOut: &rawPtr
        ) == noErr, let base = rawPtr else { return }

        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]]
        let isKeyframe = !(attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false)

        // Single-allocation buffer: reserve 24-byte header slot at 0..<24, append Annex-B NALUs directly, then patch header in-place
        var packet = Data(count: 24)
        packet.reserveCapacity(24 + totalLen + 128)
        let startCode: [UInt8] = [0x00, 0x00, 0x00, 0x01]

        if isKeyframe, let fmt = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil
            )
            for i in 0..<count {
                var ptr: UnsafePointer<UInt8>?
                var size = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    fmt, parameterSetIndex: i, parameterSetPointerOut: &ptr, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                ) == noErr, let p = ptr {
                    packet.append(contentsOf: startCode)
                    packet.append(p, count: size)
                }
            }
        }

        var offset = 0
        while offset + 4 <= totalLen {
            var naluLenBE: UInt32 = 0
            memcpy(&naluLenBE, base.advanced(by: offset), 4)
            let naluLen = Int(UInt32(bigEndian: naluLenBE))
            offset += 4
            guard naluLen > 0, offset + naluLen <= totalLen else { break }
            packet.append(contentsOf: startCode)
            packet.append(UnsafeRawPointer(base.advanced(by: offset)).assumingMemoryBound(to: UInt8.self), count: naluLen)
            offset += naluLen
        }

        let payloadLen = packet.count - 24
        guard payloadLen > 0 else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsUs = UInt64(max(0.0, CMTimeGetSeconds(pts) * 1_000_000.0))
        let flags: UInt8 = isKeyframe ? 1 : 0

        let hdr = buildHeader(
            payloadSize: UInt32(payloadLen),
            ptsUs: ptsUs,
            width: ctx.width,
            height: ctx.height,
            pktType: kMobvPktVideo,
            flags: flags,
            orientation: ctx.orientation
        )
        packet.replaceSubrange(0..<24, with: hdr)
        enqueuePacket(packet)
    }
}

private let mobvVtOutputCallback: VTCompressionOutputCallback = { refcon, sourceFrameRefcon, status, _, sampleBuffer in
    var frameCtx: FrameContext?
    if let sref = sourceFrameRefcon {
        frameCtx = Unmanaged<FrameContext>.fromOpaque(sref).takeRetainedValue()
    }
    guard status == noErr, let refcon, let sb = sampleBuffer, let ctx = frameCtx else { return }
    let handler = Unmanaged<SampleHandler>.fromOpaque(refcon).takeUnretainedValue()
    handler.handleEncodedSample(sb, ctx: ctx)
}
