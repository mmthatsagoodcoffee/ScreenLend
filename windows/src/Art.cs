// Artwork: one monitor glyph, drawn on a 16-unit grid and supersampled.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;

static class Art
{
    public const int Off = 0, Waiting = 1, Connected = 2;
    public static readonly Color GradA = Color.FromArgb(46, 120, 255);
    public static readonly Color GradB = Color.FromArgb(150, 84, 255);

    public static GraphicsPath Rounded(RectangleF r, float rad)
    {
        float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
        GraphicsPath p = new GraphicsPath();
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    // bezel/stand: colours of the hardware. state: what the screen shows.
    static void Draw(Graphics g, float size, int state, Color bezelTop, Color bezelBottom, Color stand, bool gloss)
    {
        float u = size / 16f;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.PixelOffsetMode = PixelOffsetMode.HighQuality;

        RectangleF body = new RectangleF(0.8f * u, 1.6f * u, 14.4f * u, 10.2f * u);
        RectangleF screen = new RectangleF(2.1f * u, 2.9f * u, 11.8f * u, 7.6f * u);

        // stand first, the body overlaps its top
        using (SolidBrush sb = new SolidBrush(stand))
        {
            g.FillPolygon(sb, new PointF[] {
                new PointF(6.7f * u, 11.4f * u), new PointF(9.3f * u, 11.4f * u),
                new PointF(9.8f * u, 13.5f * u), new PointF(6.2f * u, 13.5f * u) });
            using (GraphicsPath basePath = Rounded(new RectangleF(4.2f * u, 13.1f * u, 7.6f * u, 1.5f * u), 0.75f * u))
                g.FillPath(sb, basePath);
        }

        using (GraphicsPath bp = Rounded(body, 2.3f * u))
        using (LinearGradientBrush bb = new LinearGradientBrush(new RectangleF(body.X, body.Y - 1, body.Width, body.Height + 2), bezelTop, bezelBottom, 90f))
            g.FillPath(bb, bp);

        using (GraphicsPath sp = Rounded(screen, 1.15f * u))
        {
            // punch the screen out, then light it according to state
            g.CompositingMode = CompositingMode.SourceCopy;
            using (SolidBrush clear = new SolidBrush(Color.Transparent)) g.FillPath(clear, sp);
            g.CompositingMode = CompositingMode.SourceOver;
            if (state != Off)
            {
                int a = state == Connected ? 255 : 110;
                RectangleF gr = new RectangleF(screen.X - 1, screen.Y - 1, screen.Width + 2, screen.Height + 2);
                using (LinearGradientBrush sb = new LinearGradientBrush(gr, Color.FromArgb(a, GradA), Color.FromArgb(a, GradB), 35f))
                    g.FillPath(sb, sp);
                if (gloss && state == Connected)
                {
                    Region old = g.Clip;
                    g.SetClip(sp);
                    using (SolidBrush hi = new SolidBrush(Color.FromArgb(46, 255, 255, 255)))
                        g.FillPolygon(hi, new PointF[] {
                            new PointF(screen.X, screen.Y), new PointF(screen.X + screen.Width * 0.62f, screen.Y),
                            new PointF(screen.X + screen.Width * 0.30f, screen.Bottom), new PointF(screen.X, screen.Bottom) });
                    g.Clip = old;
                }
            }
        }
    }

    static Bitmap Render(int size, int state, Color bezelTop, Color bezelBottom, Color stand, bool gloss)
    {
        int ss = size >= 128 ? 2 : 4;
        using (Bitmap big = new Bitmap(size * ss, size * ss, PixelFormat.Format32bppArgb))
        {
            using (Graphics g = Graphics.FromImage(big)) { g.Clear(Color.Transparent); Draw(g, size * ss, state, bezelTop, bezelBottom, stand, gloss); }
            Bitmap small = new Bitmap(size, size, PixelFormat.Format32bppArgb);
            using (Graphics g = Graphics.FromImage(small))
            {
                g.Clear(Color.Transparent);
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.CompositingQuality = CompositingQuality.HighQuality;
                using (ImageAttributes ia = new ImageAttributes())
                {
                    ia.SetWrapMode(WrapMode.TileFlipXY);
                    g.DrawImage(big, new Rectangle(0, 0, size, size), 0, 0, big.Width, big.Height, GraphicsUnit.Pixel, ia);
                }
            }
            return small;
        }
    }

    // Tray: hardware follows the taskbar theme so it reads on light and dark.
    public static Bitmap TrayBitmap(int size, int state, bool lightTaskbar)
    {
        Color top = lightTaskbar ? Color.FromArgb(58, 64, 82) : Color.FromArgb(255, 255, 255);
        Color bottom = lightTaskbar ? Color.FromArgb(30, 34, 46) : Color.FromArgb(226, 230, 238);
        Color stand = lightTaskbar ? Color.FromArgb(120, 128, 146) : Color.FromArgb(176, 184, 198);
        return Render(size, state, top, bottom, stand, size >= 24);
    }

    // App icon: always lit, slate hardware that reads on any background.
    public static Bitmap AppBitmap(int size)
    {
        return Render(size, Connected, Color.FromArgb(70, 78, 100), Color.FromArgb(34, 38, 52), Color.FromArgb(150, 158, 176), size >= 24);
    }

    public static void WritePng(string path, int size)
    {
        using (Bitmap b = AppBitmap(size)) b.Save(path, ImageFormat.Png);
    }

    public static void WriteIco(string path)
    {
        int[] sizes = new int[] { 16, 20, 24, 32, 40, 48, 64, 128, 256 };
        List<byte[]> pngs = new List<byte[]>();
        foreach (int s in sizes)
            using (Bitmap b = AppBitmap(s))
            using (MemoryStream ms = new MemoryStream()) { b.Save(ms, ImageFormat.Png); pngs.Add(ms.ToArray()); }
        using (FileStream fs = File.Create(path))
        using (BinaryWriter w = new BinaryWriter(fs))
        {
            w.Write((ushort)0); w.Write((ushort)1); w.Write((ushort)sizes.Length);
            int offset = 6 + 16 * sizes.Length;
            for (int i = 0; i < sizes.Length; i++)
            {
                w.Write((byte)(sizes[i] >= 256 ? 0 : sizes[i])); w.Write((byte)(sizes[i] >= 256 ? 0 : sizes[i]));
                w.Write((byte)0); w.Write((byte)0); w.Write((ushort)1); w.Write((ushort)32);
                w.Write((uint)pngs[i].Length); w.Write((uint)offset);
                offset += pngs[i].Length;
            }
            foreach (byte[] p in pngs) w.Write(p);
        }
    }
}
