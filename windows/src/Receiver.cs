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
    public static readonly string Dir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScreenLend");
    static readonly string MacsFile = Path.Combine(Dir, "macs.bin");
    public const int DefaultPort = 48100;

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
    public static readonly string Folder = Path.Combine(Settings.Dir, "mpv");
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
        File.WriteAllText(conf, InputConf);
        List<string> a = new List<string>(new string[] {
            "--no-config", "--profile=low-latency", "--untimed", "--no-cache",
            "--stream-buffer-size=4k", "--demuxer-readahead-secs=0", "--demuxer-max-bytes=64KiB", "--demuxer-max-back-bytes=0",
            "--demuxer-lavf-format=hevc",
            "--demuxer-lavf-o=probesize=4096,analyzeduration=0,fflags=nobuffer+flush_packets",
            "--vo=gpu", "--gpu-dumb-mode=yes", "--dither-depth=no", "--swapchain-depth=2", "--video-latency-hacks=yes",
            "--no-osc", "--no-osd-bar", "--no-input-default-bindings", "\"--input-conf=" + conf + "\"",
            "--cursor-autohide=always", "--background-color=#000000", "--title=ScreenLend",
            "--msg-level=all=info", "\"--log-file=" + Path.Combine(Settings.Dir, "mpv.log") + "\"",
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

sealed class BadCodeException : Exception { }

sealed class Target
{
    public string Host; public int Port; public byte[] Key;
    public Target(string host, int port, byte[] key) { Host = host; Port = port; Key = key; }
}

sealed class Receiver
{
    public const int Off = 0, Waiting = 1, Connected = 2, BadCode = 3, Preparing = 4;
    public const int UserQuitExitCode = 42;
    const int MaxRecord = 8 << 20;

    public volatile int Status = Off;
    public volatile string Error = "";
    public volatile string ConnectedHost = "";
    public volatile string BadCodeHost = "";

    readonly object gate = new object();
    Thread thread;
    volatile bool stop;
    TcpClient client;
    Process mpv;

    public bool Running { get { Thread t = thread; return t != null && t.IsAlive; } }

    // Tries each paired Mac in turn and shows whichever one is sending.
    public void Start(List<Target> targets, int screen)
    {
        Stop();
        stop = false;
        Error = "";
        Status = Waiting;
        thread = new Thread(delegate() { Run(targets, screen); });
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
            if (mpv == null) return;
            try { if (!mpv.HasExited) { mpv.Kill(); mpv.WaitForExit(2000); } } catch { }
            try { mpv.Dispose(); } catch { }
            mpv = null;
        }
    }

    void Nap(int ms)
    {
        for (int i = 0; i < ms && !stop; i += 50) Thread.Sleep(50);
    }

    void Run(List<Target> targets, int screen)
    {
        try { Status = Preparing; Mpv.Ensure(); }
        catch (Exception ex) { Error = "Could not get the video player: " + ex.Message; Status = Off; return; }

        List<string> bad = new List<string>();
        while (!stop)
        {
            foreach (Target t in targets)
            {
                if (stop) break;
                Status = bad.Count > 0 ? BadCode : Waiting;
                TcpClient c = null;
                try
                {
                    c = Connect(t.Host, t.Port, 1500);
                    if (c == null) continue;
                    lock (gate) { if (stop) { c.Close(); break; } client = c; }
                    c.NoDelay = true;
                    c.ReceiveTimeout = 5000; c.SendTimeout = 5000;
                    NetworkStream ns = c.GetStream();
                    byte[] streamKey = Handshake(ns, t.Key);
                    bad.Remove(t.Host);
                    ConnectedHost = t.Host;
                    c.ReceiveTimeout = 10000; // the sender sends a keep-alive frame every 2 s
                    if (Pump(ns, streamKey, screen) == UserQuitExitCode) { Status = Off; return; }
                }
                catch (BadCodeException) { if (!bad.Contains(t.Host)) bad.Add(t.Host); BadCodeHost = t.Host; }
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
            Status = bad.Count > 0 ? BadCode : Waiting;
            Nap(800);
        }
        Status = Off;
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

    // See docs/PROTOCOL.md. Both sides prove they hold the pairing key; returns the stream key.
    static byte[] Handshake(Stream s, byte[] key)
    {
        byte[] nc = new byte[32];
        using (RandomNumberGenerator rng = RandomNumberGenerator.Create()) rng.GetBytes(nc);
        byte[] hello = new byte[36];
        Encoding.ASCII.GetBytes("SLP1").CopyTo(hello, 0);
        nc.CopyTo(hello, 4);
        s.Write(hello, 0, hello.Length);

        byte[] reply = new byte[64];
        ReadFull(s, reply, 64);
        byte[] ns = new byte[32], serverTag = new byte[32];
        Array.Copy(reply, 0, ns, 0, 32);
        Array.Copy(reply, 32, serverTag, 0, 32);
        byte[] expect = Kdf.Hmac(key, Encoding.ASCII.GetBytes("ScreenLend v1 server"), nc, ns);
        if (!Kdf.ConstantTimeEquals(expect, serverTag)) throw new BadCodeException();

        byte[] clientTag = Kdf.Hmac(key, Encoding.ASCII.GetBytes("ScreenLend v1 client"), nc, ns);
        s.Write(clientTag, 0, clientTag.Length);

        byte[] salt = new byte[64];
        nc.CopyTo(salt, 0); ns.CopyTo(salt, 32);
        return Kdf.Hkdf32(key, salt, Encoding.ASCII.GetBytes("ScreenLend v1 stream"));
    }

    // Decrypt records into mpv until either side ends. Returns mpv's exit code, or -1.
    int Pump(NetworkStream ns, byte[] streamKey, int screen)
    {
        Process p = Mpv.Start(screen);
        lock (gate) { mpv = p; }
        // If the user quits mpv while the stream is idle, unblock the socket read.
        // No lock here: Process raises Exited while holding its own lock, and Stop() disposes
        // the process while holding `gate`, so taking `gate` in this handler deadlocks.
        TcpClient current = client;
        p.Exited += delegate { if (current != null) try { current.Close(); } catch { } };
        Stream sink = p.StandardInput.BaseStream;
        Status = Connected;

        byte[] header = new byte[4], tag = new byte[16], nonce = new byte[12];
        byte[] cipher = new byte[256 * 1024], plain = new byte[256 * 1024];
        ulong counter = 0;
        try
        {
            using (AesGcm256 gcm = new AesGcm256(streamKey))
            {
                while (!stop)
                {
                    ReadFull(ns, header, 4);
                    int len = (header[0] << 24) | (header[1] << 16) | (header[2] << 8) | header[3];
                    if (len <= 0 || len > MaxRecord) throw new InvalidDataException("bad record length");
                    if (cipher.Length < len) { cipher = new byte[len + len / 4]; plain = new byte[cipher.Length]; }
                    ReadFull(ns, cipher, len);
                    ReadFull(ns, tag, 16);
                    for (int i = 0; i < 8; i++) nonce[4 + i] = (byte)(counter >> (56 - 8 * i));
                    counter++;
                    if (!gcm.Decrypt(nonce, header, cipher, len, tag, plain)) throw new InvalidDataException("record failed authentication");
                    sink.Write(plain, 0, len);
                    sink.Flush();
                }
            }
        }
        catch (Exception) { }
        try { if (p.WaitForExit(700)) return p.ExitCode; } catch { }
        return -1;
    }
}
