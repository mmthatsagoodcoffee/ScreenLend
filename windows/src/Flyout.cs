// Flyout panel ("Nacht"): the PC's monitors drawn to scale, click one to lend it to a Mac.
// Paired Macs and settings live in the panel itself. Follows the Windows light/dark app theme.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

static class Theme
{
    static bool Flag(string name)
    {
        try
        {
            using (RegistryKey k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"))
            {
                object v = k == null ? null : k.GetValue(name);
                return v is int && (int)v == 1;
            }
        }
        catch { return false; }
    }
    public static bool LightTaskbar() { return Flag("SystemUsesLightTheme"); }
    public static bool LightApps() { return Flag("AppsUseLightTheme"); }
}

sealed class Palette
{
    public Color Bg, Text, Sub, Card, CardBorder, RowHover, Accent, AccentBorder, OnAccent, OnAccentSub;
    public Color DotOn, DotOff, DotBad, ToggleOff;
    public Color PillOkBg, PillOkText, PillWaitBg, PillWaitText, PillOffBg, PillOffText, PillBadBg, PillBadText;

    static Color C(int rgb) { return Color.FromArgb(255, (rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255); }

    public static Palette For(bool light)
    {
        Palette p = new Palette();
        if (light)
        {
            p.Bg = C(0xF6F7FA); p.Text = C(0x14151A); p.Sub = C(0x666A7A);
            p.Card = C(0xFFFFFF); p.CardBorder = C(0xE1E3EC); p.RowHover = C(0xF0F1F6);
            p.Accent = C(0x4F5FF5); p.AccentBorder = C(0x3B49D6); p.OnAccent = C(0xFFFFFF); p.OnAccentSub = C(0xDDE1FF);
            p.DotOn = C(0x1FA35A); p.DotOff = C(0xC9CCD8); p.DotBad = C(0xD64545); p.ToggleOff = C(0xC9CCD8);
            p.PillOkBg = C(0xDDF5E4); p.PillOkText = C(0x17683A);
            p.PillWaitBg = C(0xFBEFD2); p.PillWaitText = C(0x7A5A0C);
            p.PillOffBg = C(0xE9EAF0); p.PillOffText = C(0x666A7A);
            p.PillBadBg = C(0xFBE0E0); p.PillBadText = C(0x9B2C2C);
        }
        else
        {
            p.Bg = C(0x0E0F13); p.Text = C(0xF2F3F7); p.Sub = C(0x8B8FA3);
            p.Card = C(0x17181E); p.CardBorder = C(0x262833); p.RowHover = C(0x1F2129);
            p.Accent = C(0x5B6CFF); p.AccentBorder = C(0x8A96FF); p.OnAccent = C(0x0B0F3A); p.OnAccentSub = C(0x1B2270);
            p.DotOn = C(0x7BE39A); p.DotOff = C(0x3A3D4D); p.DotBad = C(0xF08A8A); p.ToggleOff = C(0x3A3D4D);
            p.PillOkBg = C(0x1B2A1F); p.PillOkText = C(0x7BE39A);
            p.PillWaitBg = C(0x2A2416); p.PillWaitText = C(0xF0C36A);
            p.PillOffBg = C(0x1E2028); p.PillOffText = C(0x8B8FA3);
            p.PillBadBg = C(0x2E1A1A); p.PillBadText = C(0xF08A8A);
        }
        return p;
    }
}

class Flyout : Form
{
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);

    const int HitMac = 200, HitPair = 300, HitAutostart = 301, HitQuit = 302, HitStay = 303;
    const float Pad = 18, RowH = 36, MonTop = 70, MonH = 100, CardTop = 184;

    readonly Tray t;
    float s = 1f;
    readonly List<RectangleF> monRects = new List<RectangleF>();
    readonly List<KeyValuePair<int, RectangleF>> rows = new List<KeyValuePair<int, RectangleF>>();
    List<MacEntry> macs = new List<MacEntry>();
    RectangleF cardRect, quitRect;
    int hover = -1;
    public DateTime HiddenAt = DateTime.MinValue;
    bool? forceLight;

    // Draws the panel into a PNG at 2x, without showing it. Used for the README pictures
    // (ScreenLend.exe --render-panel), together with Tray's sample state.
    public void RenderTo(string path, bool light, List<MacEntry> sampleMacs)
    {
        forceLight = light;
        macs = sampleMacs;
        s = 2f;
        int w = (int)(348 * s), h = (int)((CardTop + (macs.Count + 3) * RowH + 44) * s);
        ClientSize = new Size(w, h);
        using (Bitmap flat = new Bitmap(w, h))
        using (Bitmap rounded = new Bitmap(w, h))
        {
            flat.SetResolution(192, 192);
            using (Graphics g = Graphics.FromImage(flat)) OnPaint(new PaintEventArgs(g, new Rectangle(0, 0, w, h)));
            using (Graphics g = Graphics.FromImage(rounded))
            using (GraphicsPath clip = Art.Rounded(new RectangleF(0, 0, w, h), 9 * s))
            using (TextureBrush tb = new TextureBrush(flat))
            {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                g.FillPath(tb, clip);
            }
            rounded.Save(path, System.Drawing.Imaging.ImageFormat.Png);
        }
    }

    public Flyout(Tray tray)
    {
        t = tray;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        KeyPreview = true;
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    }

    protected override CreateParams CreateParams
    {
        get { CreateParams cp = base.CreateParams; cp.ExStyle |= 0x80; cp.ClassStyle |= 0x20000; return cp; } // toolwindow + drop shadow
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        int round = 2; // DWMWCP_ROUND
        try { DwmSetWindowAttribute(Handle, 33, ref round, 4); } catch { }
    }

    public void ShowNearTray()
    {
        using (Graphics g = CreateGraphics()) s = g.DpiX / 96f;
        macs = Settings.Macs;
        int rowCount = macs.Count + 3;
        float h = CardTop + rowCount * RowH + 44;
        Size = new Size((int)(348 * s), (int)(h * s));
        // Prefer the screen under the cursor, but never open under the lent monitor's
        // fullscreen picture when there is another screen. While only waiting for the Mac nothing
        // covers that monitor, so the panel stays where the click was.
        Screen target = Screen.FromPoint(Cursor.Position);
        Screen[] screens = Screen.AllScreens;
        int under = -1;
        for (int i = 0; i < screens.Length; i++) if (screens[i].DeviceName == target.DeviceName) under = i;
        if (under >= 0 && t.ScreenState(under) == Art.Connected)
            for (int i = screens.Length - 1; i >= 0; i--)
                if (t.ScreenState(i) != Art.Connected) target = screens[i];
        Rectangle wa = target.WorkingArea;
        Location = new Point(wa.Right - Width - (int)(12 * s), wa.Bottom - Height - (int)(12 * s));
        t.RefreshState(false);
        hover = -1;
        Show();
        Activate();
        Invalidate();
    }

    protected override void OnDeactivate(EventArgs e)
    {
        base.OnDeactivate(e);
        HiddenAt = DateTime.UtcNow;
        Hide();
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.KeyCode == Keys.Escape) Hide();
        base.OnKeyDown(e);
    }

    void DoLayout()
    {
        monRects.Clear();
        rows.Clear();
        float W = ClientSize.Width;
        RectangleF area = new RectangleF(Pad * s, MonTop * s, W - 2 * Pad * s, MonH * s);
        Screen[] all = Screen.AllScreens;
        Rectangle u = all[0].Bounds;
        foreach (Screen sc in all) u = Rectangle.Union(u, sc.Bounds);
        float k = Math.Min(area.Width / u.Width, area.Height / u.Height);
        float ox = area.X + (area.Width - u.Width * k) / 2, oy = area.Y + (area.Height - u.Height * k) / 2;
        foreach (Screen sc in all)
        {
            RectangleF r = new RectangleF(ox + (sc.Bounds.X - u.X) * k, oy + (sc.Bounds.Y - u.Y) * k, sc.Bounds.Width * k, sc.Bounds.Height * k);
            r.Inflate(-4 * s, -4 * s);
            monRects.Add(r);
        }

        float y = CardTop * s;
        float x = Pad * s, w = W - 2 * Pad * s;
        for (int i = 0; i < macs.Count; i++) { rows.Add(new KeyValuePair<int, RectangleF>(HitMac + i, new RectangleF(x, y, w, RowH * s))); y += RowH * s; }
        rows.Add(new KeyValuePair<int, RectangleF>(HitPair, new RectangleF(x, y, w, RowH * s))); y += RowH * s;
        rows.Add(new KeyValuePair<int, RectangleF>(HitAutostart, new RectangleF(x, y, w, RowH * s))); y += RowH * s;
        rows.Add(new KeyValuePair<int, RectangleF>(HitStay, new RectangleF(x, y, w, RowH * s))); y += RowH * s;
        cardRect = new RectangleF(x, CardTop * s, w, y - CardTop * s);
        quitRect = new RectangleF(W - Pad * s - 110 * s, y + 10 * s, 110 * s, 22 * s);
    }

    static void Pill(Graphics g, string text, Font f, Color bg, Color fg, float right, float top, float s)
    {
        SizeF sz = g.MeasureString(text, f);
        RectangleF r = new RectangleF(right - sz.Width - 14 * s, top, sz.Width + 14 * s, 22 * s);
        using (GraphicsPath p = Art.Rounded(r, 11 * s))
        using (SolidBrush b = new SolidBrush(bg)) g.FillPath(b, p);
        using (SolidBrush b = new SolidBrush(fg))
        using (StringFormat c = new StringFormat())
        {
            c.Alignment = StringAlignment.Center; c.LineAlignment = StringAlignment.Center;
            g.DrawString(text, f, b, r, c);
        }
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        Palette p = Palette.For(forceLight.HasValue ? forceLight.Value : Theme.LightApps());
        g.Clear(p.Bg);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
        DoLayout();
        float W = ClientSize.Width;
        int state = t.State;
        string connected = t.ConnectedHost;

        using (Font title = new Font("Segoe UI Semibold", 11f))
        using (Font body = new Font("Segoe UI", 9f))
        using (Font small = new Font("Segoe UI", 8.25f))
        using (Font monTitle = new Font("Segoe UI Semibold", 10f))
        using (Font icons = new Font("Segoe MDL2 Assets", 10.5f))
        using (SolidBrush textB = new SolidBrush(p.Text))
        using (SolidBrush subB = new SolidBrush(p.Sub))
        using (StringFormat center = new StringFormat())
        using (StringFormat midLeft = new StringFormat())
        using (StringFormat midRight = new StringFormat())
        {
            center.Alignment = StringAlignment.Center; center.LineAlignment = StringAlignment.Center;
            midLeft.LineAlignment = StringAlignment.Center; midLeft.Trimming = StringTrimming.EllipsisCharacter; midLeft.FormatFlags = StringFormatFlags.NoWrap;
            midRight.LineAlignment = StringAlignment.Center; midRight.Alignment = StringAlignment.Far;

            // header
            g.DrawString("ScreenLend", title, textB, (Pad - 3) * s, 14 * s);
            if (t.Problem) Pill(g, t.ProblemLabel, small, p.PillBadBg, p.PillBadText, W - Pad * s, 15 * s, s);
            else if (state == Art.Connected) Pill(g, "Connected", small, p.PillOkBg, p.PillOkText, W - Pad * s, 15 * s, s);
            else if (state == Art.Waiting) Pill(g, "Waiting", small, p.PillWaitBg, p.PillWaitText, W - Pad * s, 15 * s, s);
            else Pill(g, "Off", small, p.PillOffBg, p.PillOffText, W - Pad * s, 15 * s, s);
            g.DrawString(t.StatusLine, body, subB, new RectangleF((Pad - 2) * s, 40 * s, W - 2 * Pad * s, 20 * s), midLeft);

            // monitors
            Screen[] all = Screen.AllScreens;
            for (int i = 0; i < monRects.Count && i < all.Length; i++)
            {
                RectangleF r = monRects[i];
                int mine = t.ScreenState(i);
                bool active = mine != Art.Off;
                using (GraphicsPath path = Art.Rounded(r, 10 * s))
                {
                    using (SolidBrush fill = new SolidBrush(active ? p.Accent : (hover == i ? p.RowHover : p.Card))) g.FillPath(fill, path);
                    using (Pen pen = new Pen(active ? p.AccentBorder : (hover == i ? p.Accent : p.CardBorder), 1f * s)) g.DrawPath(pen, path);
                    if (active && hover == i) using (SolidBrush hb = new SolidBrush(Color.FromArgb(26, 255, 255, 255))) g.FillPath(hb, path);
                }
                string line1 = active ? "Mac" : "Windows";
                string line2 = active ? (mine == Art.Connected ? "Click to take back" : "Waiting…")
                                      : all[i].Bounds.Width + " × " + all[i].Bounds.Height;
                RectangleF top = new RectangleF(r.X, r.Y + r.Height / 2 - 19 * s, r.Width, 20 * s);
                RectangleF bottom = new RectangleF(r.X, r.Y + r.Height / 2 + 1 * s, r.Width, 16 * s);
                using (SolidBrush b1 = new SolidBrush(active ? p.OnAccent : p.Text))
                using (SolidBrush b2 = new SolidBrush(active ? p.OnAccentSub : p.Sub))
                {
                    g.DrawString(line1, monTitle, b1, top, center);
                    g.DrawString(line2, small, b2, bottom, center);
                }
            }

            // settings card
            using (GraphicsPath card = Art.Rounded(cardRect, 10 * s))
            {
                using (SolidBrush cb = new SolidBrush(p.Card)) g.FillPath(cb, card);
                Region oldClip = g.Clip;
                g.SetClip(card, CombineMode.Intersect);
                for (int i = 0; i < rows.Count; i++)
                {
                    int id = rows[i].Key;
                    RectangleF r = rows[i].Value;
                    if (hover == id) using (SolidBrush hb = new SolidBrush(p.RowHover)) g.FillRectangle(hb, r);
                    if (i > 0) using (Pen sep = new Pen(p.CardBorder, 1f)) g.DrawLine(sep, r.X + 12 * s, r.Y, r.Right - 12 * s, r.Y);

                    RectangleF icon = new RectangleF(r.X + 8 * s, r.Y, 26 * s, r.Height);
                    RectangleF label = new RectangleF(r.X + 36 * s, r.Y, r.Width - 80 * s, r.Height);
                    if (id >= HitMac && id < HitPair)
                    {
                        string host = macs[id - HitMac].Host;
                        g.DrawString("", icons, subB, icon, center);
                        g.DrawString(host, body, textB, label, midLeft);
                        Color dot = (connected == host && state == Art.Connected) ? p.DotOn
                                  : (t.Problem && t.BadCodeHost == host ? p.DotBad : p.DotOff);
                        using (SolidBrush db = new SolidBrush(dot)) g.FillEllipse(db, r.Right - 22 * s, r.Y + r.Height / 2 - 4 * s, 8 * s, 8 * s);
                    }
                    else if (id == HitPair)
                    {
                        g.DrawString("", icons, subB, icon, center);
                        g.DrawString(macs.Count == 0 ? "Pair a Mac" : "Pair another Mac", body, subB, label, midLeft);
                    }
                    else if (id == HitAutostart || id == HitStay)
                    {
                        bool stay = id == HitStay;
                        g.DrawString(stay ? "" : "", icons, subB, icon, center);
                        g.DrawString(stay ? "Stay available to the Mac" : "Start with Windows", body, subB, label, midLeft);
                        bool on = stay ? t.StayAvailable : t.Autostart;
                        RectangleF track = new RectangleF(r.Right - 44 * s, r.Y + r.Height / 2 - 9 * s, 32 * s, 18 * s);
                        using (GraphicsPath tp = Art.Rounded(track, 9 * s))
                        using (SolidBrush tb = new SolidBrush(on ? p.Accent : p.ToggleOff)) g.FillPath(tb, tp);
                        float knobX = on ? track.Right - 16 * s : track.X + 2 * s;
                        using (SolidBrush kb = new SolidBrush(Color.White)) g.FillEllipse(kb, knobX, track.Y + 2 * s, 14 * s, 14 * s);
                    }
                }
                g.Clip = oldClip;
                using (Pen bp = new Pen(p.CardBorder, 1f * s)) g.DrawPath(bp, card);
            }

            using (Font quitFont = new Font(small, hover == HitQuit ? FontStyle.Underline : FontStyle.Regular))
                g.DrawString("Quit ScreenLend", quitFont, subB, quitRect, midRight);
            if (state != Art.Off)
                g.DrawString("Ctrl+Alt+Q takes it back", small, subB,
                    new RectangleF((Pad - 2) * s, quitRect.Y, quitRect.X - Pad * s, quitRect.Height), midLeft);
        }
    }

    int HitTest(Point pt)
    {
        for (int i = 0; i < monRects.Count; i++) if (monRects[i].Contains(pt)) return i;
        foreach (KeyValuePair<int, RectangleF> r in rows) if (r.Value.Contains(pt)) return r.Key;
        if (quitRect.Contains(pt)) return HitQuit;
        return -1;
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        int h = HitTest(e.Location);
        if (h != hover) { hover = h; Cursor = h >= 0 ? Cursors.Hand : Cursors.Default; Invalidate(); }
        base.OnMouseMove(e);
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        if (hover != -1) { hover = -1; Invalidate(); }
        base.OnMouseLeave(e);
    }

    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        if (e.Button != MouseButtons.Left) return;
        int h = HitTest(e.Location);
        if (h < 0) return;
        if (h == HitQuit) { t.Quit(); return; }
        if (h == HitAutostart) { t.Autostart = !t.Autostart; Invalidate(); return; }
        if (h == HitStay) { t.StayAvailable = !t.StayAvailable; Invalidate(); return; }
        if (h == HitPair) { t.PromptSetup(null); return; }
        if (h >= HitMac) { t.PromptSetup(macs[h - HitMac].Host); return; }
        if (t.ScreenState(h) != Art.Off) t.StopScreen(h); else t.Start(h);
        Invalidate();
    }
}
