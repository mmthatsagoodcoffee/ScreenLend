// Test harness for the Mac side of the wire protocol, without capture or encoding.
// Runs the real StreamServer and sends numbered frames with known contents.
//
//   swiftc -O macos/Crypto.swift macos/Server.swift tests/wire_test_server.swift -o /tmp/wire_test
//   /tmp/wire_test <pairing-code> <port> <frames>
//
// Pair it with tests/wire_test_client.py, which checks every record. The client reports two
// monitors; this side checks that list and answers with SHOW 1, which the client expects.
import Foundation

@main
enum WireTest {
    static func frame(_ index: Int, size: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: size)
        for i in 0..<size { bytes[i] = UInt8(truncatingIfNeeded: index &* 31 &+ i &* 7) }
        bytes[0] = UInt8((index >> 24) & 0xFF); bytes[1] = UInt8((index >> 16) & 0xFF)
        bytes[2] = UInt8((index >> 8) & 0xFF); bytes[3] = UInt8(index & 0xFF)
        return Data(bytes)
    }

    static func main() {
        let args = CommandLine.arguments
        guard args.count == 4, let code = Pairing.normalize(args[1]), let port = UInt16(args[2]), let frames = Int(args[3]) else {
            fputs("usage: wire_test <pairing-code> <port> <frames>\n", stderr)
            exit(2)
        }
        let connected = DispatchSemaphore(value: 0)
        let expected = PCMonitorList(current: 0, monitors: [
            PCMonitor(width: 2560, height: 1440, primary: true, name: "Display 1"),
            PCMonitor(width: 1920, height: 1080, primary: false, name: "Büro 2")
        ])
        let lock = NSLock()
        var monitorsOK = false
        var server: StreamServer!
        server = StreamServer(bindHost: "127.0.0.1", port: port, pairingKey: Pairing.key(fromCode: code), onMonitors: { list in
            guard let list = list else { return }
            lock.lock(); monitorsOK = (list == expected); lock.unlock()
            server.sendShow(monitor: 1)
        }) {
            connected.signal()
        }
        do { try server.start() } catch { fputs("start failed: \(error)\n", stderr); exit(1) }
        print("LISTENING"); fflush(stdout)
        guard connected.wait(timeout: .now() + 30) == .success else { fputs("no authenticated client\n", stderr); exit(1) }
        for i in 0..<frames {
            // Every frame is marked as a key frame so none is held back waiting for one.
            server.sendFrame(frame(i, size: 1000 + (i % 7) * 9000), isKeyFrame: true) {}
            usleep(15_000)
        }
        sleep(1)
        lock.lock(); let ok = monitorsOK; lock.unlock()
        print("SENT frames=\(server.framesSentTotal) dropped=\(server.droppedFramesTotal) monitors=\(ok ? "ok" : "MISSING OR WRONG")")
        server.stop()
        exit(ok ? 0 : 1)
    }
}
