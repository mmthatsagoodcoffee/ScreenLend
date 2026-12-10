// Connects to the Mac sender, authenticates with the pairing key, decrypts the
// HEVC stream and pipes it into a borderless fullscreen mpv on the chosen monitor.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using Microsoft.Win32;

sealed class MacEntry
{
    public string Host = "";
    public string Code = ""; // normalized pairing code
}

static class Settings
{
    public static readonly string RealDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScreenLend");
    // Tests point SCREENLEND_DIR at an empty folder to run with their own pairings and preferences.
    public static readonly string Dir = Environment.GetEnvironmentVariable("SCREENLEND_DIR") ?? RealDir;
    static readonly string MacsFile = Path.Combine(Dir, "macs.bin");
    public const int DefaultPort = 48100;
    static readonly string PrefsFile = Path.Combine(Dir, "prefs.txt");

    // Plain preferences (no secrets): "name=value" lines.
    static string Pref(string name)
    {
        try
        {
            foreach (string line in File.ReadAllLines(PrefsFile))
            {
                int eq = line.IndexOf('=');
                if (eq > 0 && line.Substring(0, eq).Trim() == name) return line.Substring(eq + 1).Trim();
            }
        }
        catch { }
        return null;
    }

    static void SetPref(string name, string value)
    {
        try
        {
            List<string> lines = new List<string>();
            try
            {
                foreach (string line in File.ReadAllLines(PrefsFile))
                {
                    int eq = line.IndexOf('=');
                    if (eq > 0 && line.Substring(0, eq).Trim() != name) lines.Add(line);
                }
            }
            catch { }
            lines.Add(name + "=" + value);
            Directory.CreateDirectory(Dir);
            File.WriteAllLines(PrefsFile, lines.ToArray());
        }
        catch { }
    }

    // Keep waiting for the Mac from app start, so the Mac user can pick a monitor with nobody at the PC.
    public static bool StayAvailable
    {
        get { return Pref("stayAvailable") == "1"; }
        set { SetPref("stayAvailable", value ? "1" : "0"); }
    }

    // The monitors lent to the Mac when the app last ran, in slot order.
    public static List<int> LastScreens
    {
        get
        {
            List<int> list = new List<int>();
            string raw = Pref("lastScreens");
            if (raw == null) { int one = LastScreen; if (one >= 0) list.Add(one); return list; }
            foreach (string part in raw.Split(','))
            {
                int n;
                if (int.TryParse(part.Trim(), out n) && n >= 0 && !list.Contains(n)) list.Add(n);
            }
            return list;
        }
        set
        {
            List<string> parts = new List<string>();
            foreach (int n in value) parts.Add(n.ToString());
            SetPref("lastScreens", string.Join(",", parts.ToArray()));
        }
    }

    // The monitor last lent to the Mac, or -1. Older versions stored only this one.
    public static int LastScreen
    {
        get { int n; return int.TryParse(Pref("lastScreen"), out n) ? n : -1; }
        set { SetPref("lastScreen", value.ToString()); }
    }

    // Paired Macs. Pairing codes are secrets, so the file is encrypted for this Windows user (DPAPI).
    public static List<MacEntry> Macs
    {
        get
        {
            List<MacEntry> list = new List<MacEntry>();
            try
            {
                byte[] plain = ProtectedData.Unprotect(File.ReadAllBytes(MacsFile), null, DataProtectionScope.CurrentUser);
                foreach (string line in Encoding.UTF8.GetString(plain).Split('\n'))
                {
                    string[] parts = line.Trim().Split('\t');
                    if (parts.Length != 2) continue;
                    string code = Pairing.Normalize(parts[1]);
                    if (parts[0] == "" || code == null) continue;
                    MacEntry m = new MacEntry(); m.Host = parts[0]; m.Code = code;
                    list.Add(m);
                }
            }
            catch { }
            return list;
        }
        set
        {
            StringBuilder sb = new StringBuilder();
            foreach (MacEntry m in value) sb.Append(m.Host).Append('\t').Append(m.Code).Append('\n');
            Directory.CreateDirectory(Dir);
            File.WriteAllBytes(MacsFile, ProtectedData.Protect(Encoding.UTF8.GetBytes(sb.ToString()), null, DataProtectionScope.CurrentUser));
        }
    }
}

// Portable mpv does the decoding and presentation. Fetched once from the usual Windows builds.
static class Mpv
{
    public static readonly string Folder = Path.Combine(Settings.RealDir, "mpv");
    public static readonly string Exe = Path.Combine(Folder, "mpv.exe");

    public static string Ensure()
    {
        if (File.Exists(Exe)) return Exe;
        Directory.CreateDirectory(Folder);
        ServicePointManager.SecurityProtocol = (SecurityProtocolType)3072; // TLS 1.2

        string json;
        using (WebClient wc = new WebClient())
        {
            wc.Headers[HttpRequestHeader.UserAgent] = "ScreenLend";
            json = wc.DownloadString("https://api.github.com/repos/shinchiro/mpv-winbuild-cmake/releases/latest");
        }
        string url = null;
        foreach (Match m in Regex.Matches(json, "\"browser_download_url\"\\s*:\\s*\"([^\"]+)\""))
        {
            string u = m.Groups[1].Value;
            string name = u.Substring(u.LastIndexOf('/') + 1);
            if (Regex.IsMatch(name, @"^mpv-x86_64-\d+.*\.7z$") && !name.Contains("v3")) { url = u; break; }
        }
        if (url == null) throw new Exception("Could not find an mpv build to download.");

        string archive = Path.Combine(Settings.Dir, "mpv.7z");
        using (WebClient wc = new WebClient())
        {
            wc.Headers[HttpRequestHeader.UserAgent] = "ScreenLend";
            wc.DownloadFile(url, archive);
        }
        ProcessStartInfo psi = new ProcessStartInfo("tar.exe", "-xf \"" + archive + "\" -C \"" + Folder + "\"");
        psi.UseShellExecute = false; psi.CreateNoWindow = true;
        using (Process p = Process.Start(psi)) { p.WaitForExit(); }
        try { File.Delete(archive); } catch { }
        if (!File.Exists(Exe)) throw new Exception("mpv.exe is missing after unpacking.");
        return Exe;
    }

    static bool HasNvidia()
    {
        try
        {
            using (RegistryKey cls = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"))
            {
                if (cls == null) return false;
                foreach (string sub in cls.GetSubKeyNames())
                {
                    try
                    {
                        using (RegistryKey k = cls.OpenSubKey(sub))
                        {
                            string desc = k == null ? null : k.GetValue("DriverDesc") as string;
                            if (desc != null && desc.ToLowerInvariant().Contains("nvidia")) return true;
                        }
                    }
                    catch { }
                }
            }
        }
        catch { }
        return false;
    }

    const string InputConf =
        "# ScreenLend receiver hotkeys\n" +
        "Ctrl+Alt+q quit 42\n" +
        "CLOSE_WIN quit 42\n" +
        "Ctrl+Alt+f cycle fullscreen\n" +
        "Ctrl+Alt+m cycle window-minimized\n";

    public static Process Start(int screen)
    {
        string conf = Path.Combine(Settings.Dir, "input.conf");
        try { File.WriteAllText(conf, InputConf); } catch (IOException) { } // another player is reading it
        List<string> a = new List<string>(new string[] {
            "--no-config", "--profile=low-latency", "--untimed", "--no-cache",
            "--stream-buffer-size=4k", "--demuxer-readahead-secs=0", "--demuxer-max-bytes=64KiB", "--demuxer-max-back-bytes=0",
            "--demuxer-lavf-format=hevc",
            "--demuxer-lavf-o=probesize=4096,analyzeduration=0,fflags=nobuffer+flush_packets",
            "--vo=gpu", "--gpu-dumb-mode=yes", "--dither-depth=no", "--swapchain-depth=2", "--video-latency-hacks=yes",
            "--no-osc", "--no-osd-bar", "--no-input-default-bindings", "\"--input-conf=" + conf + "\"",
            "--cursor-autohide=always", "--background-color=#000000", "--title=ScreenLend",
            "--msg-level=all=info", "\"--log-file=" + Path.Combine(Settings.Dir, "mpv-" + screen + ".log") + "\"",
            "--gpu-api=d3d11", "--d3d11-sync-interval=1" });
        if (HasNvidia()) a.AddRange(new string[] { "--hwdec=nvdec", "--vd-lavc-threads=1" });
        else a.AddRange(new string[] { "--hwdec=no", "--vd-lavc-threads=4", "--vd-lavc-o=thread_type=slice" });
        a.AddRange(new string[] { "--fs", "--no-border", "--ontop", "--focus-on=all", "--fs-screen=" + screen, "-" });

        ProcessStartInfo psi = new ProcessStartInfo(Exe, string.Join(" ", a.ToArray()));
        psi.WorkingDirectory = Settings.Dir;
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardInput = true;
        Process p = new Process();
        p.StartInfo = psi;
        p.EnableRaisingEvents = true;
        p.Start();
        return p;
    }
}

// %LOCALAPPDATA%\ScreenLend\screenlend.log: starts, stops, state changes and errors, so that
// "it stopped running" can be explained afterwards. No pairing codes are written to it.
static class Log
{
    static readonly object gate = new object();
    static readonly string File1 = Path.Combine(Settings.Dir, "screenlend.log");
    const long MaxBytes = 256 * 1024;

    public static void Write(string message)
    {
        try
        {
            lock (gate)
            {
                Directory.CreateDirectory(Settings.Dir);
                FileInfo fi = new FileInfo(File1);
                if (fi.Exists && fi.Length > MaxBytes)
                {
                    string old = File1 + ".1";
                    File.Delete(old);
                    File.Move(File1, old);
                }
                File.AppendAllText(File1, DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  " + message + Environment.NewLine);
            }
        }
        catch { }
    }
}

sealed class BadCodeException : Exception { }
sealed class VersionMismatchException : Exception { }

sealed class Target
{
    public string Host; public int Port; public byte[] Key;
    public Target(string host, int port, byte[] key) { Host = host; Port = port; Key = key; }
}

// Payload of the MONITORS record: the PC's monitors and which one is showing the Mac.
// Index i is Screen.AllScreens[i], the same number mpv gets as --fs-screen.
static class Monitors
{
    public static byte[] Encode(int current, int[] widths, int[] heights, bool[] primary, string[] names)
    {
        int count = Math.Min(widths.Length, 16);
        MemoryStream ms = new MemoryStream();
        ms.WriteByte((byte)(current >= 0 && current < count ? current : 0xFF));
        ms.WriteByte((byte)count);
        for (int i = 0; i < count; i++)
        {
            int w = Math.Max(0, Math.Min(65535, widths[i])), h = Math.Max(0, Math.Min(65535, heights[i]));
            ms.WriteByte((byte)(w >> 8)); ms.WriteByte((byte)w);
            ms.WriteByte((byte)(h >> 8)); ms.WriteByte((byte)h);
            ms.WriteByte((byte)(primary[i] ? 1 : 0));
            string name = names[i] ?? "";
            byte[] n = Encoding.UTF8.GetBytes(name);
            while (n.Length > 64) { name = name.Substring(0, name.Length - 1); n = Encoding.UTF8.GetBytes(name); }
            ms.WriteByte((byte)n.Length);
            ms.Write(n, 0, n.Length);
        }
        return ms.ToArray();
    }

    public static int Count { get { return System.Windows.Forms.Screen.AllScreens.Length; } }

    public static byte[] Current(int current)
    {
        System.Windows.Forms.Screen[] all = System.Windows.Forms.Screen.AllScreens;
        int[] w = new int[all.Length], h = new int[all.Length];
        bool[] primary = new bool[all.Length];
        string[] names = new string[all.Length];
        for (int i = 0; i < all.Length; i++)
        {
            w[i] = all[i].Bounds.Width; h[i] = all[i].Bounds.Height;
            primary[i] = all[i].Primary;
            names[i] = "Display " + (i + 1);
        }
        return Encode(current, w, h, primary, names);
    }
}

sealed class Receiver
{
    public const int Off = 0, Waiting = 1, Connected = 2, BadCode = 3, Preparing = 4, VersionMismatch = 5;
    public const int UserQuitExitCode = 42;
    const int MaxRecord = 8 << 20;
    const byte TypeVideo = 0x01, TypeShow = 0x02, TypeMonitors = 0x10;

    public volatile int Status = Off;
    public volatile string Error = "";
    public volatile string ConnectedHost = "";
    public volatile string BadCodeHost = "";  // Mac with the latest pairing or version problem
    public volatile int ScreenIndex = -1;     // monitor showing the Mac; the Mac can change it (SHOW)
    public Func<int, bool> CanShow;           // may the Mac move this picture to that monitor? (another slot may hold it)

    readonly object gate = new object();
    readonly object sendLock = new object();  // one writer at a time, so counters match wire order
    Thread thread;
    volatile bool stop;
    TcpClient client;
    volatile Process mpv;
    NetworkStream sendStream;
    AesGcm256 sendGcm;
    ulong sendCounter;

    public bool Running { get { Thread t = thread; return t != null && t.IsAlive; } }

    // Tries each paired Mac in turn and shows whichever one is sending.
    public void Start(List<Target> targets, int screen)
    {
        Stop();
        stop = false;
        Error = "";
        ScreenIndex = screen;
        Status = Waiting;
        thread = new Thread(delegate() { Run(targets); });
        thread.IsBackground = true;
        thread.Name = "ScreenLend.Receiver";
        thread.Start();
    }

    public void Stop()
    {
        stop = true;
        lock (gate)
        {
            if (client != null) try { client.Close(); } catch { }
            KillMpv();
        }
        Thread t = thread;
        if (t != null && t != Thread.CurrentThread) t.Join(3000);
        thread = null;
        Status = Off;
    }

    void KillMpv()
    {
        lock (gate)
        {
            Process p = mpv;
            if (p == null) return;
            mpv = null;
            Dispose(p);
        }
    }

    static void Dispose(Process p)
    {
        try { if (!p.HasExited) { p.Kill(); p.WaitForExit(2000); } } catch { }
        try { p.Dispose(); } catch { }
    }

    void Nap(int ms)
    {
        for (int i = 0; i < ms && !stop; i += 50) Thread.Sleep(50);
    }

    void Run(List<Target> targets)
    {
        try { Status = Preparing; Mpv.Ensure(); }
        catch (Exception ex) { Error = "Could not get the video player: " + ex.Message; Status = Off; return; }

        Dictionary<string, int> problems = new Dictionary<string, int>();
        while (!stop)
        {
            foreach (Target t in targets)
            {
                if (stop) break;
                Status = Idle(problems);
                TcpClient c = null;
                try
                {
                    c = Connect(t.Host, t.Port, 1500);
                    if (c == null) continue;
                    lock (gate) { if (stop) { c.Close(); break; } client = c; }
                    c.NoDelay = true;
                    c.ReceiveTimeout = 5000; c.SendTimeout = 5000;
                    NetworkStream ns = c.GetStream();
                    byte[] macKey, pcKey;
                    Handshake(ns, t.Key, out macKey, out pcKey);
                    problems.Remove(t.Host);
                    ConnectedHost = t.Host;
                    c.ReceiveTimeout = 10000; // the sender sends a keep-alive frame every 2 s
                    if (Pump(ns, macKey, pcKey) == UserQuitExitCode) { Status = Off; return; }
                }
                catch (BadCodeException) { problems[t.Host] = BadCode; BadCodeHost = t.Host; }
                catch (VersionMismatchException) { problems[t.Host] = VersionMismatch; BadCodeHost = t.Host; }
                catch (Exception) { }
                finally
                {
                    ConnectedHost = "";
                    lock (gate) { client = null; }
                    if (c != null) try { c.Close(); } catch { }
                    KillMpv();
                }
            }
            if (stop) break;
            Status = Idle(problems);
            Nap(800);
        }
        Status = Off;
    }

    int Idle(Dictionary<string, int> problems)
    {
        int kind;
        if (problems.TryGetValue(BadCodeHost, out kind)) return kind;
        foreach (KeyValuePair<string, int> p in problems) { BadCodeHost = p.Key; return p.Value; }
        return Waiting;
    }

    static TcpClient Connect(string host, int port, int timeoutMs)
    {
        TcpClient c = new TcpClient(AddressFamily.InterNetwork);
        try
        {
            IAsyncResult ar = c.BeginConnect(host, port, null, null);
            if (!ar.AsyncWaitHandle.WaitOne(timeoutMs)) { c.Close(); return null; }
            c.EndConnect(ar);
            return c;
        }
        catch { try { c.Close(); } catch { } return null; }
    }

    static void ReadFull(Stream s, byte[] buf, int count)
    {
        int got = 0;
        while (got < count)
        {
            int n = s.Read(buf, got, count - got);
            if (n <= 0) throw new EndOfStreamException();
            got += n;
        }
    }

    // See docs/PROTOCOL.md. Both sides prove they hold the pairing key, then each direction
    // gets its own key: the Mac encrypts with macKey, this PC with pcKey.
    static void Handshake(Stream s, byte[] key, out byte[] macKey, out byte[] pcKey)
    {
        byte[] nc = new byte[32];
        using (RandomNumberGenerator rng = RandomNumberGenerator.Create()) rng.GetBytes(nc);
        byte[] hello = new byte[36];
        Encoding.ASCII.GetBytes("SLP2").CopyTo(hello, 0);
        nc.CopyTo(hello, 4);
        s.Write(hello, 0, hello.Length);

        // A Mac that speaks another protocol version closes without answering.
        byte[] reply = new byte[64];
        try { ReadFull(s, reply, 64); }
        catch (EndOfStreamException) { throw new VersionMismatchException(); }
        catch (IOException ex)
        {
            SocketException se = ex.InnerException as SocketException;
            if (se != null && se.SocketErrorCode == SocketError.ConnectionReset) throw new VersionMismatchException();
            throw;
        }
        byte[] ns = new byte[32], serverTag = new byte[32];
        Array.Copy(reply, 0, ns, 0, 32);
        Array.Copy(reply, 32, serverTag, 0, 32);
        byte[] expect = Kdf.Hmac(key, Encoding.ASCII.GetBytes("ScreenLend v2 server"), nc, ns);
        if (!Kdf.ConstantTimeEquals(expect, serverTag)) throw new BadCodeException();

        byte[] clientTag = Kdf.Hmac(key, Encoding.ASCII.GetBytes("ScreenLend v2 client"), nc, ns);
        s.Write(clientTag, 0, clientTag.Length);

        byte[] salt = new byte[64];
        nc.CopyTo(salt, 0); ns.CopyTo(salt, 32);
        macKey = Kdf.Hkdf32(key, salt, Encoding.ASCII.GetBytes("ScreenLend v2 mac to pc"));
        pcKey = Kdf.Hkdf32(key, salt, Encoding.ASCII.GetBytes("ScreenLend v2 pc to mac"));
    }

    // Starts mpv on a monitor and makes it the current player. If the user quits it while the
    // stream is idle, the socket read is unblocked. The handler takes no lock: Process raises
    // Exited while holding its own lock, and Stop() disposes the process while holding `gate`.
    Process StartPlayer(int screen)
    {
        Process p = Mpv.Start(screen);
        TcpClient current = client;
        p.Exited += delegate { if (mpv == p && current != null) try { current.Close(); } catch { } };
        bool stopped;
        lock (gate) { stopped = stop; if (!stopped) mpv = p; }
        if (stopped) { Dispose(p); throw new OperationCanceledException(); }
        return p;
    }

    // Tells the Mac which monitors this PC has and which one shows it. Safe from any thread;
    // does nothing when not connected.
    public void SendMonitors()
    {
        lock (sendLock)
        {
            if (sendGcm == null || sendStream == null) return;
            try
            {
                byte[] payload = Monitors.Current(ScreenIndex);
                byte[] plain = new byte[payload.Length + 1];
                plain[0] = TypeMonitors;
                payload.CopyTo(plain, 1);
                byte[] record = new byte[4 + plain.Length + 16];
                byte[] header = new byte[] { (byte)(plain.Length >> 24), (byte)(plain.Length >> 16), (byte)(plain.Length >> 8), (byte)plain.Length };
                byte[] nonce = new byte[12], cipher = new byte[plain.Length], tag = new byte[16];
                for (int i = 0; i < 8; i++) nonce[4 + i] = (byte)(sendCounter >> (56 - 8 * i));
                sendCounter++;
                sendGcm.Encrypt(nonce, header, plain, plain.Length, cipher, tag);
                header.CopyTo(record, 0);
                cipher.CopyTo(record, 4);
                tag.CopyTo(record, 4 + cipher.Length);
                sendStream.Write(record, 0, record.Length);
            }
            catch { } // a dead connection is noticed by the reader
        }
    }

    // Decrypt records until either side ends: video goes to mpv, SHOW moves the picture to
    // another monitor. Returns mpv's exit code, or -1.
    int Pump(NetworkStream ns, byte[] macKey, byte[] pcKey)
    {
        Process p = StartPlayer(ScreenIndex);
        Stream sink = p.StandardInput.BaseStream;
        lock (sendLock) { sendStream = ns; sendGcm = new AesGcm256(pcKey); sendCounter = 0; }
        SendMonitors();
        Status = Connected;

        byte[] header = new byte[4], tag = new byte[16], nonce = new byte[12];
        byte[] cipher = new byte[256 * 1024], plain = new byte[256 * 1024];
        ulong counter = 0;
        try
        {
            using (AesGcm256 gcm = new AesGcm256(macKey))
            {
                while (!stop)
                {
                    ReadFull(ns, header, 4);
                    int len = (header[0] << 24) | (header[1] << 16) | (header[2] << 8) | header[3];
                    if (len < 1 || len > MaxRecord) throw new InvalidDataException("bad record length");
                    if (cipher.Length < len) { cipher = new byte[len + len / 4]; plain = new byte[cipher.Length]; }
                    ReadFull(ns, cipher, len);
                    ReadFull(ns, tag, 16);
                    for (int i = 0; i < 8; i++) nonce[4 + i] = (byte)(counter >> (56 - 8 * i));
                    counter++;
                    if (!gcm.Decrypt(nonce, header, cipher, len, tag, plain)) throw new InvalidDataException("record failed authentication");

                    if (plain[0] == TypeVideo)
                    {
                        sink.Write(plain, 1, len - 1);
                        sink.Flush();
                    }
                    else if (plain[0] == TypeShow && len >= 2)
                    {
                        int want = plain[1];
                        if (want == ScreenIndex || want >= Monitors.Count) continue;
                        if (CanShow != null && !CanShow(want)) continue;
                        // New player first, then drop the old one. The Mac sends a key frame
                        // when it gets the MONITORS record, so the new player syncs on that.
                        Process old = p;
                        p = StartPlayer(want);
                        sink = p.StandardInput.BaseStream;
                        Dispose(old);
                        ScreenIndex = want;
                        SendMonitors();
                    }
                    // any other type: ignored
                }
            }
        }
        catch (Exception) { }
        finally
        {
            lock (sendLock)
            {
                sendStream = null;
                if (sendGcm != null) { try { sendGcm.Dispose(); } catch { } sendGcm = null; }
            }
        }
        try { if (p.WaitForExit(700)) return p.ExitCode; } catch { }
        return -1;
    }
}
