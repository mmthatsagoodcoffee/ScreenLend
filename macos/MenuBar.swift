import Cocoa
import Carbon.HIToolbox

enum BridgeState {
    case active
    case parked
    case off
}

enum AppLanguage: String {
    case auto = "auto"
    case en = "en"
    case zh = "zh"
}

final class L10n {
    private static let prefKey = "ChromaBridgeMenuLanguage"

    var mode: AppLanguage {
        get {
            let raw = UserDefaults.standard.string(forKey: L10n.prefKey) ?? "auto"
            return AppLanguage(rawValue: raw) ?? .auto
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: L10n.prefKey)
        }
    }

    var isZH: Bool {
        switch mode {
        case .en: return false
        case .zh: return true
        case .auto:
            let lang = Locale.preferredLanguages.first?.lowercased() ?? "en"
            return lang.hasPrefix("zh")
        }
    }

    func status(_ s: BridgeState) -> String {
        switch s {
        case .active: return isZH ? "● Mac 扩展副屏（真 4:4:4）" : "● Mac Extended Display (4:4:4)"
        case .parked: return isZH ? "◐ Windows 桌面（副屏已保活）" : "◐ Windows Desktop (Display Parked)"
        case .off:    return isZH ? "○ 副屏未开启" : "○ Virtual Display Off"
        }
    }

    func switching() -> String { isZH ? "正在切换..." : "Switching..." }

    func primaryToggle(_ s: BridgeState) -> String {
        switch s {
        case .active: return isZH ? "切到 Windows 桌面（保活窗口）  ⌘⌥⇧W" : "Switch to Windows Desktop  ⌘⌥⇧W"
        case .parked: return isZH ? "切回 Mac 扩展副屏（热恢复）  ⌘⌥⇧W" : "Resume Mac Extended Display  ⌘⌥⇧W"
        case .off:    return isZH ? "开启 Mac 扩展副屏  ⌘⌥⇧W" : "Start Mac Extended Display  ⌘⌥⇧W"
        }
    }

    func turnOff() -> String      { isZH ? "彻底关闭副屏（回收虚拟屏）" : "Turn Off Virtual Display" }
    func settings() -> String     { isZH ? "打开配置..." : "Settings..." }
    func languageMenu() -> String { isZH ? "语言 / Language" : "Language / 语言" }
    func langAuto() -> String     { isZH ? "跟随系统 (Auto)" : "Auto (System)" }
    func quit() -> String         { isZH ? "退出菜单栏" : "Quit ChromaBridge" }

    func tooltip(_ s: BridgeState) -> String {
        switch s {
        case .active: return isZH ? "ChromaBridge：Mac 扩展副屏运行中（⌘⌥⇧W 切到 Windows）" : "ChromaBridge: Mac 4:4:4 Display Active (⌘⌥⇧W to switch to Windows)"
        case .parked: return isZH ? "ChromaBridge：Windows 桌面模式，副屏已保活（⌘⌥⇧W 热切回 Mac）" : "ChromaBridge: Windows Desktop, Display Parked (⌘⌥⇧W to resume Mac)"
        case .off:    return isZH ? "ChromaBridge：未开启（⌘⌥⇧W 启动 Mac 副屏）" : "ChromaBridge: Off (⌘⌥⇧W to start Mac Display)"
        }
    }
}

final class MenuBarController: NSObject {
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var toggleMenuItem: NSMenuItem!
    private var offMenuItem: NSMenuItem!
    private var cfgMenuItem: NSMenuItem!
    private var langMenuItem: NSMenuItem!
    private var langAutoItem: NSMenuItem!
    private var langEnItem: NSMenuItem!
    private var langZhItem: NSMenuItem!
    private var quitMenuItem: NSMenuItem!
    private var hotKeyRef: EventHotKeyRef?
    private var pollTimer: Timer?
    private var isBusy = false
    private var lastState: BridgeState = .off
    private let cliPath: String
    private let statePath: String
    private let l10n = L10n()

    override init() {
        self.cliPath = MenuBarController.findCLI()
        self.statePath = "\(NSHomeDirectory())/.cache/chromabridge/state"
        super.init()
    }

    static func findCLI() -> String {
        let envPath = ProcessInfo.processInfo.environment["CHROMABRIDGE_CLI"] ?? ""
        if !envPath.isEmpty && FileManager.default.isExecutableFile(atPath: envPath) {
            return envPath
        }
        if let bundled = Bundle.main.path(forResource: "chromabridge", ofType: nil),
           FileManager.default.isExecutableFile(atPath: bundled) {
            return bundled
        }
        let home = NSHomeDirectory()
        for c in [
            "\(home)/.local/bin/chromabridge",
            "/opt/homebrew/bin/chromabridge",
            "/usr/local/bin/chromabridge"
        ] where FileManager.default.isExecutableFile(atPath: c) {
            return c
        }
        return "/opt/homebrew/bin/chromabridge"
    }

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

        offMenuItem = NSMenuItem(title: "", action: #selector(onOff), keyEquivalent: "")
        offMenuItem.target = self
        menu.addItem(offMenuItem)

        menu.addItem(NSMenuItem.separator())

        cfgMenuItem = NSMenuItem(title: "", action: #selector(onOpenConfig), keyEquivalent: "")
        cfgMenuItem.target = self
        menu.addItem(cfgMenuItem)

        // Language submenu (Auto / English / 简体中文)
        let langSub = NSMenu()
        langAutoItem = NSMenuItem(title: "", action: #selector(onLangAuto), keyEquivalent: "")
        langAutoItem.target = self
        langSub.addItem(langAutoItem)

        langEnItem = NSMenuItem(title: "English", action: #selector(onLangEn), keyEquivalent: "")
        langEnItem.target = self
        langSub.addItem(langEnItem)

        langZhItem = NSMenuItem(title: "简体中文", action: #selector(onLangZh), keyEquivalent: "")
        langZhItem.target = self
        langSub.addItem(langZhItem)

        langMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        langMenuItem.submenu = langSub
        menu.addItem(langMenuItem)

        quitMenuItem = NSMenuItem(title: "", action: #selector(onQuit), keyEquivalent: "q")
        quitMenuItem.target = self
        menu.addItem(quitMenuItem)

        statusItem.menu = menu

        updateUI(state: .off)
        registerGlobalHotKey()
        refreshStatus()

        pollTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
    }

    private func updateUI(state: BridgeState) {
        lastState = state
        if let btn = statusItem?.button {
            if #available(macOS 11.0, *) {
                let symbol: String
                switch state {
                case .active: symbol = "display.2"
                case .parked: symbol = "rectangle.on.rectangle"
                case .off:    symbol = "display"
                }
                let img = NSImage(systemSymbolName: symbol, accessibilityDescription: "ChromaBridge")
                img?.isTemplate = true
                btn.image = img
                btn.title = ""
            } else {
                btn.title = state == .active ? "CB●" : "CB"
            }
            btn.toolTip = l10n.tooltip(state)
        }
        guard statusMenuItem != nil else { return }

        cfgMenuItem.title = l10n.settings()
        langMenuItem.title = l10n.languageMenu()
        langAutoItem.title = l10n.langAuto()
        langAutoItem.state = (l10n.mode == .auto) ? .on : .off
        langEnItem.state = (l10n.mode == .en) ? .on : .off
        langZhItem.state = (l10n.mode == .zh) ? .on : .off
        quitMenuItem.title = l10n.quit()

        if !isBusy {
            statusMenuItem.title = l10n.status(state)
            toggleMenuItem.title = l10n.primaryToggle(state)
            toggleMenuItem.isEnabled = true
            offMenuItem.title = l10n.turnOff()
            offMenuItem.isEnabled = (state != .off)
        }
    }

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
        let hotKeyID = EventHotKeyID(signature: OSType(0x43425247), id: 1) // 'CBRG'
        let modifiers = UInt32(cmdKey | optionKey | shiftKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_W), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func detectState() -> BridgeState {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-x", "ChromaBridgeSender"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            if p.terminationStatus != 0 {
                return .off
            }
        } catch {
            return .off
        }
        if let raw = try? String(contentsOfFile: statePath, encoding: .utf8),
           raw.trimmingCharacters(in: .whitespacesAndNewlines) == "parked" {
            return .parked
        }
        return .active
    }

    private func refreshStatus() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self = self else { return }
            let st = self.detectState()
            DispatchQueue.main.async {
                self.updateUI(state: st)
            }
        }
    }

    private func runCLI(_ subcommand: String) {
        guard !isBusy else { return }
        isBusy = true
        statusMenuItem.title = l10n.switching()
        toggleMenuItem.isEnabled = false
        offMenuItem.isEnabled = false

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: self.cliPath)
            p.arguments = [subcommand]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try? p.run()
            p.waitUntilExit()
            DispatchQueue.main.async {
                self.isBusy = false
                self.refreshStatus()
            }
        }
    }

    @objc func onToggle()   { runCLI("toggle") }
    @objc func onOff()      { runCLI("off") }
    @objc func onLangAuto() { l10n.mode = .auto; updateUI(state: lastState) }
    @objc func onLangEn()   { l10n.mode = .en;   updateUI(state: lastState) }
    @objc func onLangZh()   { l10n.mode = .zh;   updateUI(state: lastState) }

    @objc func onOpenConfig() {
        let dir = "\(NSHomeDirectory())/.config/chromabridge"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(URL(fileURLWithPath: dir))
    }

    @objc func onQuit() {
        NSApplication.shared.terminate(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let controller = MenuBarController()
    func applicationDidFinishLaunching(_ notification: Notification) {
        controller.start()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
