// Flyout panel: the PC's monitors drawn to scale; click one to lend it to the Mac.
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

// ---------------------------------------------------------------------------
// Flyout: the PC's monitors drawn to scale; click one to hand it to the Mac.
// ---------------------------------------------------------------------------
class Flyout : Form
{
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);

    const int HoverAddr = 100, HoverGear = 101;
    readonly Tray t;
    float s = 1f;
    readonly List<RectangleF> monRects = new List<RectangleF>();
    RectangleF addrRect, gearRect;
    int hover = -1;
    public DateTime HiddenAt = DateTime.MinValue;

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
        Size = new Size((int)(348 * s), (int)(238 * s));
        Rectangle wa = Screen.FromPoint(Cursor.Position).WorkingArea;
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

    void Layout2()
    {
        monRects.Clear();
        float W = ClientSize.Width, H = ClientSize.Height;
        RectangleF area = new RectangleF(16 * s, 66 * s, W - 32 * s, 112 * s);
        Screen[] all = Screen.AllScreens;
        Rectangle u = all[0].Bounds;
        foreach (Screen sc in all) u = Rectangle.Union(u, sc.Bounds);
        float k = Math.Min(area.Width / u.Width, area.Height / u.Height);
        float ox = area.X + (area.Width - u.Width * k) / 2, oy = area.Y + (area.Height - u.Height * k) / 2;
        foreach (Screen sc in all)
        {
            RectangleF r = new RectangleF(ox + (sc.Bounds.X - u.X) * k, oy + (sc.Bounds.Y - u.Y) * k, sc.Bounds.Width * k, sc.Bounds.Height * k);
            r.Inflate(-3 * s, -3 * s);
            monRects.Add(r);
        }
        gearRect = new RectangleF(W - 16 * s - 30 * s, H - 44 * s + 7 * s, 30 * s, 30 * s);
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        bool light = Theme.LightApps();
        Color bg = light ? Color.FromArgb(249, 249, 249) : Color.FromArgb(32, 32, 32);
        Color text = light ? Color.FromArgb(27, 27, 27) : Color.White;
        Color sub = light ? Color.FromArgb(96, 96, 96) : Color.FromArgb(170, 170, 170);
        Color card = light ? Color.White : Color.FromArgb(43, 43, 43);
        Color cardHover = light ? Color.FromArgb(238, 243, 255) : Color.FromArgb(52, 58, 74);
        Color border = light ? Color.FromArgb(214, 214, 214) : Color.FromArgb(62, 62, 62);
        Color sep = light ? Color.FromArgb(229, 229, 229) : Color.FromArgb(52, 52, 52);

        g.Clear(bg);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
        g.TextRenderingHint = TextRenderingHint.ClearTypeGridFit;
        Layout2();
        float W = ClientSize.Width, H = ClientSize.Height;
        int state = t.State;

        using (Font title = new Font("Segoe UI Semibold", 11.5f))
        using (Font body = new Font("Segoe UI", 9f))
        using (Font monTitle = new Font("Segoe UI Semibold", 10f))
        using (Font monSub = new Font("Segoe UI", 8f))
        using (SolidBrush textB = new SolidBrush(text))
        using (SolidBrush subB = new SolidBrush(sub))
        {
            // header
            g.DrawString("ScreenLend", title, textB, 14 * s, 12 * s);
            Color dot = t.Problem ? Color.FromArgb(232, 72, 72)
                : (state == Art.Connected ? Color.FromArgb(46, 189, 89) : (state == Art.Waiting ? Color.FromArgb(245, 166, 35) : Color.FromArgb(154, 154, 154)));
            using (SolidBrush db = new SolidBrush(dot)) g.FillEllipse(db, 17 * s, 43 * s, 8 * s, 8 * s);
            string status = t.StatusLine;
            g.DrawString(status, body, subB, 29 * s, 38 * s);

            // monitors
            StringFormat center = new StringFormat();
            center.Alignment = StringAlignment.Center; center.LineAlignment = StringAlignment.Center;
            Screen[] all = Screen.AllScreens;
            for (int i = 0; i < monRects.Count; i++)
            {
                RectangleF r = monRects[i];
                bool active = state != Art.Off && i == t.ActiveScreen;
                using (GraphicsPath p = Art.Rounded(r, 7 * s))
                {
                    if (active)
                    {
                        using (LinearGradientBrush gb = new LinearGradientBrush(RectangleF.Inflate(r, 1, 1), Art.GradA, Art.GradB, 35f)) g.FillPath(gb, p);
                        if (hover == i) using (SolidBrush hb = new SolidBrush(Color.FromArgb(28, 255, 255, 255))) g.FillPath(hb, p);
                    }
                    else
                    {
                        using (SolidBrush cb = new SolidBrush(hover == i ? cardHover : card)) g.FillPath(cb, p);
                        using (Pen bp = new Pen(hover == i ? Art.GradA : border, 1f * s)) g.DrawPath(bp, p);
                    }
                }
                RectangleF top = new RectangleF(r.X, r.Y + r.Height / 2 - 19 * s, r.Width, 20 * s);
                RectangleF bottom = new RectangleF(r.X, r.Y + r.Height / 2 + 1 * s, r.Width, 16 * s);
                string line1 = active ? "Mac" : "Windows";
                string line2 = active ? (state == Art.Connected ? "Click to hand back" : "Waiting…")
                                      : all[i].Bounds.Width + " × " + all[i].Bounds.Height;
                using (SolidBrush b1 = new SolidBrush(active ? Color.White : text))
                using (SolidBrush b2 = new SolidBrush(active ? Color.FromArgb(225, 255, 255, 255) : sub))
                {
                    g.DrawString(line1, monTitle, b1, top, center);
                    g.DrawString(line2, monSub, b2, bottom, center);
                }
            }

            // footer
            using (Pen sp = new Pen(sep, 1f)) g.DrawLine(sp, 0, H - 44 * s, W, H - 44 * s);
            string addr = t.FooterText;
            SizeF asz = g.MeasureString(addr, body);
            addrRect = new RectangleF(14 * s, H - 44 * s + (44 * s - asz.Height) / 2, asz.Width, asz.Height);
            using (Font ul = new Font(body, hover == HoverAddr ? FontStyle.Underline : FontStyle.Regular))
                g.DrawString(addr, ul, hover == HoverAddr ? textB : subB, addrRect.Location);

            if (hover == HoverGear)
                using (GraphicsPath gp = Art.Rounded(gearRect, 5 * s))
                using (SolidBrush hb = new SolidBrush(light ? Color.FromArgb(234, 234, 234) : Color.FromArgb(58, 58, 58))) g.FillPath(hb, gp);
            using (Font icons = new Font("Segoe MDL2 Assets", 11f))
                g.DrawString("", icons, subB, gearRect, center);
        }
    }

    int HitTest(Point p)
    {
        for (int i = 0; i < monRects.Count; i++) if (monRects[i].Contains(p)) return i;
        if (addrRect.Contains(p)) return HoverAddr;
        if (gearRect.Contains(p)) return HoverGear;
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
        if (h == HoverAddr) { t.FooterClick(this, new Point((int)addrRect.X, (int)addrRect.Bottom)); return; }
        if (h == HoverGear) { t.ShowSettingsMenu(this, new Point((int)gearRect.X, (int)gearRect.Bottom)); return; }
        if (h < 0) return;
        if (t.State != Art.Off && t.ActiveScreen == h) t.Stop(); else t.Start(h);
        Invalidate();
    }
}
