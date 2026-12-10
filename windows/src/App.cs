// ScreenLend for Windows: lend one of this PC's monitors to a Mac as an extended display.
// Tray icon -> flyout with the monitors; the receiver runs inside this process.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;

[assembly: AssemblyTitle("ScreenLend")]
[assembly: AssemblyProduct("ScreenLend")]
[assembly: AssemblyDescription("Lend a PC monitor to a Mac as an extended display")]
[assembly: AssemblyVersion("0.3.0.0")]

static class Program
{
    [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length == 2 && args[0] == "--write-ico") { Art.WriteIco(args[1]); return 0; }
        if (args.Length == 3 && args[0] == "--write-png") { Art.WritePng(args[1], int.Parse(args[2])); return 0; }
        if (args.Length == 1 && args[0] == "--self-test") return SelfTest.Run();
        if (args.Length == 6 && args[0] == "--run") return RunHeadless(args);
        if (args.Length == 3 && args[0] == "--pair")
        {
            // --pair <host> <code>: add or replace a paired Mac without the dialog (scripts and tests).
            string code = Pairing.Normalize(args[2]);
            if (code == null) return 2;
            List<MacEntry> macs = Settings.Macs;
            macs.RemoveAll(delegate(MacEntry m) { return m.Host == args[1]; });
            MacEntry added = new MacEntry(); added.Host = args[1]; added.Code = code;
            macs.Add(added);
            Settings.Macs = macs;
            return 0;
        }
        if (args.Length == 3 && args[0] == "--render-panel")
        {
            // README pictures: the panel with sample data, in the light or dark palette.
            List<MacEntry> sample = new List<MacEntry>();
            foreach (string host in new string[] { "studio-macbook.local", "travel-macbook.local" })
            {
                MacEntry m = new MacEntry(); m.Host = host; sample.Add(m);
            }
            using (Flyout f = new Flyout(new Tray(sample[0].Host, Screen.AllScreens.Length > 1 ? 1 : 0)))
                f.RenderTo(args[1], args[2] == "light", sample);
            return 0;
        }
        bool created;
        using (new Mutex(true, "ScreenLend.SingleInstance", out created))
        {
            if (!created) return 0;
            SetProcessDPIAware();
            Log.Write("started, version " + Assembly.GetExecutingAssembly().GetName().Version);
            // An error in the UI is logged and the app keeps running; anything else is logged before it ends.
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.CatchException);
            Application.ThreadException += delegate(object s, ThreadExceptionEventArgs e) { Log.Write("UI error: " + e.Exception); };
            AppDomain.CurrentDomain.UnhandledException += delegate(object s, UnhandledExceptionEventArgs e) { Log.Write("fatal error: " + e.ExceptionObject); };
            AppDomain.CurrentDomain.ProcessExit += delegate { Log.Write("process exit"); };
            SystemEvents.SessionEnding += delegate(object s, SessionEndingEventArgs e) { Log.Write("Windows session ending: " + e.Reason); };
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new Tray(Array.IndexOf(args, "--show") >= 0));
        }
        return 0;
    }

    // --run <host> <port> <code> <screen> <seconds>: receiver without the tray, for tests and scripts.
    // Exit code: 0 connected at some point, 3 pairing code mismatch, 1 never connected.
    static int RunHeadless(string[] a)
    {
        string code = Pairing.Normalize(a[3]);
        if (code == null) return 2;
        Receiver r = new Receiver();
        List<Target> targets = new List<Target>();
        targets.Add(new Target(a[1], int.Parse(a[2]), Pairing.KeyFromCode(code)));
        r.Start(targets, int.Parse(a[4]));
        bool connected = false, badCode = false;
        DateTime end = DateTime.UtcNow.AddSeconds(double.Parse(a[5], System.Globalization.CultureInfo.InvariantCulture));
        while (DateTime.UtcNow < end && r.Running)
        {
            if (r.Status == Receiver.Connected) connected = true;
            if (r.Status == Receiver.BadCode) badCode = true;
            Thread.Sleep(100);
        }
        r.Stop();
        return connected ? 0 : (badCode ? 3 : 1);
    }
}

// Shortcuts that work whatever has the focus. They exist only while a monitor is lent,
// because that monitor may be the one with the taskbar and the tray icon on it.
sealed class HotKeys : NativeWindow, IDisposable
{
    [DllImport("user32.dll")] static extern bool RegisterHotKey(IntPtr hWnd, int id, uint modifiers, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    const uint Ctrl = 0x2, Alt = 0x1, NoRepeat = 0x4000;
    public const int TakeBack = 1, Panel = 2;

    readonly Action<int> pressed;
    bool on;

    public HotKeys(Action<int> pressed)
    {
        this.pressed = pressed;
        CreateHandle(new CreateParams());
    }

    public void Enable(bool enable)
    {
        if (enable == on) return;
        on = enable;
        if (enable)
        {
            RegisterHotKey(Handle, TakeBack, Ctrl | Alt | NoRepeat, (uint)Keys.Q);
            RegisterHotKey(Handle, Panel, Ctrl | Alt | NoRepeat, (uint)Keys.P);
        }
        else
        {
            UnregisterHotKey(Handle, TakeBack);
            UnregisterHotKey(Handle, Panel);
        }
    }

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == 0x0312) pressed(m.WParam.ToInt32()); // WM_HOTKEY
        base.WndProc(ref m);
    }

    public void Dispose() { Enable(false); DestroyHandle(); }
}

class Tray : ApplicationContext
{
    HotKeys hotKeys;
    const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string RunName = "ScreenLend";

    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);

    readonly NotifyIcon tray = new NotifyIcon();
    readonly ContextMenuStrip menu = new ContextMenuStrip();
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    // One receiver per lent monitor. Slot n connects to the Mac's port 48100 + n, which
    // carries the Mac's display n + 1.
    public const int Slots = 2;
    readonly Receiver[] receivers = new Receiver[Slots];
    string lastSignature = "";
    readonly Flyout flyout;
    bool lastLight;
    string shownError = "";
    IntPtr lastIcon = IntPtr.Zero;

    // What the flyout draws: Art.Off / Art.Waiting / Art.Connected
    public int State { get; private set; }
    public bool Problem { get; private set; }
    public string StatusLine { get; private set; }
    public string ProblemLabel { get; private set; }

    public bool StayAvailable
    {
        get { return sampleHost != null || Settings.StayAvailable; }
        set { Settings.StayAvailable = value; }
    }

    // Sample state for --render-panel: connected to one Mac, nothing running.
    readonly string sampleHost;
    readonly int sampleScreen = -1;

    public Tray(string sampleHost, int sampleScreen)
    {
        this.sampleHost = sampleHost;
        State = Art.Connected;
        this.sampleScreen = sampleScreen;
        StatusLine = "Connected to " + sampleHost;
        ProblemLabel = "";
    }

    public Tray(bool showPanel)
    {
        StatusLine = "";
        for (int i = 0; i < Slots; i++)
        {
            int slot = i;
            receivers[i] = new Receiver();
            // The Mac may move a picture only to a monitor no other slot is using.
            receivers[i].CanShow = delegate(int screen) { int holder = SlotOn(screen); return holder < 0 || holder == slot; };
        }
        flyout = new Flyout(this);
        hotKeys = new HotKeys(delegate(int id)
        {
            if (id == HotKeys.TakeBack) { Log.Write("Ctrl+Alt+Q pressed"); Stop(); }
            else if (flyout.Visible) flyout.Hide();
            else flyout.ShowNearTray();
        });
        menu.Opening += delegate(object s, System.ComponentModel.CancelEventArgs e) { BuildMenu(); e.Cancel = false; };
        tray.ContextMenuStrip = menu;
        tray.MouseUp += delegate(object s, MouseEventArgs e)
        {
            if (e.Button != MouseButtons.Left) return;
            if (flyout.Visible) { flyout.Hide(); return; }
            if ((DateTime.UtcNow - flyout.HiddenAt).TotalMilliseconds < 300) return; // this click just closed it
            flyout.ShowNearTray();
        };
        timer.Interval = 500;
        timer.Tick += delegate { RefreshState(false); };
        RefreshState(true);
        tray.Visible = true;
        timer.Start();
        SystemEvents.DisplaySettingsChanged += delegate
        {
            foreach (Receiver r in receivers) r.SendMonitors();
            if (flyout.Visible) flyout.Invalidate();
        };

        // Stay available: wait for the Mac from the start, on the monitors used last time.
        if (Settings.StayAvailable && Settings.Macs.Count > 0)
        {
            Screen[] all = Screen.AllScreens;
            List<int> wanted = new List<int>();
            foreach (int n in Settings.LastScreens) if (n < all.Length && wanted.Count < Slots) wanted.Add(n);
            if (wanted.Count == 0)
            {
                int primary = 0;
                for (int i = 0; i < all.Length; i++) if (all[i].Primary) primary = i;
                wanted.Add(primary);
            }
            foreach (int n in wanted) Start(n);
        }
        if (showPanel)
        {
            System.Windows.Forms.Timer once = new System.Windows.Forms.Timer();
            once.Interval = 300;
            once.Tick += delegate { once.Stop(); once.Dispose(); flyout.ShowNearTray(); };
            once.Start();
        }
    }

    // Which slot is lending this monitor, or -1.
    int SlotOn(int screen)
    {
        for (int i = 0; i < Slots; i++)
            if (receivers[i].Status != Receiver.Off && receivers[i].ScreenIndex == screen) return i;
        return -1;
    }

    // Art.Off / Art.Waiting / Art.Connected for one monitor.
    public int ScreenState(int screen)
    {
        if (sampleHost != null) return screen == sampleScreen ? Art.Connected : Art.Off;
        int slot = SlotOn(screen);
        if (slot < 0) return Art.Off;
        return receivers[slot].Status == Receiver.Connected ? Art.Connected : Art.Waiting;
    }

    List<int> LentScreens()
    {
        List<int> list = new List<int>();
        foreach (Receiver r in receivers) if (r.Status != Receiver.Off) list.Add(r.ScreenIndex);
        return list;
    }

    public void RefreshState(bool force)
    {
        bool light = Theme.LightTaskbar();
        int connected = 0, lent = 0;
        string host = "", signature = "";
        Receiver problem = null, preparing = null;
        foreach (Receiver r in receivers)
        {
            int st = r.Status;
            signature += st + ":" + (st == Receiver.Off ? -1 : r.ScreenIndex) + ";";
            if (st == Receiver.Off) continue;
            lent++;
            if (st == Receiver.Connected) { connected++; if (host == "") host = r.ConnectedHost; }
            else if ((st == Receiver.BadCode || st == Receiver.VersionMismatch) && problem == null) problem = r;
            else if (st == Receiver.Preparing) preparing = r;
        }
        if (connected > 0) problem = null; // a second slot that cannot connect is not worth an alarm

        State = connected > 0 ? Art.Connected : (lent > 0 ? Art.Waiting : Art.Off);
        Problem = problem != null;
        ProblemLabel = problem != null && problem.Status == Receiver.VersionMismatch ? "Update needed" : "Code mismatch";
        if (connected > 1) StatusLine = connected + " monitors lent to " + host;
        else if (connected == 1) StatusLine = "Connected to " + host + (lent > 1 ? ". Second monitor is waiting." : "");
        else if (problem != null && problem.Status == Receiver.VersionMismatch) StatusLine = "ScreenLend on the Mac is a different version";
        else if (problem != null) StatusLine = "Pairing code doesn't match on " + problem.BadCodeHost;
        else if (preparing != null) StatusLine = "Downloading the video player (first run)…";
        else if (lent > 0) StatusLine = "Waiting for the Mac…";
        else StatusLine = "Off. Click a monitor to lend it to the Mac.";

        foreach (Receiver r in receivers)
        {
            string err = r.Error;
            if (err != "" && err != shownError)
            {
                shownError = err;
                Log.Write("error: " + err);
                tray.ShowBalloonTip(6000, "ScreenLend", err, ToolTipIcon.Warning);
            }
        }

        if (hotKeys != null) hotKeys.Enable(lent > 0);
        if (!force && signature == lastSignature && light == lastLight) return;
        if (signature != lastSignature)
        {
            Log.Write("state: " + StatusLine + " [" + signature + "]");
            if (lent > 0) Settings.LastScreens = LentScreens(); // the Mac can move a picture, so save what is true now
        }
        lastSignature = signature; lastLight = light;
        int sz = Math.Max(16, SystemInformation.SmallIconSize.Width);
        using (Bitmap b = Art.TrayBitmap(sz, State, light))
        {
            Icon ico = Icon.FromHandle(b.GetHicon());
            tray.Icon = ico;
            if (lastIcon != IntPtr.Zero) DestroyIcon(lastIcon);
            lastIcon = ico.Handle;
        }
        tray.Text = "ScreenLend: " + (State == Art.Connected ? "connected" : (State == Art.Off ? "off" : (Problem ? "pairing code mismatch" : "waiting for Mac")));
        if (flyout.Visible) flyout.Invalidate();
    }

    // Lends one more monitor. The first lent monitor shows the Mac's display 1, the second its display 2.
    public void Start(int screenIndex)
    {
        if (SlotOn(screenIndex) >= 0) return;
        List<MacEntry> macs = Settings.Macs;
        if (macs.Count == 0) { PromptSetup(null); macs = Settings.Macs; if (macs.Count == 0) return; }
        int slot = Slots - 1; // all slots busy: the last one moves to the new monitor
        for (int i = Slots - 1; i >= 0; i--) if (receivers[i].Status == Receiver.Off) slot = i;
        List<Target> targets = new List<Target>();
        foreach (MacEntry m in macs) targets.Add(new Target(m.Host, Settings.DefaultPort + slot, Pairing.KeyFromCode(m.Code)));
        shownError = "";
        receivers[slot].Start(targets, screenIndex);
        RefreshState(true);
    }

    // Takes every lent monitor back.
    public void Stop()
    {
        foreach (Receiver r in receivers) r.Stop();
        RefreshState(true);
    }

    public void StopScreen(int screenIndex)
    {
        int slot = SlotOn(screenIndex);
        if (slot >= 0) receivers[slot].Stop();
        RefreshState(true);
    }

    public string ConnectedHost
    {
        get
        {
            if (sampleHost != null) return sampleHost;
            foreach (Receiver r in receivers) if (r.Status == Receiver.Connected) return r.ConnectedHost;
            return "";
        }
    }

    public string BadCodeHost
    {
        get
        {
            foreach (Receiver r in receivers)
                if (r.Status == Receiver.BadCode || r.Status == Receiver.VersionMismatch) return r.BadCodeHost;
            return "";
        }
    }

    public void Quit()
    {
        Log.Write("quit chosen by the user");
        hotKeys.Dispose();
        foreach (Receiver r in receivers) r.Stop();
        timer.Stop(); tray.Visible = false; tray.Dispose(); ExitThread();
    }

    // Add a Mac (editHost == null) or edit/remove one. Address and pairing code are both
    // shown by the Mac's menu bar app.
    public void PromptSetup(string editHost)
    {
        flyout.Hide();
        List<MacEntry> macs = Settings.Macs;
        MacEntry editing = null;
        foreach (MacEntry m in macs) if (editHost != null && m.Host == editHost) editing = m;

        using (Form f = new Form())
        {
            f.Text = editing == null ? "Pair with a Mac" : "Paired Mac";
            f.Font = SystemFonts.MessageBoxFont;
            f.FormBorderStyle = FormBorderStyle.FixedDialog;
            f.MaximizeBox = false; f.MinimizeBox = false; f.ShowInTaskbar = false;
            f.StartPosition = FormStartPosition.CenterScreen;
            f.AutoScaleDimensions = new SizeF(96f, 96f);
            f.AutoScaleMode = AutoScaleMode.Dpi;
            f.ClientSize = new Size(400, 222);
            f.TopMost = true;

            Label intro = new Label();
            intro.Text = "On the Mac, open the ScreenLend menu bar icon. It shows both values.";
            intro.SetBounds(14, 12, 372, 36);
            Label l1 = new Label(); l1.Text = "Mac address or name"; l1.SetBounds(14, 54, 372, 18);
            TextBox host = new TextBox(); host.SetBounds(14, 74, 372, 24);
            Label l2 = new Label(); l2.Text = "Pairing code"; l2.SetBounds(14, 108, 372, 18);
            TextBox code = new TextBox(); code.SetBounds(14, 128, 372, 24);
            code.Font = new Font("Consolas", f.Font.Size + 1f);
            code.CharacterCasing = CharacterCasing.Upper;
            if (editing != null) { host.Text = editing.Host; code.Text = Pairing.Format(editing.Code); }
            Button ok = new Button(); ok.Text = "Save"; ok.SetBounds(216, 180, 80, 28); ok.DialogResult = DialogResult.OK;
            Button cancel = new Button(); cancel.Text = "Cancel"; cancel.SetBounds(306, 180, 80, 28); cancel.DialogResult = DialogResult.Cancel;
            Button remove = new Button(); remove.Text = "Remove"; remove.SetBounds(14, 180, 80, 28); remove.DialogResult = DialogResult.Abort;
            remove.Visible = editing != null;
            f.Controls.AddRange(new Control[] { intro, l1, host, l2, code, ok, cancel, remove });
            f.AcceptButton = ok; f.CancelButton = cancel;

            bool changed = false;
            while (true)
            {
                DialogResult r = f.ShowDialog();
                if (r == DialogResult.Abort && editing != null) { macs.Remove(editing); changed = true; break; }
                if (r != DialogResult.OK) break;
                string h = host.Text.Trim();
                string c = Pairing.Normalize(code.Text);
                if (!Regex.IsMatch(h, @"^[A-Za-z0-9.\-]{1,253}$"))
                {
                    MessageBox.Show(f, "That doesn't look like an IP address or host name.", "ScreenLend", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    continue;
                }
                if (c == null)
                {
                    MessageBox.Show(f, "The pairing code is 25 letters and digits, as shown on the Mac.", "ScreenLend", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    continue;
                }
                if (editing == null) { editing = new MacEntry(); macs.Add(editing); }
                editing.Host = h; editing.Code = c;
                changed = true;
                break;
            }
            if (!changed) return;
            Settings.Macs = macs;
            // Reconnect what is lent with the new list of Macs.
            List<int> lentNow = LentScreens();
            if (lentNow.Count > 0)
            {
                Stop();
                if (macs.Count > 0) foreach (int n in lentNow) Start(n);
            }
        }
    }

    public bool Autostart
    {
        get { if (sampleHost != null) return true; using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey)) { return k != null && k.GetValue(RunName) != null; } }
        set
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(RunKey, true))
            {
                if (k == null) return;
                if (value) k.SetValue(RunName, "\"" + Application.ExecutablePath + "\"");
                else k.DeleteValue(RunName, false);
            }
        }
    }

    void BuildMenu()
    {
        menu.Items.Clear();
        foreach (MacEntry m in Settings.Macs)
        {
            string h = m.Host;
            ToolStripMenuItem item = new ToolStripMenuItem("Mac: " + h + "…");
            item.Click += delegate { PromptSetup(h); };
            menu.Items.Add(item);
        }
        ToolStripMenuItem pair = new ToolStripMenuItem("Pair with a Mac…");
        pair.Click += delegate { PromptSetup(null); };
        menu.Items.Add(pair);
        ToolStripMenuItem auto = new ToolStripMenuItem("Start with Windows");
        auto.Checked = Autostart;
        auto.Click += delegate { Autostart = !Autostart; };
        menu.Items.Add(auto);
        ToolStripMenuItem stay = new ToolStripMenuItem("Stay available to the Mac");
        stay.Checked = StayAvailable;
        stay.Click += delegate { StayAvailable = !StayAvailable; };
        menu.Items.Add(stay);
        menu.Items.Add(new ToolStripSeparator());
        ToolStripMenuItem off = new ToolStripMenuItem("Take the monitors back");
        off.Enabled = LentScreens().Count > 0;
        off.Click += delegate { Stop(); };
        menu.Items.Add(off);
        ToolStripMenuItem quit = new ToolStripMenuItem("Quit");
        quit.Click += delegate { Quit(); };
        menu.Items.Add(quit);
    }
}

// `ScreenLend.exe --self-test`: checks the crypto against published vectors. Exit code 0 = pass.
static class SelfTest
{
    static byte[] Hex(string s)
    {
        byte[] b = new byte[s.Length / 2];
        for (int i = 0; i < b.Length; i++) b[i] = Convert.ToByte(s.Substring(i * 2, 2), 16);
        return b;
    }

    static string ToHex(byte[] b) { return BitConverter.ToString(b).Replace("-", "").ToLowerInvariant(); }

    public static int Run()
    {
        int fails = 0;
        // HKDF-SHA256, RFC 5869 test case 1 (first 32 bytes of OKM)
        byte[] okm = Kdf.Hkdf32(Hex("0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b"), Hex("000102030405060708090a0b0c"), Hex("f0f1f2f3f4f5f6f7f8f9"));
        if (ToHex(okm) != "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf") fails++;
        // AES-256-GCM, NIST gcmEncryptExtIV256 style vector (McGrew & Viega test case 16)
        byte[] key = Hex("feffe9928665731c6d6a8f9467308308feffe9928665731c6d6a8f9467308308");
        byte[] iv = Hex("cafebabefacedbaddecaf888");
        byte[] aad = Hex("feedfacedeadbeeffeedfacedeadbeef");
        byte[] pt = Hex("d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39");
        byte[] ct = new byte[pt.Length], tag = new byte[16], back = new byte[pt.Length];
        using (AesGcm256 g = new AesGcm256(key))
        {
            g.Encrypt(iv, aad, pt, pt.Length, ct, tag);
            if (ToHex(ct) != "522dc1f099567d07f47f37a32a84427d643a8cdcbfe5c0c97598a2bd2555d1aa8cb08e48590dbb3da7b08b1056828838c5f61e6393ba7a0abcc9f662") fails++;
            if (!g.Decrypt(iv, aad, ct, ct.Length, tag, back) || ToHex(back) != ToHex(pt)) fails++;
            tag[0] ^= 1;
            if (g.Decrypt(iv, aad, ct, ct.Length, tag, back)) fails++;
        }
        if (Pairing.Normalize("abcde-fghjk-lmnpq-rstuv-wxyz2") != "ABCDEFGHJKLMNPQRSTUVWXYZ2") fails++;
        if (Pairing.Normalize("ABCDE-FGHJK-LMNPQ-RSTUV-WXYZ0") != null) fails++;
        // MONITORS payload: current, count, then width, height, flags, name per monitor
        byte[] mon = Monitors.Encode(1, new int[] { 2560, 1920 }, new int[] { 1440, 1080 },
            new bool[] { true, false }, new string[] { "Display 1", "Display 2" });
        if (ToHex(mon) != "01020a0005a001" + "09446973706c61792031" + "0780043800" + "09446973706c61792032") fails++;
        if (Monitors.Encode(-1, new int[] { 800 }, new int[] { 600 }, new bool[] { true }, new string[] { "" })[0] != 0xFF) fails++;
        return fails;
    }
}
