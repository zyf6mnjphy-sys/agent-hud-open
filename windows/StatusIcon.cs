using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;
using Microsoft.Win32;

// The version 4 notification protocol provides rich hover notifications without
// a second system tooltip. Keep the ID stable when changing the graphic.
internal sealed class StatusIcon : NativeWindow, IDisposable
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct NotifyData
    {
        public int size;
        public IntPtr window;
        public int id, flags, callback;
        public IntPtr icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string tip;
        public int state, mask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string info;
        public int version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string title;
        public int infoFlags;
        public Guid guid;
        public IntPtr balloon;
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Identifier { public int size; public IntPtr window; public int id; public Guid guid; }
    [StructLayout(LayoutKind.Sequential)]
    struct Rect { public int left, top, right, bottom; }
    [DllImport("shell32.dll",CharSet=CharSet.Unicode)]
    static extern bool Shell_NotifyIcon(int operation, ref NotifyData data);
    [DllImport("shell32.dll")]
    static extern int Shell_NotifyIconGetRect(ref Identifier identifier, out Rect bounds);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern int RegisterWindowMessage(string name);
    [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr handle);

    const int Callback = 0x8000 + 220, Add = 0, Modify = 1, Delete = 2, SetVersion = 4;
    const int Select = 0x400, Keyboard = 0x401, PopupOpen = 0x406;
    static readonly int taskbarCreated = RegisterWindowMessage("TaskbarCreated");
    readonly string source;
    NotifyData data;
    Icon image;
    bool visible, added;
    int lastClick = Environment.TickCount - 500;

    internal StatusIcon(int id, string source)
    {
        this.source = source;
        CreateHandle(new CreateParams());
        data = new NotifyData { size = Marshal.SizeOf(typeof(NotifyData)), window = Handle, id = id,
            callback = Callback, flags = 1 | 2 | 4, version = 4 };
    }
    internal void Update(Icon next, string description)
    {
        var old = image;
        image = next;
        data.icon = image.Handle;
        data.tip = description.Length > 127 ? description.Substring(0,127) : description;
        if (visible && (!added || !Shell_NotifyIcon(Modify,ref data))) Register();
        if (old != null) old.Dispose();
    }
    void Register()
    {
        added = Shell_NotifyIcon(Add, ref data);
        if (added) Shell_NotifyIcon(SetVersion, ref data);
    }
    internal bool Visible
    {
        set
        {
            visible = value;
            if (value && !added && image != null) Register();
            if (!value && added)
            {
                Shell_NotifyIcon(Delete, ref data);
                added = false;
            }
        }
    }
    internal Rectangle Anchor(bool shortcut = false)
    {
        var id = new Identifier { size = Marshal.SizeOf(typeof(Identifier)), window = Handle, id = data.id };
        Rect r;
        if (added && Shell_NotifyIconGetRect(ref id, out r) == 0 && r.right > r.left && r.bottom > r.top)
        {
            var bounds = Rectangle.FromLTRB(r.left,r.top,r.right,r.bottom);
            if (Screen.FromRectangle(bounds).Bounds.IntersectsWith(bounds)) return bounds;
        }
        if (shortcut)
        {
            var area = Screen.PrimaryScreen.WorkingArea;
            return new Rectangle(area.Right-76,area.Bottom,20,20);
        }
        var cursor = Cursor.Position;
        return new Rectangle(cursor.X-12,cursor.Y-12,24,24);
    }
    protected override void WndProc(ref Message m)
    {
        if (m.Msg == taskbarCreated && visible) Register();
        if (m.Msg != Callback) { base.WndProc(ref m); return; }
        var popup = ToolBridge.Popup;
        if (popup == null || !visible) return;
        int code = (int)(m.LParam.ToInt64() & 65535);
        if (code == 0x200 || code == PopupOpen)
        {
            var rect = Anchor();
            rect.Inflate(4,4);
            // Some shells report the chevron's bounds for an overflow icon.
            if (!rect.Contains(Cursor.Position))
                rect = new Rectangle(Cursor.Position.X-12,Cursor.Position.Y-12,24,24);
            popup.Hover(source,rect);
        }
        // Explorer versions may deliver both WM_LBUTTONUP and NIN_SELECT.
        if (code == 0x202 || code == Select || code == Keyboard || code == 0x7b || code == 0x205)
        {
            int now = Environment.TickCount;
            if (unchecked((uint)(now-lastClick)) < 110) return;
            lastClick = now;
            popup.Open(source, Anchor());
        }
    }
    public void Dispose()
    {
        Visible = false;
        DestroyHandle();
        if (image != null) image.Dispose();
    }

    internal static Color Foreground
    {
        get
        {
            object mode = Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","SystemUsesLightTheme",0);
            return Object.Equals(mode,1) ? Color.FromArgb(29,30,36) : Color.White;
        }
    }
    internal static Icon Create(Action<Graphics,int> draw)
    {
        int n = Math.Max(16,SystemInformation.SmallIconSize.Width);
        using (var b = new Bitmap(n,n))
        using (var g = Graphics.FromImage(b))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.PixelOffsetMode = PixelOffsetMode.Half;
            draw(g,n);
            var handle = b.GetHicon();
            try { using (var icon = Icon.FromHandle(handle)) return (Icon)icon.Clone(); }
            finally { DestroyIcon(handle); }
        }
    }
}
