import Cocoa
import Carbon.HIToolbox

// ScreenLend menu bar app. Starts and stops the sender helper, shows the address and
// pairing code a PC needs, and toggles the display with Cmd+Opt+Shift+W.

enum BridgeState {
    case active   // virtual display on, a paired PC can show it
    case parked   // display kept (windows preserved) but moved aside and not streamed
    case off
}

final class MenuBarController: NSObject {
    private static let senderName = "ScreenLendSender"
    private let cacheDir = "\(NSHomeDirectory())/.cache/screenlend"
    private var statePath: String { "\(cacheDir)/state" }
    private var logPath: String { "\(cacheDir)/sender.log" }
    private var monitorsPath: String { "\(cacheDir)/monitors" }
    private var controlPath: String { "\(cacheDir)/control" }

    /// Files of the second display's sender carry a "2": state2, sender2.log, monitors2, control2.
    private func path(_ base: String, display: Int) -> String {
        "\(cacheDir)/\(base)\(display == 0 ? "" : "\(display + 1)")"
    }
    private static let secondPort = 48101

    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var toggleMenuItem: NSMenuItem!
    private var offMenuItem: NSMenuItem!
    private var addressMenuItem: NSMenuItem!
    private var codeMenuItem: NSMenuItem!
    private var resolutionItems: [NSMenuItem] = []
    private var extendItem: NSMenuItem!
    private var mirrorItem: NSMenuItem!
    private var pcMonitorItem: NSMenuItem!
    private var pcMonitorMenu: NSMenu!
    private var displayCountItems: [NSMenuItem] = []
    private var hotKeyRef: EventHotKeyRef?
    private var pollTimer: Timer?
    private var sender: Process?
    private var secondSender: Process?
    private var lastState: BridgeState = .off
    private var warnedAboutPermission = false

    private let resolutions: [(String, Int, Int)] = [
        ("1920 × 1080", 1920, 1080),
        ("2560 × 1440", 2560, 1440),
        ("3440 × 1440", 3440, 1440),
        ("3840 × 2160", 3840, 2160)
    ]

    // MARK: settings

    private var width: Int {
        let v = UserDefaults.standard.integer(forKey: "width"); return v > 0 ? v : 1920
    }
    private var height: Int {
        let v = UserDefaults.standard.integer(forKey: "height"); return v > 0 ? v : 1080
    }
    private var fps: Int {
        let v = UserDefaults.standard.integer(forKey: "fps"); return v > 0 ? v : 60
    }
    private var bitrate: Int {
        let v = UserDefaults.standard.integer(forKey: "bitrate"); return v > 0 ? v : 20
    }

    private var mirror: Bool { UserDefaults.standard.bool(forKey: "mirror") }

    /// One display, or two when the PC lends two monitors.
    private var displayCount: Int { UserDefaults.standard.integer(forKey: "displays") == 2 ? 2 : 1 }

    private var pairingCode: String {
        (try? Pairing.loadOrCreate()) ?? ""
    }

    /// Bonjour name plus the first LAN IPv4, e.g. "my-macbook.local · 192.168.1.20".
    private func addresses() -> (name: String, ip: String) {
        var name = ProcessInfo.processInfo.hostName
        if !name.hasSuffix(".local"), let local = Host.current().localizedName {
            name = local.replacingOccurrences(of: " ", with: "-") + ".local"
        }
        var ip = ""
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0 {
            var p = ifaddr
            while let cur = p {
                let ifa = cur.pointee
                if let sa = ifa.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), (ifa.ifa_flags & UInt32(IFF_LOOPBACK)) == 0 {
                    let ifName = String(cString: ifa.ifa_name)
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if ifName.hasPrefix("en"),
                       getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        let s = String(cString: host)
                        if !s.hasPrefix("169.254.") && ip.isEmpty { ip = s }
                    }
                }
                p = ifa.ifa_next
            }
            freeifaddrs(ifaddr)
        }
        return (name, ip)
    }

    // MARK: menu

    func start() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false

        statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)
        menu.addItem(NSMenuItem.separator())

        toggleMenuItem = NSMenuItem(title: "", action: #selector(onToggle), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)
        offMenuItem = NSMenuItem(title: "Turn Off Display", action: #selector(onOff), keyEquivalent: "")
        offMenuItem.target = self
        menu.addItem(offMenuItem)
        menu.addItem(NSMenuItem.separator())

        let pairHeader = NSMenuItem(title: "To pair a PC, enter these in ScreenLend on Windows:", action: nil, keyEquivalent: "")
        pairHeader.isEnabled = false
        menu.addItem(pairHeader)
        addressMenuItem = NSMenuItem(title: "", action: #selector(onCopyAddress), keyEquivalent: "")
        addressMenuItem.target = self
        menu.addItem(addressMenuItem)
        codeMenuItem = NSMenuItem(title: "", action: #selector(onCopyCode), keyEquivalent: "")
        codeMenuItem.target = self
        menu.addItem(codeMenuItem)
        let newCode = NSMenuItem(title: "New Pairing Code…", action: #selector(onNewCode), keyEquivalent: "")
        newCode.target = self
        menu.addItem(newCode)
        menu.addItem(NSMenuItem.separator())

        let resMenu = NSMenu()
        for (i, r) in resolutions.enumerated() {
            let item = NSMenuItem(title: r.0, action: #selector(onResolution(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i
            resMenu.addItem(item)
            resolutionItems.append(item)
        }
        let resItem = NSMenuItem(title: "Display Size", action: nil, keyEquivalent: "")
        resItem.submenu = resMenu
        menu.addItem(resItem)

        let modeMenu = NSMenu()
        extendItem = NSMenuItem(title: "Extend (separate desktop)", action: #selector(onMode(_:)), keyEquivalent: "")
        extendItem.target = self
        extendItem.tag = 0
        modeMenu.addItem(extendItem)
        mirrorItem = NSMenuItem(title: "Mirror this Mac's screen", action: #selector(onMode(_:)), keyEquivalent: "")
        mirrorItem.target = self
        mirrorItem.tag = 1
        modeMenu.addItem(mirrorItem)
        let modeItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        let countMenu = NSMenu()
        for (i, title) in ["One display", "Two displays (the PC lends two monitors)"].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(onDisplayCount(_:)), keyEquivalent: "")
            item.target = self
            item.tag = i + 1
            countMenu.addItem(item)
            displayCountItems.append(item)
        }
        let countItem = NSMenuItem(title: "Displays", action: nil, keyEquivalent: "")
        countItem.submenu = countMenu
        menu.addItem(countItem)

        pcMonitorMenu = NSMenu()
        pcMonitorMenu.autoenablesItems = false
        pcMonitorItem = NSMenuItem(title: "Show on PC Monitor", action: nil, keyEquivalent: "")
        pcMonitorItem.submenu = pcMonitorMenu
        menu.addItem(pcMonitorItem)
        menu.addItem(NSMenuItem.separator())

        let quit = NSMenuItem(title: "Quit ScreenLend", action: #selector(onQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        menu.delegate = self
        statusItem.menu = menu

        registerGlobalHotKey()
        updateUI(state: detectState())
        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            self.updateUI(state: self.detectState())
        }
    }

    private func updateUI(state: BridgeState) {
        lastState = state
        if let btn = statusItem?.button {
            let symbol: String
            switch state {
            case .active: symbol = "display.2"
            case .parked: symbol = "rectangle.on.rectangle"
            case .off:    symbol = "display"
            }
            let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "ScreenLend")
            img?.isTemplate = true
            btn.image = img
            btn.toolTip = "ScreenLend (⌘⌥⇧W)"
        }
        switch state {
        case .active:
            statusMenuItem.title = (mirror ? "● Mirrored display on" : "● Extended display on")
                + (displayCount == 2 ? ", and a second display" : "")
            toggleMenuItem.title = "Pause Display (keep windows)  ⌘⌥⇧W"
        case .parked:
            statusMenuItem.title = "◐ Display paused"
            toggleMenuItem.title = "Resume Display  ⌘⌥⇧W"
        case .off:
            statusMenuItem.title = "○ Display off"
            toggleMenuItem.title = (mirror ? "Start Mirrored Display" : "Start Extended Display") + "  ⌘⌥⇧W"
        }
        offMenuItem.isEnabled = state != .off

        let a = addresses()
        addressMenuItem.title = "Address: " + (a.ip.isEmpty ? a.name : "\(a.name)  ·  \(a.ip)")
        let code = pairingCode
        codeMenuItem.title = "Pairing code: " + (code.isEmpty ? "unavailable" : Pairing.format(code))
        for (i, item) in resolutionItems.enumerated() {
            item.state = (resolutions[i].1 == width && resolutions[i].2 == height) ? .on : .off
        }
        extendItem.state = mirror ? .off : .on
        mirrorItem.state = mirror ? .on : .off
        for item in displayCountItems { item.state = item.tag == displayCount ? .on : .off }
        rebuildPCMonitorMenu(state: state)
    }

    /// The monitors of the connected PC, as the sender last reported them (see writeMonitors in main.swift).
    private func pcMonitors(display: Int) -> (current: Int?, titles: [String]) {
        guard let raw = try? String(contentsOfFile: path("monitors", display: display), encoding: .utf8) else { return (nil, []) }
        var current: Int?
        var titles: [String] = []
        for line in raw.split(separator: "\n") {
            if line.hasPrefix("current=") { current = Int(line.dropFirst(8)); continue }
            let f = line.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
            guard f.count == 4 else { continue }
            let name = f[3].isEmpty ? "Display \(titles.count + 1)" : String(f[3])
            titles.append("\(name) (\(f[0]) × \(f[1]))" + (f[2] == "1" ? ", main" : ""))
        }
        return (current, titles)
    }

    private func rebuildPCMonitorMenu(state: BridgeState) {
        pcMonitorMenu.removeAllItems()
        guard state == .active else {
            let none = NSMenuItem(title: "Start the display first", action: nil, keyEquivalent: "")
            none.isEnabled = false
            pcMonitorMenu.addItem(none)
            return
        }
        // One section per Mac display. A menu item's tag is display * 100 + PC monitor index.
        for display in 0..<displayCount {
            if displayCount > 1 {
                if display > 0 { pcMonitorMenu.addItem(NSMenuItem.separator()) }
                let header = NSMenuItem(title: display == 0 ? "First display" : "Second display", action: nil, keyEquivalent: "")
                header.isEnabled = false
                pcMonitorMenu.addItem(header)
            }
            let pc = pcMonitors(display: display)
            if pc.titles.isEmpty {
                let none = NSMenuItem(title: "No PC connected", action: nil, keyEquivalent: "")
                none.isEnabled = false
                pcMonitorMenu.addItem(none)
                continue
            }
            for (i, title) in pc.titles.enumerated() {
                let item = NSMenuItem(title: title, action: #selector(onPCMonitor(_:)), keyEquivalent: "")
                item.target = self
                item.tag = display * 100 + i
                item.state = pc.current == i ? .on : .off
                pcMonitorMenu.addItem(item)
            }
        }
    }

    /// Hands one command to one display's sender. Every sender gets the signal; only the one
    /// whose control file exists acts on it.
    private func sendControl(_ command: String, display: Int = 0) {
        guard senderIsRunning() else { return }
        try? (command + "\n").write(toFile: path("control", display: display), atomically: true, encoding: .utf8)
        signalSender("HUP")
    }

    // MARK: sender process

    private var senderPath: String {
        Bundle.main.bundlePath + "/Contents/Helpers/" + MenuBarController.senderName
    }

    private func senderIsRunning() -> Bool {
        if let p = sender, p.isRunning { return true }
        return run("/usr/bin/pgrep", ["-x", MenuBarController.senderName]) == 0
    }

    @discardableResult
    private func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    private func detectState() -> BridgeState {
        guard senderIsRunning() else { return .off }
        if let raw = try? String(contentsOfFile: statePath, encoding: .utf8),
           raw.trimmingCharacters(in: .whitespacesAndNewlines) == "parked" {
            return .parked
        }
        return .active
    }

    private func startSender() {
        guard !senderIsRunning() else { return }
        guard FileManager.default.isExecutableFile(atPath: senderPath) else {
            alert("ScreenLend is incomplete", "The sender helper is missing from the app bundle:\n\(senderPath)")
            return
        }
        try? FileManager.default.createDirectory(atPath: cacheDir, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: logPath, contents: nil)
        try? FileManager.default.removeItem(atPath: statePath)
        try? FileManager.default.removeItem(atPath: monitorsPath)
        try? FileManager.default.removeItem(atPath: controlPath)
        for base in ["state", "monitors", "control"] {
            try? FileManager.default.removeItem(atPath: path(base, display: 1))
        }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: senderPath)
        p.arguments = ["--width", "\(width)", "--height", "\(height)", "--fps", "\(fps)",
                       "--bitrate", "\(bitrate)", "--state-file", statePath,
                       "--mirror", mirror ? "1" : "0",
                       "--monitors-file", monitorsPath, "--control-file", controlPath]
        if let log = FileHandle(forWritingAtPath: logPath) {
            p.standardOutput = log
            p.standardError = log
        }
        do { try p.run() } catch {
            alert("Could not start the display", error.localizedDescription)
            return
        }
        sender = p
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in self?.checkSenderStartup() }
        if displayCount == 2 {
            // Let the first display settle before macOS is asked for another one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.startSecondSender() }
        }
    }

    /// The second display: its own sender on the next port, always extended.
    private func startSecondSender() {
        guard displayCount == 2, let first = sender, first.isRunning, !(secondSender?.isRunning ?? false) else { return }
        let log2 = path("sender", display: 1) + ".log"
        FileManager.default.createFile(atPath: log2, contents: nil)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: senderPath)
        p.arguments = ["--width", "\(width)", "--height", "\(height)", "--fps", "\(fps)",
                       "--bitrate", "\(bitrate)", "--state-file", path("state", display: 1),
                       "--mirror", "0", "--serial", "2", "--name", "ScreenLend 2",
                       "--port", "\(MenuBarController.secondPort)",
                       "--monitors-file", path("monitors", display: 1),
                       "--control-file", path("control", display: 1)]
        if let log = FileHandle(forWritingAtPath: log2) {
            p.standardOutput = log
            p.standardError = log
        }
        do { try p.run() } catch {
            alert("Could not start the second display", error.localizedDescription)
            return
        }
        secondSender = p
        refreshSoon()
    }

    private func checkSenderStartup() {
        let log = (try? String(contentsOfFile: logPath, encoding: .utf8)) ?? ""
        if log.contains("SCREEN_CAPTURE_ACCESS=0") && !warnedAboutPermission {
            warnedAboutPermission = true
            alert("Screen Recording permission needed",
                  "ScreenLend captures only its own virtual display, but macOS requires Screen Recording permission for that.\n\nAllow ScreenLend in System Settings → Privacy & Security → Screen & System Audio Recording, then start the display again.")
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        } else if !senderIsRunning() {
            let tail = log.split(separator: "\n").suffix(4).joined(separator: "\n")
            alert("The display stopped unexpectedly", tail.isEmpty ? "No log output." : tail)
        }
        updateUI(state: detectState())
    }

    private func signalSender(_ sig: String) {
        run("/usr/bin/pkill", ["-\(sig)", "-x", MenuBarController.senderName])
    }

    func stopSender() {
        signalSender("TERM")
        sender = nil
        secondSender = nil
        try? FileManager.default.removeItem(atPath: statePath)
        try? FileManager.default.removeItem(atPath: monitorsPath)
        try? FileManager.default.removeItem(atPath: path("state", display: 1))
        try? FileManager.default.removeItem(atPath: path("monitors", display: 1))
    }

    private func restartSenderIfRunning() {
        guard senderIsRunning() else { return }
        stopSender()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.startSender()
            self?.refreshSoon()
        }
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self = self else { return }
            self.updateUI(state: self.detectState())
        }
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: actions

    @objc func onToggle() {
        switch detectState() {
        case .off:    startSender()
        case .active: signalSender("USR1")
        case .parked: signalSender("USR2")
        }
        refreshSoon()
    }

    @objc func onOff() {
        stopSender()
        refreshSoon()
    }

    @objc func onCopyAddress() {
        let a = addresses()
        copy(a.ip.isEmpty ? a.name : a.ip)
    }

    @objc func onCopyCode() {
        let code = pairingCode
        if !code.isEmpty { copy(Pairing.format(code)) }
    }

    @objc func onNewCode() {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = "Create a new pairing code?"
        a.informativeText = "PCs paired with the current code will stop connecting until you enter the new one on them."
        a.addButton(withTitle: "New Code")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            try Pairing.save(Pairing.generate())
        } catch {
            alert("Could not save the new code", error.localizedDescription)
        }
        restartSenderIfRunning()
        updateUI(state: lastState)
    }

    @objc func onResolution(_ item: NSMenuItem) {
        let r = resolutions[item.tag]
        UserDefaults.standard.set(r.1, forKey: "width")
        UserDefaults.standard.set(r.2, forKey: "height")
        restartSenderIfRunning()
        updateUI(state: lastState)
    }

    // Switches live: the display and the PC's connection stay up.
    @objc func onMode(_ item: NSMenuItem) {
        let wantMirror = item.tag == 1
        guard wantMirror != mirror else { return }
        UserDefaults.standard.set(wantMirror, forKey: "mirror")
        sendControl("mirror=\(wantMirror ? 1 : 0)")
        updateUI(state: lastState)
    }

    @objc func onDisplayCount(_ item: NSMenuItem) {
        guard item.tag != displayCount else { return }
        UserDefaults.standard.set(item.tag, forKey: "displays")
        restartSenderIfRunning()
        updateUI(state: lastState)
    }

    @objc func onPCMonitor(_ item: NSMenuItem) {
        sendControl("show=\(item.tag % 100)", display: item.tag / 100)
        refreshSoon()
    }

    @objc func onQuit() {
        NSApplication.shared.terminate(nil)
    }

    // MARK: hotkey

    private func registerGlobalHotKey() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let ptr = userData else { return noErr }
                let ctrl = Unmanaged<MenuBarController>.fromOpaque(ptr).takeUnretainedValue()
                DispatchQueue.main.async { ctrl.onToggle() }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            nil
        )
        // Cmd + Option + Shift + W (no Accessibility permission required)
        let hotKeyID = EventHotKeyID(signature: OSType(0x534C4E44), id: 1) // 'SLND'
        let modifiers = UInt32(cmdKey | optionKey | shiftKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_W), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }
}

extension MenuBarController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        updateUI(state: detectState())
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = MenuBarController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }

    // Quitting the app turns the display off: nothing keeps listening in the background.
    func applicationWillTerminate(_ notification: Notification) {
        controller.stopSender()
    }
}

@main
enum ScreenLendApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
