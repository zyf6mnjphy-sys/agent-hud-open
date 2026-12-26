using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Drawing.Text;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// A nonactivating, per-pixel-alpha status strip. Each provider is a separate
// popup anchor, even when the display scale is fractional or a monitor is left
// of the primary screen.
internal sealed class Capsule : Form
{
    readonly Options options;
    readonly Action<string> fallback;
    readonly float scale;
    Provider[] groups = new Provider[0];
    Rectangle[] slots = new Rectangle[0];
    int hot = -1;
    Point start, origin;
    bool tracking, dragging, compact, loading;
    static readonly Color Green = Color.FromArgb(89,219,174);
    static readonly Color Dim = Color.FromArgb(152,155,167);
    // The bundled transparent monochrome icons need a contrasting surface.
    static readonly string[] DarkLogos = {
        "codex","cline","copilot","goose","grok","hermes","kilocode","opencode",
        "pi","qoder","roo-code","trae","xiaomimimo","zcode"
    };

    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams
    {
        get
        {
            var p = base.CreateParams;
            p.ExStyle |= 0x80000 | 0x08000000 | 0x80; // layered, no-activate, tool window
            return p;
        }
    }

    public Capsule(Options preferences, float scale, Action<string> onOpen)
    {
        options = preferences;
        fallback = onOpen;
        this.scale = scale;
        AutoScaleMode = AutoScaleMode.None;
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        Text = "SwiftHUD  ·  悬浮状态条";
        AccessibleRole = AccessibleRole.StatusBar;
    }

    int Px(float n) { return (int)Math.Round(n * scale); }

    static Point Fit(Rectangle area, Point at, Size size)
    {
        return new Point(Math.Max(area.Left, Math.Min(area.Right-size.Width,at.X)),
                         Math.Max(area.Top, Math.Min(area.Bottom-size.Height,at.Y)));
    }

    public void UpdateData(Provider[] providers, bool waiting)
    {
        loading = waiting;
        if (!options.Floating)
        {
            tracking = dragging = false;
            hot = -1;
            Hide();
            return;
        }
        groups = providers.Where(p => p.Windows.Length > 0).ToArray();
        var area = Screen.FromPoint(new Point(options.X ?? 0, options.Y ?? 0)).WorkingArea;
        // Allow one uninterrupted horizontal row on small displays whenever
        // possible. Wrap only if even the compact cells cannot all fit.
        compact = options.Compact || Px(26 + 108 * groups.Length) > area.Width;
        int cell = compact ? 68 : 108;
        int height = compact ? 32 : 40;
        int columns = Math.Max(1, Math.Min(groups.Length, (area.Width-Px(26)) / Px(cell)));
        int rows = Math.Max(1, (groups.Length+columns-1) / columns);
        var size = new Size(Px(26 + (groups.Length == 0 ? 87 : columns * cell)), Px(rows * height));
        var target = new Point(options.X ?? area.Right-size.Width-Px(18), options.Y ?? area.Top+Px(18));
        if (tracking) target = Location;
        else target = Fit(area,target,size);
        Bounds = new Rectangle(target,size);

        slots = new Rectangle[groups.Length];
        for (int i = 0; i < slots.Length; ++i)
        {
            int x = 19 + i % columns * cell, y = i / columns * height;
            slots[i] = Rectangle.FromLTRB(Px(x),Px(y),Px(x+cell),Px(y+height));
        }
        if (!tracking) hot = Hit(PointToClient(Cursor.Position));
        AccessibleName = "SwiftHUD  " + (options.Remaining ? "剩余 " : "已用 ") +
            String.Join("  ",groups.Select(p => p.Title + " " + Provider.Percent(p.Primary,options.Remaining)));
        Present();
        if (!Visible) Desk.Present(this,false);
    }

    void Label(Graphics g, string text, float x, float center, float width, float pixels,
               Color color, bool right = false)
    {
        using (var font = new Font("Segoe UI Semibold",pixels,FontStyle.Regular,GraphicsUnit.Pixel))
        using (var brush = new SolidBrush(color))
        using (var format = new StringFormat(StringFormat.GenericTypographic))
        {
            format.FormatFlags = StringFormatFlags.NoWrap;
            format.Alignment = right ? StringAlignment.Far : StringAlignment.Near;
            format.LineAlignment = StringAlignment.Center;
            format.Trimming = StringTrimming.EllipsisCharacter;
            g.DrawString(text,font,brush,new RectangleF(x,center-11,width,22),format);
        }
    }

    void Slot(Graphics g, int index)
    {
        var p = groups[index];
        var w = p.Primary;
        int x = (int)Math.Round(slots[index].Left / scale);
        int y = (int)Math.Round(slots[index].Top / scale);
        int width = compact ? 68 : 108, h = compact ? 32 : 40;
        int center = y + h/2;
        if (index == hot && !dragging)
            Ui.Box(g,x+1,y+4,width-2,h-8,Color.FromArgb(24,Color.White),compact ? 11 : 10);
        if (x != 19 && hot != index && hot != index-1)
            using (var line = new Pen(Color.FromArgb(32,Color.White),1/scale))
                g.DrawLine(line,x,center-7,x,center+7);

        int side = compact ? 16 : 20, left = x + (compact ? 7 : 9);
        if (DarkLogos.Contains(p.Id))
        {
            Ui.Box(g,left,center-side/2,side,side,Color.FromArgb(244,245,249),side/3);
            side -= 4; left += 2;
        }
        Ui.Logo(g,p,left,center-side/2,side);

        Color tone = Dashboard.Hue(w);
        double value = w.usedPercent.HasValue ? Provider.Value(w.usedPercent.Value,options.Remaining) : 0;
        string percent = w.usedPercent.HasValue ? Math.Round(value,MidpointRounding.AwayFromZero) + "%" : "—";
        if (compact)
        {
            Label(g,percent,x+25,center-0.5f,36,12,tone,true);
            return;
        }

        string period = Provider.Short(w);
        Label(g,period,x+37,center-4,24,11,Color.FromArgb(194,197,208));
        Label(g,percent,x+60,center-4,38,13,tone,true);
        const int track = 61;
        using (var path = TrayPanel.Round(x+37,center+6,track,3,1.5f))
        using (var brush = new SolidBrush(Color.FromArgb(49,Color.White))) g.FillPath(brush,path);
        if (value > 0)
            using (var path = TrayPanel.Round(x+37,center+6,Math.Max(2,track*(float)value/100),3,1.5f))
            using (var brush = new SolidBrush(tone)) g.FillPath(brush,path);
    }

    void Render(Graphics g)
    {
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
        g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
        g.ScaleTransform(scale,scale);
        float w = Width/scale, h = Height/scale, edge = 0.6f/scale;
        using (var path = TrayPanel.Round(edge,edge,w-2*edge,h-2*edge,compact ? 16 : 19))
        using (var background = new LinearGradientBrush(new PointF(0,0),new PointF(0,h),
            Color.FromArgb(42,43,49),Color.FromArgb(35,36,41)))
        using (var pen = new Pen(Color.FromArgb(54,Color.White),1/scale))
        {
            g.FillPath(background,path);
            g.DrawPath(pen,path);
        }
        bool active = groups.Any(p => p.Sessions != null && p.Active > 0);
        using (var brush = new SolidBrush(active ? Green : Color.FromArgb(143,146,157)))
        {
            for (int i=-1; i<=1; ++i)
                g.FillEllipse(brush,12,h/2+i*4-1.1f,2.2f,2.2f);
        }
        if (groups.Length == 0) Label(g,loading ? "读取额度中…" : "暂无额度",28,h/2,76,12,Dim);
        for (int i=0; i<groups.Length; ++i) Slot(g,i);
    }

    // UpdateLayeredWindow keeps the curved edge smooth without a colour key.
    // Every temporary GDI handle is released after Windows has copied the DIB.
    void Present()
    {
        using (var bitmap = new Bitmap(Width,Height,PixelFormat.Format32bppPArgb))
        {
            using (var g = Graphics.FromImage(bitmap)) Render(g);
            var position = Location;
            var size = Size;
            var source = Point.Empty;
            var blend = new Blend { ConstantAlpha = (byte)Math.Round(Math.Min(100,Math.Max(45,options.Opacity))*2.55),
                                    AlphaFormat = 1 };
            IntPtr dc = CreateCompatibleDC(IntPtr.Zero), hb = IntPtr.Zero, old = IntPtr.Zero;
            try
            {
                hb = bitmap.GetHbitmap(Color.FromArgb(0));
                old = SelectObject(dc,hb);
                if (!UpdateLayeredWindow(Handle,IntPtr.Zero,ref position,ref size,dc,ref source,0,ref blend,2))
                    throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            }
            finally
            {
                if (old != IntPtr.Zero) SelectObject(dc,old);
                if (hb != IntPtr.Zero) DeleteObject(hb);
                if (dc != IntPtr.Zero) DeleteDC(dc);
            }
        }
    }

    int Hit(Point pt)
    {
        for (int i=0; i<slots.Length; ++i) if (slots[i].Contains(pt)) return i;
        return -1;
    }

    void Popup(int at, bool open)
    {
        string id = at < 0 ? null : groups[at].Id;
        Rectangle anchor = at < 0 ? Bounds : RectangleToScreen(slots[at]);
        if (ToolBridge.Popup != null)
        {
            if (open) ToolBridge.Popup.Open(id,anchor);
            else ToolBridge.Popup.Hover(id,anchor);
        }
        else if (open)
        {
            if (id == null) ToolBridge.Show();
            else fallback(id);
        }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left)
        {
            start = Cursor.Position;
            origin = Location;
            tracking = true;
            dragging = false;
            Capture = true;
        }
        base.OnMouseDown(e);
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (tracking && (e.Button & MouseButtons.Left) != 0)
        {
            var delta = Cursor.Position - new Size(start);
            if (!dragging && Math.Abs(delta.X)+Math.Abs(delta.Y) >= Px(4))
            {
                dragging = true;
                Cursor = Cursors.SizeAll;
                hot = -1;
                Present();
            }
            if (dragging) Location = origin+new Size(delta);
        }
        else if (e.Button == MouseButtons.None)
        {
            int at = Hit(e.Location);
            Cursor = at < 0 ? Cursors.SizeAll : Cursors.Hand;
            if (hot != at) { hot = at; Present(); }
            Popup(at,false);
        }
        base.OnMouseMove(e);
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        if (hot != -1) { hot = -1; Present(); }
        base.OnMouseLeave(e);
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        bool moved = dragging;
        dragging = tracking = false;
        Capture = false;
        if (moved)
        {
            Location = Fit(Screen.FromPoint(Cursor.Position).WorkingArea,Location,Size);
            options.X = Left; options.Y = Top;
            try { options.Save(); }
            catch (System.IO.IOException) { }
            catch (UnauthorizedAccessException) { }
        }
        else if (e.Button == MouseButtons.Left || e.Button == MouseButtons.Right)
            Popup(Hit(e.Location),true);
        base.OnMouseUp(e);
    }

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    struct Blend { public byte Operation, Flags, ConstantAlpha, AlphaFormat; }
    [DllImport("user32.dll",SetLastError=true)]
    static extern bool UpdateLayeredWindow(IntPtr window, IntPtr targetDC, ref Point destination,
        ref Size size, IntPtr sourceDC, ref Point source, int colorKey, ref Blend blend, int flags);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
}
