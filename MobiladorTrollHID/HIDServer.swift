// language: Swift, file: MobiladorTrollHID/HIDServer.swift, target: iOS 14.0+ (TrollStore)
import AVFoundation
import Darwin
import Foundation

final class HIDServer: ObservableObject {
    static let defaultPort: UInt16 = 27184

    @Published var isListening = false
    @Published var isConnected = false
    @Published var packetsReceived: UInt64 = 0
    @Published var keepAliveEnabled = true {
        didSet {
            if keepAliveEnabled {
                startBackgroundKeepAlive()
            } else {
                stopBackgroundKeepAlive()
            }
        }
    }
    @Published var statusText = "Đang khởi động máy chủ USB HID..."

    private let queue = DispatchQueue(label: "com.mobilador.trollhid.net", qos: .userInteractive)
    private var listenFd: Int32 = -1
    private var clientFd: Int32 = -1
    private var running = false

    private var audioEngine: AVAudioEngine?
    private var silentNode: AVAudioSourceNode?

    func start() {
        guard !running else { return }
        running = true
        if keepAliveEnabled {
            startBackgroundKeepAlive()
        }
        queue.async { [weak self] in
            self?.runAcceptLoop()
        }
    }

    func stop() {
        running = false
        if clientFd >= 0 {
            Darwin.shutdown(clientFd, SHUT_RDWR)
            Darwin.close(clientFd)
            clientFd = -1
        }
        if listenFd >= 0 {
            Darwin.close(listenFd)
            listenFd = -1
        }
        IOHIDBridge.shared().liftAllFingers()
        stopBackgroundKeepAlive()
        DispatchQueue.main.async {
            self.isListening = false
            self.isConnected = false
            self.statusText = "Đã dừng máy chủ HID"
        }
    }

    func sendTestTap() {
        queue.async {
            var c = MobiladorContactWire(finger_id: 0, touching: 1, hid_x: 32767, hid_y: 32767, reserved: 0)
            IOHIDBridge.shared().dispatchContacts(&c, count: 1, panicClear: false)
            usleep(40_000)
            c.touching = 0
            IOHIDBridge.shared().dispatchContacts(&c, count: 1, panicClear: false)
        }
    }

    private func startBackgroundKeepAlive() {
        guard audioEngine == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let fmt = AVAudioFormat(standardFormatWithSampleRate: 8000.0, channels: 1)!
            let node = AVAudioSourceNode(format: fmt) { _, _, frameCount, audioBufferList -> OSStatus in
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                for buf in abl {
                    if let ptr = buf.mData {
                        memset(ptr, 0, Int(buf.mDataByteSize))
                    }
                }
                _ = frameCount
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: fmt)
            engine.mainMixerNode.outputVolume = 0.0
            try engine.start()
            audioEngine = engine
            silentNode = node
        } catch {
            // Non-fatal; app still runs in foreground or with TrollStore backgrounding
        }
    }

    private func stopBackgroundKeepAlive() {
        audioEngine?.stop()
        audioEngine = nil
        silentNode = nil
    }

    private func runAcceptLoop() {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            DispatchQueue.main.async {
                self.statusText = "Lỗi tạo socket TCP"
            }
            return
        }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = Self.defaultPort.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_LOOPBACK.bigEndian)

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                Darwin.bind(fd, sptr, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            running = false
            DispatchQueue.main.async {
                self.statusText = "Không mở được cổng \(Self.defaultPort)"
            }
            return
        }

        listenFd = fd
        DispatchQueue.main.async {
            self.isListening = true
            self.statusText = "Sẵn sàng trên cổng USB \(Self.defaultPort) — Hãy cắm cáp vào PC"
        }

        while running {
            var caddr = sockaddr_in()
            var clen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &caddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sptr in
                    Darwin.accept(fd, sptr, &clen)
                }
            }
            if cfd < 0 {
                if !running { break }
                usleep(50_000)
                continue
            }

            var nodelay: Int32 = 1
            setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &nodelay, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &nodelay, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(cfd, SOL_SOCKET, SO_KEEPALIVE, &nodelay, socklen_t(MemoryLayout<Int32>.size))
            clientFd = cfd

            DispatchQueue.main.async {
                self.isConnected = true
                self.statusText = "ĐÃ KẾT NỐI PC (USB HID < 0.5ms) — Vào game chơi ngay!"
            }

            handleClient(cfd)

            Darwin.close(cfd)
            if clientFd == cfd { clientFd = -1 }
            IOHIDBridge.shared().liftAllFingers()

            DispatchQueue.main.async {
                self.isConnected = false
                self.statusText = "Chờ PC kết nối lại trên cổng \(Self.defaultPort)..."
            }
        }
    }

    private func readExact(_ fd: Int32, into buf: UnsafeMutableRawPointer, count: Int) -> Bool {
        var got = 0
        while got < count {
            let n = Darwin.recv(fd, buf.advanced(by: got), count - got, 0)
            if n <= 0 {
                return false
            }
            got += n
        }
        return true
    }

    private func handleClient(_ fd: Int32) {
        var hdr = [UInt8](repeating: 0, count: 8)
        var contacts = [MobiladorContactWire](
            repeating: MobiladorContactWire(finger_id: 0, touching: 0, hid_x: 0, hid_y: 0, reserved: 0),
            count: 10
        )
        var localPkts: UInt64 = 0
        var lastUiUpdate = DispatchTime.now().uptimeNanoseconds

        while running {
            let okHdr = hdr.withUnsafeMutableBytes { ptr in
                readExact(fd, into: ptr.baseAddress!, count: 8)
            }
            if !okHdr { break }

            // Magic "MHID"
            if hdr[0] != 0x4D || hdr[1] != 0x48 || hdr[2] != 0x49 || hdr[3] != 0x44 {
                break
            }
            let count = hdr[4]
            let flags = hdr[5]
            let clampedCount = min(count, 10)
            let bodyBytes = Int(count) * MemoryLayout<MobiladorContactWire>.size

            if count > 10 {
                // Drain oversized unexpected frame safely
                var junk = [UInt8](repeating: 0, count: bodyBytes)
                let okJunk = junk.withUnsafeMutableBytes { ptr in
                    readExact(fd, into: ptr.baseAddress!, count: bodyBytes)
                }
                if !okJunk { break }
                continue
            }

            if clampedCount > 0 {
                let okBody = contacts.withUnsafeMutableBytes { ptr in
                    readExact(fd, into: ptr.baseAddress!, count: bodyBytes)
                }
                if !okBody { break }
            }

            let panicClear = (flags & 0x01) != 0
            contacts.withUnsafeBufferPointer { ptr in
                IOHIDBridge.shared().dispatchContacts(ptr.baseAddress, count: clampedCount, panicClear: panicClear)
            }

            localPkts &+= 1
            let nowNs = DispatchTime.now().uptimeNanoseconds
            if nowNs - lastUiUpdate >= 250_000_000 {
                lastUiUpdate = nowNs
                let snap = localPkts
                DispatchQueue.main.async {
                    self.packetsReceived = snap
                }
            }
        }
    }
}
