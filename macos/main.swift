import Foundation
import CoreGraphics

struct Config {
    var width = 1920
    var height = 1080
    var fps = 60
    var bitrateMbps = 20
    var bindHost = "0.0.0.0"
    var port: UInt16 = 48100
    var hiDPI = false
    var displayName = "ScreenLend"
    var keyFile = Pairing.defaultPath
    var stateFile = "\(NSHomeDirectory())/.cache/screenlend/state"
    var monitorsFile = "\(NSHomeDirectory())/.cache/screenlend/monitors"
    var controlFile = "\(NSHomeDirectory())/.cache/screenlend/control"
    var mirror = false
    var serial: UInt32 = 1

    static func parse() -> Config {
        var c = Config()
        let args = CommandLine.arguments
        var i = 1
        while i < args.count {
            let a = args[i]
            func nextVal() -> String? {
                guard i + 1 < args.count else { return nil }
                i += 1
                return args[i]
            }
            switch a {
            case "--width":      if let v = nextVal(), let n = Int(v) { c.width = n }
            case "--height":     if let v = nextVal(), let n = Int(v) { c.height = n }
            case "--fps":        if let v = nextVal(), let n = Int(v) { c.fps = n }
            case "--bitrate":    if let v = nextVal(), let n = Int(v) { c.bitrateMbps = n }
            case "--bind":       if let v = nextVal() { c.bindHost = v }
            case "--port":       if let v = nextVal(), let n = UInt16(v) { c.port = n }
            case "--hidpi":      if let v = nextVal() { c.hiDPI = (v == "1" || v == "true") }
            case "--name":       if let v = nextVal() { c.displayName = v }
            case "--state-file": if let v = nextVal() { c.stateFile = v }
            case "--key-file":   if let v = nextVal() { c.keyFile = v }
            case "--mirror":     if let v = nextVal() { c.mirror = (v == "1" || v == "true") }
            case "--serial":     if let v = nextVal(), let n = UInt32(v), n >= 1 { c.serial = n }
            case "--monitors-file": if let v = nextVal() { c.monitorsFile = v }
            case "--control-file":  if let v = nextVal() { c.controlFile = v }
            case "--help", "-h":
                print("""
                ScreenLendSender: virtual display streamed as encrypted HEVC 4:4:4
                Usage: ScreenLendSender [options]
                  --width <px>       Logical width (default: 1920)
                  --height <px>      Logical height (default: 1080)
                  --fps <hz>         Target refresh rate (default: 60)
                  --bitrate <mbps>   Average bitrate in Mbps (default: 20)
                  --bind <ipv4>      Bind address (default: 0.0.0.0)
                  --port <port>      TCP port (default: 48100)
                  --hidpi <0|1>      Enable 2x HiDPI backing store (default: 0)
                  --name <string>    Virtual display name (default: "ScreenLend")
                  --mirror <0|1>     Mirror the Mac's main display instead of extending it (default: 0)
                  --serial <n>       Display number, 1 or 2; a second sender uses 2, with its own --port and --name
                  --monitors-file <path>  Where the connected PC's monitor list is written
                  --control-file <path>   Commands read on SIGHUP: "mirror=0|1" or "show=<PC monitor index>"
                  --key-file <path>  Pairing code file (default: ~/.config/screenlend/pairing.code,
                                     created on first run). Only a PC holding this code can connect.
                Signals:
                  SIGUSR1            Park virtual display (preserve windows, pause capture -> 0% CPU)
                  SIGUSR2            Unpark virtual display and resume capture
                  SIGHUP             Read and apply the control file
                  SIGTERM / SIGINT   Stop cleanly and remove virtual display
                """)
                exit(0)
            default: break
            }
            i += 1
        }
        return c
    }
}

final class AppRunner {
    let config: Config
    let vdisp: VirtualDisplayManager
    var encoder: HEVC444Encoder!
    var capture: DisplayCapture!
    var server: StreamServer!
    private var heartbeatTimer: DispatchSourceTimer?
    private var statsTimer: DispatchSourceTimer?
    private var lastBytes: UInt64 = 0
    private var lastFrames: UInt64 = 0
    private let captureTimeLock = NSLock()
    private var lastRealFrameTime: CFAbsoluteTime = 0
    private var isParked = false

    init(config: Config) {
        self.config = config
        self.vdisp = VirtualDisplayManager(
            width: config.width,
            height: config.height,
            refreshRate: Double(config.fps),
            hiDPI: config.hiDPI,
            name: config.displayName,
            serial: config.serial
        )
    }

    private func writeState(_ state: String) {
        let dir = (config.stateFile as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? state.write(toFile: config.stateFile, atomically: true, encoding: .utf8)
    }

    private func removeState() {
        try? FileManager.default.removeItem(atPath: config.stateFile)
    }

    /// The connected PC's monitors, for the menu bar app: "current=<index or ->", then one
    /// "width<TAB>height<TAB>primary 0|1<TAB>name" line per monitor.
    private func writeMonitors(_ list: PCMonitorList?) {
        guard let list = list else {
            try? FileManager.default.removeItem(atPath: config.monitorsFile)
            return
        }
        var out = "current=\(list.current.map(String.init) ?? "-")\n"
        for m in list.monitors {
            let name = String(m.name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7F })
            out += "\(m.width)\t\(m.height)\t\(m.primary ? 1 : 0)\t\(name)\n"
        }
        try? out.write(toFile: config.monitorsFile, atomically: true, encoding: .utf8)
    }

    private func makeCapture() -> DisplayCapture {
        // While mirroring, the main display is the one that is composited; the virtual display only repeats it.
        let source = vdisp.isMirroring ? CGMainDisplayID() : vdisp.displayID
        return DisplayCapture(
            displayID: source,
            width: vdisp.pixelWidth,
            height: vdisp.pixelHeight,
            fps: config.fps
        ) { [weak self] pixelBuffer in
            guard let self = self, !self.isParked else { return }
            self.captureTimeLock.lock()
            self.lastRealFrameTime = CFAbsoluteTimeGetCurrent()
            self.captureTimeLock.unlock()
            guard self.server.hasClient() else { return }
            self.encoder.encode(pixelBuffer: pixelBuffer)
        }
    }

    func setMirror(_ on: Bool) {
        guard on != vdisp.isMirroring else { return }
        capture?.stop()
        vdisp.setMirroring(on)
        // Give WindowServer a moment to settle the new arrangement before capture attaches.
        usleep(500_000)
        if !on && isParked { vdisp.park() }
        capture = makeCapture()
        if !isParked {
            encoder?.requestKeyFrame()
            do { try capture.start() } catch {
                fputs("[main] capture restart error: \(error.localizedDescription)\n", stderr)
            }
        }
        print("MIRROR=\(vdisp.isMirroring ? 1 : 0)")
        fflush(stdout)
    }

    /// Commands from the menu bar app, one "key=value" per line.
    func applyControlFile() {
        guard let raw = try? String(contentsOfFile: config.controlFile, encoding: .utf8) else { return }
        try? FileManager.default.removeItem(atPath: config.controlFile)
        for line in raw.split(separator: "\n") {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count == 2 else { continue }
            switch parts[0] {
            case "mirror": setMirror(parts[1] == "1")
            case "show":
                if let n = Int(parts[1]) {
                    fputs("[main] asking the PC to show on monitor \(n)\n", stderr)
                    server?.sendShow(monitor: n)
                }
            default: break
            }
        }
    }

    func start() throws {
        let hasPerm = CGPreflightScreenCaptureAccess()
        print("SCREEN_CAPTURE_ACCESS=\(hasPerm ? 1 : 0)")
        fflush(stdout)

        try vdisp.start()
        print("DISPLAY_ID=\(vdisp.displayID)")
        print("MODE=\(vdisp.logicalWidth)x\(vdisp.logicalHeight) PIXELS=\(vdisp.pixelWidth)x\(vdisp.pixelHeight) FPS=\(config.fps) HIDPI=\(config.hiDPI ? 1 : 0)")
        fflush(stdout)

        // Allow WindowServer to register the new virtual display before capture attaches
        usleep(700_000)
        if config.mirror {
            vdisp.setMirroring(true)
            usleep(500_000)
        }
        print("MIRROR=\(vdisp.isMirroring ? 1 : 0)")
        writeMonitors(nil)

        let pairingCode = try Pairing.loadOrCreate(path: config.keyFile)
        print("PAIRING_FILE=\(config.keyFile)")
        fflush(stdout)

        server = StreamServer(bindHost: config.bindHost, port: config.port, pairingKey: Pairing.key(fromCode: pairingCode), onMonitors: { [weak self] list in
            self?.writeMonitors(list)
        }) { [weak self] in
            guard let self = self, !self.isParked else { return }
            self.encoder.requestKeyFrame()
            if let pb = self.capture.latestPixelBuffer() {
                self.encoder.encode(pixelBuffer: pb, forceKeyFrame: true)
                for delayMs in [30, 70] {
                    DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + .milliseconds(delayMs)) { [weak self] in
                        guard let self = self, !self.isParked, self.server.hasClient(), let pb2 = self.capture.latestPixelBuffer() else { return }
                        self.encoder.encode(pixelBuffer: pb2, forceKeyFrame: false)
                    }
                }
            }
        }

        encoder = HEVC444Encoder(
            width: vdisp.pixelWidth,
            height: vdisp.pixelHeight,
            fps: config.fps,
            bitrateMbps: config.bitrateMbps
        ) { [weak self] annexB, isKeyFrame in
            guard let self = self, !self.isParked else { return }
            self.server.sendFrame(annexB, isKeyFrame: isKeyFrame) {
                self.encoder.requestKeyFrame()
            }
        }
        try encoder.start()
        print("ENCODER=HEVC_Main444_AutoLevel HW=\(encoder.usingHardware ? 1 : 0) BITRATE_MBPS=\(config.bitrateMbps)")
        fflush(stdout)

        try server.start()
        print("LISTENING=\(config.bindHost):\(config.port)")
        fflush(stdout)

        capture = makeCapture()
        try capture.start()
        writeState("active")
        print("CAPTURE=CGDisplayStream(EventDrivenZeroCopy) READY=1")
        fflush(stdout)

        // Minimal idle keepalive (0.5 Hz only when active & screen static for >= 2s)
        let hb = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        hb.schedule(deadline: .now() + 2.0, repeating: 2.0)
        hb.setEventHandler { [weak self] in
            guard let self = self, !self.isParked, self.server.hasClient(), let pb = self.capture.latestPixelBuffer() else { return }
            self.captureTimeLock.lock()
            let idleSec = CFAbsoluteTimeGetCurrent() - self.lastRealFrameTime
            self.captureTimeLock.unlock()
            if idleSec >= 2.0 {
                self.encoder.encode(pixelBuffer: pb, forceKeyFrame: false)
            }
        }
        hb.resume()
        heartbeatTimer = hb

        let st = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        st.schedule(deadline: .now() + 5.0, repeating: 5.0)
        st.setEventHandler { [weak self] in
            guard let self = self else { return }
            let b = self.server.bytesSentTotal
            let f = self.server.framesSentTotal
            let d = self.server.droppedFramesTotal
            let mbps = Double(b - self.lastBytes) * 8.0 / 5_000_000.0
            let fps = Double(f - self.lastFrames) / 5.0
            self.lastBytes = b
            self.lastFrames = f
            if !self.isParked && self.server.hasClient() {
                fputs(String(format: "[stats] fps=%.1f mbps=%.2f dropped=%llu\n", fps, mbps, d), stderr)
            }
        }
        st.resume()
        statsTimer = st
    }

    func park() {
        guard !isParked else { return }
        isParked = true
        capture?.stop()
        server?.disconnectClient()
        vdisp.park()
        writeState("parked")
        fputs("[main] parked: virtual display preserved, capture paused (0% CPU)\n", stderr)
    }

    func unpark() {
        guard isParked else { return }
        vdisp.unpark()
        isParked = false
        encoder?.requestKeyFrame()
        do {
            try capture?.start()
        } catch {
            fputs("[main] capture restart error: \(error.localizedDescription)\n", stderr)
        }
        writeState("active")
        fputs("[main] unparked: virtual display restored, capture resumed\n", stderr)
    }

    func stop() {
        heartbeatTimer?.cancel()
        statsTimer?.cancel()
        capture?.stop()
        server?.stop()
        encoder?.stop()
        vdisp.stop()
        removeState()
        writeMonitors(nil)
    }
}

let cfg = Config.parse()
// Prevent macOS App Nap / efficiency-core throttling for real-time display streaming
let activityToken = ProcessInfo.processInfo.beginActivity(
    options: [.userInitiated, .latencyCritical],
    reason: "ScreenLend real-time virtual display streaming"
)
_ = activityToken
let runner = AppRunner(config: cfg)

signal(SIGPIPE, SIG_IGN)

let sigUsr1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
signal(SIGUSR1, SIG_IGN)
sigUsr1.setEventHandler { runner.park() }
sigUsr1.resume()

let sigUsr2 = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
signal(SIGUSR2, SIG_IGN)
sigUsr2.setEventHandler { runner.unpark() }
sigUsr2.resume()

let sigHup = DispatchSource.makeSignalSource(signal: SIGHUP, queue: .main)
signal(SIGHUP, SIG_IGN)
sigHup.setEventHandler { runner.applyControlFile() }
sigHup.resume()

let sigTerm = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
signal(SIGTERM, SIG_IGN)
sigTerm.setEventHandler {
    fputs("[main] SIGTERM received, shutting down...\n", stderr)
    runner.stop()
    exit(0)
}
sigTerm.resume()

let sigInt = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
signal(SIGINT, SIG_IGN)
sigInt.setEventHandler {
    fputs("[main] SIGINT received, shutting down...\n", stderr)
    runner.stop()
    exit(0)
}
sigInt.resume()

do {
    try runner.start()
} catch {
    fputs("FATAL: \(error.localizedDescription)\n", stderr)
    runner.stop()
    exit(1)
}

dispatchMain()
