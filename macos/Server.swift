import Foundation
import Darwin
import CryptoKit

/// Serves the encoded stream to one authenticated client at a time.
/// A client must prove it holds the pairing key before any video is sent,
/// and every record in both directions is sealed with AES-256-GCM (docs/PROTOCOL.md).
/// After the handshake the PC reports its monitors and the Mac may ask it to show
/// the picture on one of them.
final class StreamServer {
    private let bindHost: String
    private let port: UInt16
    private let pairingKey: SymmetricKey
    private var cipher: RecordCipher?
    private let onClientConnected: () -> Void
    private let onMonitors: (PCMonitorList?) -> Void
    private var clientGeneration: UInt64 = 0
    private var pendingHandshakes = 0
    private static let maxPendingHandshakes = 8
    private var listenFD: Int32 = -1
    private var clientFD: Int32 = -1
    private let stateLock = NSLock()
    private let sendQueue = DispatchQueue(label: "io.screenlend.send", qos: .userInteractive)
    private var acceptThread: Thread?
    private var running = false
    private static let socketSendBufferBytes: Int32 = 256 * 1024
    private static let maxPendingPackets = 3
    private static let maxKernelUnsentBytes: Int32 = 128 * 1024
    private static let drainKernelUnsentBytes: Int32 = 32 * 1024
    private static let sustainedCongestionFrames = 3
    private static let keyFrameGraceSec: CFAbsoluteTime = 0.15
    private static let keyFrameRequestCooldownSec: CFAbsoluteTime = 0.25

    private var pendingPackets = 0
    private var congestedStreak = 0
    private var waitingForKeyFrame = false
    private var needKeyFrameOnDrain = false
    private var lastKeyFrameSentTime: CFAbsoluteTime = 0
    private var lastKeyFrameRequestTime: CFAbsoluteTime = 0
    private(set) var bytesSentTotal: UInt64 = 0
    private(set) var framesSentTotal: UInt64 = 0
    private(set) var droppedFramesTotal: UInt64 = 0

    /// onClientConnected: a key frame is wanted (new viewer, or the viewer restarted its player).
    /// onMonitors: the viewer's monitor list changed; nil when the viewer is gone.
    init(bindHost: String = "0.0.0.0", port: UInt16, pairingKey: SymmetricKey,
         onMonitors: @escaping (PCMonitorList?) -> Void = { _ in },
         onClientConnected: @escaping () -> Void) {
        self.bindHost = bindHost
        self.port = port
        self.pairingKey = pairingKey
        self.onMonitors = onMonitors
        self.onClientConnected = onClientConnected
    }

    func hasClient() -> Bool {
        stateLock.lock()
        let active = clientFD >= 0
        stateLock.unlock()
        return active
    }

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "StreamServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "socket() failed: \(errno)"])
        }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        if bindHost == "0.0.0.0" || bindHost.isEmpty {
            addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
        } else {
            var parsed = in_addr()
            guard inet_pton(AF_INET, bindHost, &parsed) == 1 else {
                close(fd)
                throw NSError(domain: "StreamServer", code: 22, userInfo: [NSLocalizedDescriptionKey: "Invalid bind IPv4 address: \(bindHost)"])
            }
            addr.sin_addr = parsed
        }

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            let e = errno
            close(fd)
            throw NSError(domain: "StreamServer", code: Int(e), userInfo: [NSLocalizedDescriptionKey: "bind(\(bindHost):\(port)) failed: \(e)"])
        }
        guard listen(fd, 4) == 0 else {
            let e = errno
            close(fd)
            throw NSError(domain: "StreamServer", code: Int(e), userInfo: [NSLocalizedDescriptionKey: "listen() failed: \(e)"])
        }

        listenFD = fd
        running = true
        let t = Thread { [weak self] in self?.acceptLoop() }
        t.name = "ScreenLend.Accept"
        acceptThread = t
        t.start()
    }

    private func acceptLoop() {
        while running {
            var caddr = sockaddr_in()
            var clen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &caddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(listenFD, $0, &clen)
                }
            }
            if cfd < 0 {
                if !running { break }
                usleep(50_000)
                continue
            }

            var one: Int32 = 1
            setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            var serviceType: Int32 = NET_SERVICE_TYPE_VI
            setsockopt(cfd, SOL_SOCKET, SO_NET_SERVICE_TYPE, &serviceType, socklen_t(MemoryLayout<Int32>.size))
            var sndBuf: Int32 = StreamServer.socketSendBufferBytes
            setsockopt(cfd, SOL_SOCKET, SO_SNDBUF, &sndBuf, socklen_t(MemoryLayout<Int32>.size))
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            var ipBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var ipAddr = caddr.sin_addr
            inet_ntop(AF_INET, &ipAddr, &ipBuf, socklen_t(INET_ADDRSTRLEN))
            let ipStr = String(cString: ipBuf)

            // The handshake and everything this peer sends later are handled on its own thread,
            // so a stalled or hostile connection cannot delay the next one.
            stateLock.lock()
            let tooMany = pendingHandshakes >= StreamServer.maxPendingHandshakes
            if !tooMany { pendingHandshakes += 1 }
            stateLock.unlock()
            if tooMany {
                Darwin.close(cfd)
                continue
            }
            let t = Thread { [weak self] in self?.serve(fd: cfd, peer: ipStr) }
            t.name = "ScreenLend.Client"
            t.start()
        }
    }

    private func serve(fd cfd: Int32, peer ipStr: String) {
        // Nothing is sent, and the current viewer is kept, until this peer proves it holds the pairing key.
        let keys = handshake(fd: cfd)
        stateLock.lock()
        pendingHandshakes -= 1
        guard let keys = keys, running else {
            stateLock.unlock()
            fputs("[server] rejected \(ipStr): pairing handshake failed\n", stderr)
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
            return
        }
        // The PC may stay silent for hours after its monitor list.
        var noTimeout = timeval(tv_sec: 0, tv_usec: 0)
        setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &noTimeout, socklen_t(MemoryLayout<timeval>.size))

        let oldFD = clientFD
        clientFD = cfd
        clientGeneration += 1
        let generation = clientGeneration
        cipher = RecordCipher(key: keys.send)
        waitingForKeyFrame = true
        needKeyFrameOnDrain = false
        pendingPackets = 0
        congestedStreak = 0
        lastKeyFrameSentTime = 0
        lastKeyFrameRequestTime = 0
        stateLock.unlock()

        if oldFD >= 0 {
            Darwin.shutdown(oldFD, SHUT_RDWR)
            Darwin.close(oldFD)
        }

        fputs("[server] client authenticated from \(ipStr)\n", stderr)
        onClientConnected()

        readControl(fd: cfd, cipher: RecordCipher(key: keys.receive))

        stateLock.lock()
        let stillCurrent = clientGeneration == generation
        if stillCurrent && clientFD == cfd {
            clientFD = -1
            waitingForKeyFrame = true
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
            fputs("[server] client disconnected\n", stderr)
        }
        stateLock.unlock()
        if stillCurrent { onMonitors(nil) }
    }

    /// Reads the PC's records until the connection ends or one fails authentication.
    private func readControl(fd: Int32, cipher: RecordCipher) {
        while true {
            guard let header = readFull(fd: fd, count: 4) else { return }
            let len = header.reduce(0) { ($0 << 8) | Int($1) }
            guard len >= 1, len <= Wire.maxPcRecord, let body = readFull(fd: fd, count: len + 16),
                  let record = cipher.open(header: header, body: body) else { return }
            if record.type == Wire.typeMonitors, let list = PCMonitorList.parse(record.payload) {
                fputs("[server] PC monitors: \(list.monitors.count), showing on \(list.current.map(String.init) ?? "none")\n", stderr)
                onMonitors(list)
                // The PC may have restarted its player on another monitor; it needs a key frame to start from.
                onClientConnected()
            }
        }
    }

    /// Asks the PC to show the picture on one of the monitors it reported.
    func sendShow(monitor index: Int) {
        guard index >= 0, index < 255 else { return }
        stateLock.lock()
        let targetFD = clientFD
        let targetCipher = cipher
        stateLock.unlock()
        guard targetFD >= 0 else { return }
        sendQueue.async { [weak self] in
            guard let self = self, let sealed = targetCipher?.seal(type: Wire.typeShow, Data([UInt8(index)])) else { return }
            _ = self.writeAll(fd: targetFD, data: sealed)
        }
    }

    private func readFull(fd: Int32, count: Int) -> Data? {
        var buf = [UInt8](repeating: 0, count: count)
        var got = 0
        while got < count {
            let n = buf.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress!.advanced(by: got), count - got, 0) }
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                return nil
            }
            got += n
        }
        return Data(buf)
    }

    /// Mutual proof of the pairing key. Returns the per-connection keys for each direction, or nil.
    private func handshake(fd: Int32) -> (send: SymmetricKey, receive: SymmetricKey)? {
        var tv = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        guard let hello = readFull(fd: fd, count: 36), hello.prefix(4) == Wire.magic else { return nil }
        let clientNonce = hello.subdata(in: 4..<36)
        let serverNonce = Wire.randomNonce()
        let proof = serverNonce + Wire.serverTag(key: pairingKey, clientNonce: clientNonce, serverNonce: serverNonce)
        guard writeAll(fd: fd, data: proof) else { return nil }

        guard let clientTag = readFull(fd: fd, count: 32),
              Wire.clientTagIsValid(clientTag, key: pairingKey, clientNonce: clientNonce, serverNonce: serverNonce) else { return nil }
        return (Wire.directionKey(Wire.macToPcLabel, key: pairingKey, clientNonce: clientNonce, serverNonce: serverNonce),
                Wire.directionKey(Wire.pcToMacLabel, key: pairingKey, clientNonce: clientNonce, serverNonce: serverNonce))
    }

    private func kernelUnsentBytes(fd: Int32) -> Int32 {
        var unsent: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        if getsockopt(fd, SOL_SOCKET, SO_NWRITE, &unsent, &len) == 0 {
            return unsent
        }
        return 0
    }

    func sendFrame(_ data: Data, isKeyFrame: Bool, requestKeyFrame: @escaping () -> Void) {
        stateLock.lock()
        guard clientFD >= 0 else {
            stateLock.unlock()
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let unsent = kernelUnsentBytes(fd: clientFD)
        let inKeyFrameGrace = (now - lastKeyFrameSentTime) < StreamServer.keyFrameGraceSec
        let kernelBackedUp = !inKeyFrameGrace && (unsent > StreamServer.maxKernelUnsentBytes)
        if kernelBackedUp {
            congestedStreak += 1
        } else {
            congestedStreak = 0
        }
        let congested = (pendingPackets >= StreamServer.maxPendingPackets) || (congestedStreak >= StreamServer.sustainedCongestionFrames)
        let drained = (pendingPackets == 0) && (unsent <= StreamServer.drainKernelUnsentBytes)

        if waitingForKeyFrame {
            if !isKeyFrame {
                let shouldReq = drained && (needKeyFrameOnDrain || (now - lastKeyFrameRequestTime) >= StreamServer.keyFrameRequestCooldownSec)
                if shouldReq {
                    needKeyFrameOnDrain = false
                    lastKeyFrameRequestTime = now
                }
                stateLock.unlock()
                if shouldReq { requestKeyFrame() }
                return
            }
            if pendingPackets >= StreamServer.maxPendingPackets {
                droppedFramesTotal += 1
                needKeyFrameOnDrain = true
                stateLock.unlock()
                return
            }
            waitingForKeyFrame = false
            needKeyFrameOnDrain = false
            congestedStreak = 0
            lastKeyFrameSentTime = now
        } else if congested {
            droppedFramesTotal += 1
            waitingForKeyFrame = true
            needKeyFrameOnDrain = true
            congestedStreak = 0
            stateLock.unlock()
            return
        } else if isKeyFrame {
            lastKeyFrameSentTime = now
        }
        pendingPackets += 1
        let targetFD = clientFD
        let targetCipher = cipher
        stateLock.unlock()

        // Sealed on the serial send queue so record counters match the order on the wire.
        sendQueue.async { [weak self] in
            guard let self = self else { return }
            var ok = false
            if let sealed = targetCipher?.seal(type: Wire.typeVideo, data) {
                ok = self.writeAll(fd: targetFD, data: sealed)
            }
            self.stateLock.lock()
            if self.pendingPackets > 0 { self.pendingPackets -= 1 }
            if ok {
                self.bytesSentTotal += UInt64(data.count)
                self.framesSentTotal += 1
            } else if self.clientFD == targetFD {
                self.clientFD = -1
                self.waitingForKeyFrame = true
                Darwin.shutdown(targetFD, SHUT_RDWR)
                Darwin.close(targetFD)
                fputs("[server] client disconnected\n", stderr)
            }
            self.stateLock.unlock()
        }
    }

    private func writeAll(fd: Int32, data: Data) -> Bool {
        return data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return true }
            var sent = 0
            let total = rawBuf.count
            while sent < total {
                let n = Darwin.send(fd, base.advanced(by: sent), total - sent, 0)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    return false
                }
                sent += n
            }
            return true
        }
    }

    func disconnectClient() {
        stateLock.lock()
        let cfd = clientFD
        clientFD = -1
        waitingForKeyFrame = true
        needKeyFrameOnDrain = false
        pendingPackets = 0
        congestedStreak = 0
        lastKeyFrameSentTime = 0
        lastKeyFrameRequestTime = 0
        stateLock.unlock()
        if cfd >= 0 {
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
            fputs("[server] client disconnected (parked)\n", stderr)
        }
    }

    func stop() {
        running = false
        if listenFD >= 0 {
            Darwin.shutdown(listenFD, SHUT_RDWR)
            Darwin.close(listenFD)
            listenFD = -1
        }
        stateLock.lock()
        let cfd = clientFD
        clientFD = -1
        stateLock.unlock()
        if cfd >= 0 {
            Darwin.shutdown(cfd, SHUT_RDWR)
            Darwin.close(cfd)
        }
    }
}
