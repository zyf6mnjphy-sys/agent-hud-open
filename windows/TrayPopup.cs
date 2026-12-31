using System;
using System.Drawing;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// A single popup follows the active module. Preview windows never take focus.
// A click switches to an interactive, keyboard-navigable panel.
internal sealed class TrayPopup : Form
{
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window,out RECT rect);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [StructLayout(LayoutKind.Sequential)] struct RECT { public int left,top,right,bottom; }
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd,int attr,ref int value,int size);

    readonly Timer hoverTimer = new Timer { Interval = 60 };
    readonly Action<TrayPanel> draw;
    readonly float scale;
    string source;
    bool preview;
    int entered, dismissed = Environment.TickCount - 1000;
    int scroll, maximum, focus = -1;
    Rectangle anchor, placement;
    Point pointer = new Point(-1,-1);
    TrayPanel page;
    TrayPanel.Target pressed;
    bool dwmRound;

    internal TrayPopup(string title,Action<TrayPanel> draw)
    {
        this.draw = draw;
        Text = title + "  ·  状态栏";
        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false; TopMost = true;
        StartPosition = FormStartPosition.Manual;
        AutoScaleMode = AutoScaleMode.None;
        BackColor = TrayPanel.Background;
        DoubleBuffered = true;
        using (var g = CreateGraphics()) scale = g.DpiX / 96f;
        hoverTimer.Tick += (s,e) => {
            if (!anchor.Contains(Cursor.Position) || MouseButtons != MouseButtons.None) { Dismiss(); return; }
            if (!Visible && unchecked((uint)(Environment.TickCount - entered)) >= 280) Present(true);
        };
        Deactivate += (s,e) => { if (!preview && Visible) Dismiss(); };
    }
    protected override bool ShowWithoutActivation { get { return preview; } }
    protected override CreateParams CreateParams
    {
        get { var cp = base.CreateParams; cp.ClassStyle |= 0x20000; return cp; } // CS_DROPSHADOW
    }
    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        int rounded = 2, border = 0x00594F4D;
        dwmRound = DwmSetWindowAttribute(Handle,33,ref rounded,4) == 0;
        if (dwmRound) DwmSetWindowAttribute(Handle,34,ref border,4);
    }
    internal void Hover(string id, Rectangle icon)
    {
        if (IsDisposed || (Visible && !preview) || MouseButtons != MouseButtons.None) return;
        if (unchecked((uint)(Environment.TickCount-dismissed)) < 240) return;
        if (hoverTimer.Enabled && source == id && anchor == icon) return;
        if (Visible) Hide();
        source = id; anchor = icon; entered = Environment.TickCount;
        hoverTimer.Start();
    }
    internal void Open(string id,Rectangle icon)
    {
        if (IsDisposed) return;
        hoverTimer.Stop();
        // The taskbar can take focus on button-down before delivering button-up.
        if (!Visible && source == id && anchor.Contains(Cursor.Position) && anchor.IntersectsWith(icon) &&
            unchecked((uint)(Environment.TickCount-dismissed)) < 160) return;
        if (Visible && !preview && source == id) { Dismiss(); return; }
        if (Visible) Hide();
        source = id; anchor = icon;
        Present(false);
    }
    internal void Dismiss()
    {
        hoverTimer.Stop();
        pressed = null;
        if (!Visible) return;
        if (!preview) dismissed = Environment.TickCount;
        Hide();
    }
    void Present(bool peek)
    {
        preview = peek;
        pointer = new Point(-1,-1); focus = -1; scroll = 0;
        placement = AvoidOverflow(anchor);
        RefreshContent(true);
        Desk.Present(this,!preview);
        if (!preview) { SetForegroundWindow(Handle); Activate(); }
    }
    // When the notification area is expanded, leave the other icons accessible.
    static Rectangle AvoidOverflow(Rectangle icon)
    {
        foreach (var cls in new[] {"TopLevelWindowForOverflowXamlIsland","NotifyIconOverflowWindow"})
        {
            var window = FindWindow(cls,null);
            RECT r;
            if (window == IntPtr.Zero || !IsWindowVisible(window) || !GetWindowRect(window,out r)) continue;
            var bounds = Rectangle.FromLTRB(r.left,r.top,r.right,r.bottom);
            if (bounds.IntersectsWith(icon)) return Rectangle.FromLTRB(icon.Left,r.top,icon.Right,r.bottom);
        }
        return icon;
    }
    internal static Rectangle Place(Rectangle area,Rectangle icon,Size size,int gap)
    {
        area.Inflate(-gap,-gap);
        int w = Math.Min(size.Width,area.Width), h = Math.Min(size.Height,area.Height);
        int x = icon.X + (icon.Width-w)/2;
        int above = icon.Top - area.Top, below = area.Bottom - icon.Bottom;
        int y = above >= h+gap || above > below ? icon.Top-h-gap : icon.Bottom+gap;
        return new Rectangle(Math.Max(area.Left,Math.Min(area.Right-w,x)),
            Math.Max(area.Top,Math.Min(area.Bottom-h,y)),w,h);
    }
    int Px(int units) { return (int)Math.Round(units*scale); }
    int Units(int pixels) { return (int)Math.Floor(pixels/scale); }
    TrayPanel Render(Graphics g)
    {
        var p = new TrayPanel(g,preview,source,pointer,focus);
        draw(p);
        return p;
    }
    internal void RefreshContent(bool opening=false)
    {
        if (IsDisposed || (!opening && !Visible)) return;
        using (var b = new Bitmap(1,1))
        using (var g = Graphics.FromImage(b)) page = Render(g);
        var area = Screen.FromRectangle(anchor).WorkingArea;
        var next = Place(area,placement,new Size(Px(page.Width),Px(page.Height)),Px(8));
        maximum = Math.Max(0,page.Height-Units(next.Height+1));
        scroll = Math.Min(maximum,scroll);
        if (Bounds != next)
        {
            Bounds = next;
            if (!dwmRound)
                using (var path = TrayPanel.Round(0,0,Width,Height,Px(12))) Region = new Region(path);
        }
        Invalidate();
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.ScaleTransform(scale,scale);
        g.TranslateTransform(0,-scroll);
        page = Render(g);
        g.ResetTransform();
        if (maximum > 0)
        {
            int thumb = Math.Max(Px(24),(int)((Height-Px(24))*(double)Height/Px(page.Height)));
            int y = Px(12) + (Height-Px(24)-thumb)*scroll/maximum;
            page.Box(Width-Px(6),y,Px(3),thumb,Px(2),TrayPanel.Muted);
        }
        if (!dwmRound)
        {
            using (var path = TrayPanel.Round(.5f,.5f,Width-1,Height-1,Px(12)))
            using (var pen = new Pen(TrayPanel.Line)) g.DrawPath(pen,path);
        }
    }
    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (e.CloseReason == CloseReason.UserClosing && !ToolBridge.Quitting)
        {
            e.Cancel = true;
            Dismiss();
        }
        base.OnFormClosing(e);
    }
    TrayPanel.Target Hit(Point location)
    {
        var pt = new Point(Units(location.X),Units(location.Y)+scroll);
        return page == null ? null : page.Targets.LastOrDefault(t => t.Bounds.Contains(pt));
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (preview) return;
        var next = new Point(Units(e.X),Units(e.Y)+scroll);
        if (next == pointer) return;
        pointer = next; focus = -1;
        Cursor = Hit(e.Location) != null ? Cursors.Hand : Cursors.Default;
        Invalidate();
    }
    protected override void OnMouseLeave(EventArgs e)
    {
        pointer = new Point(-1,-1);
        Invalidate();
    }
    protected override void OnMouseWheel(MouseEventArgs e)
    {
        scroll = Math.Max(0,Math.Min(maximum,scroll - Math.Sign(e.Delta)*52));
        OnMouseMove(e); Invalidate();
    }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left) pressed = Hit(e.Location);
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        var target = Hit(e.Location);
        var down = pressed; pressed = null;
        if (down != null && target != null && down.Label == target.Label && down.Bounds == target.Bounds)
            InvokeTarget(target);
    }
    void InvokeTarget(TrayPanel.Target target)
    {
        if (target.Dismiss) Dismiss();
        target.Click();
        if (!IsDisposed && Visible) RefreshContent();
    }
    protected override bool ProcessCmdKey(ref Message msg, Keys keys)
    {
        if (keys == (Keys.Control | Keys.Shift | Keys.U)) { Dismiss(); WindowsUpdate.Check(true); return true; }
        if (keys == Keys.Escape) { Dismiss(); return true; }
        if (page == null || page.Targets.Count == 0) return base.ProcessCmdKey(ref msg,keys);
        int count = page.Targets.Count;
        if (keys == Keys.Enter || keys == Keys.Space)
        {
            if (focus >= 0 && focus < count) InvokeTarget(page.Targets[focus]);
            return true;
        }
        bool prev = keys == (Keys.Shift | Keys.Tab) || keys == Keys.Up || keys == Keys.Left;
        if (!prev && keys != Keys.Tab && keys != Keys.Down && keys != Keys.Right) return base.ProcessCmdKey(ref msg,keys);
        focus = prev ? (focus <= 0 ? count-1 : focus-1) : (focus+1)%count;
        focus = Math.Min(focus,count-1);
        var target = page.Targets[focus];
        AccessibleName = target.Label;
        scroll = Math.Min(maximum,Math.Max(0,Math.Min(target.Bounds.Top-6,
            Math.Max(scroll,target.Bounds.Bottom-Units(Height)+6))));
        Invalidate(); return true;
    }
    internal void CheckLayout()
    {
        foreach (bool peek in new[] {true,false})
        {
            preview = peek;
            using (var bitmap = new Bitmap(400,1000))
            using (var g = Graphics.FromImage(bitmap))
            {
                var layout = Render(g);
                var rect = new Rectangle(0,0,layout.Width,layout.Height);
                if (layout.Height < 40 || (layout.Targets.Count == 0) != peek ||
                    layout.Targets.Any(t => !rect.Contains(t.Bounds)))
                    throw new InvalidOperationException("Invalid tray layout");
                var area = new Rectangle(-1024,0,1024,560);
                foreach (var icon in new[] {new Rectangle(-32,555,16,16),new Rectangle(-1024,-10,16,16)})
                    if (!area.Contains(Place(area,icon,rect.Size,8)))
                        throw new InvalidOperationException("Tray escaped the work area");
                if (!peek)
                {
                    page = layout;
                    Message msg = new Message();
                    ProcessCmdKey(ref msg,Keys.Tab);
                    if (focus != 0) throw new InvalidOperationException("Missing first tray action");
                    ProcessCmdKey(ref msg,Keys.Shift | Keys.Tab);
                    if (focus != page.Targets.Count-1) throw new InvalidOperationException("Tray focus did not wrap");
                    focus = -1;
                }
            }
        }
    }
    protected override void Dispose(bool disposing)
    {
        if (disposing) hoverTimer.Dispose();
        base.Dispose(disposing);
    }
}
