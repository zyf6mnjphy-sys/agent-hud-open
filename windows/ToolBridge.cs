using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Windows.Forms;

// A window per interactive session. Only fixed commands, never arbitrary file names
// or text, cross the window-message boundary. The status has no document content.
internal static class ToolBridge
{
    static readonly string Name = System.Reflection.Assembly.GetExecutingAssembly().GetName().Name;
    static readonly string User = WindowsIdentity.GetCurrent().User.Value;
    static readonly string[] Commands = {
        "show","quit","tray","capture","pin","refresh","smooth","reverse","lookup","hud",
        "pause","resume","add","preview","playpause","next","stats","togglehud","panel"
    };
    public static bool Supports(string command) { return Array.IndexOf(Commands, command) >= 0; }
    public static bool Smoke { get; private set; }
    public static Func<string> Status;
    public static Action<string> Action;
    internal static Action<TrayPanel> PaintTray;
    internal static Func<Icon> MakeIcon;
    internal static System.Action PanelClosed = null;
    internal static TrayPopup Popup;
    static StatusIcon tray;
    public static bool Quitting { get; private set; }
    public static bool MergeIcons = false;
    static Form main;
    static string folder;
    public static string DataDir
    {
        get
        {
            if (folder == null)
            {
                folder = Smoke ? Path.Combine(Path.GetTempPath(), Name + "-test-" + Guid.NewGuid().ToString("N"))
                    : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), Name);
                Directory.CreateDirectory(folder);
            }
            return folder;
        }
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr FindWindow(string cls, string title);
    [DllImport("user32.dll")]
    static extern bool PostMessage(IntPtr hwnd, int msg, IntPtr param, IntPtr data);
    [DllImport("user32.dll")]
    static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")]
    static extern bool SetProcessDPIAware();
    static string Caption(string name) { return "PersonalTools." + User + "." + name; }
    static string StatusPath(string name)
    {
        return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), name, "toolhub.status");
    }
    public static bool Running(string name) { return FindWindow(null, Caption(name)) != IntPtr.Zero; }
    public static string ReadStatus(string name)
    {
        try { return File.ReadAllText(StatusPath(name)); }
        catch (IOException) { return ""; }
        catch (UnauthorizedAccessException) { return ""; }
    }
    const int MessageId = 0x8000 + 137;
    sealed class Receiver : NativeWindow, IDisposable
    {
        public Receiver() { CreateHandle(new CreateParams { Caption = Caption(Name) }); }
        protected override void WndProc(ref Message m)
        {
            if (m.Msg != MessageId) { base.WndProc(ref m); return; }
            long id = m.WParam.ToInt64();
            if (id >= 0 && id < Commands.Length && !Quitting) Dispatch(Commands[id]);
        }
        public void Dispose() { DestroyHandle(); }
    }
    public static void Show()
    {
        if (main == null || main.IsDisposed) return;
        Desk.Present(main);
        if (main.WindowState == FormWindowState.Minimized) main.WindowState = FormWindowState.Normal;
        main.Activate();
        SetForegroundWindow(main.Handle);
    }
    public static void Quit()
    {
        Quitting = true;
        main.Close();
        if (!main.IsDisposed) Quitting = false;
    }
    static void Dispatch(string cmd)
    {
        if (cmd == "panel")
        {
            Popup.Open(null,tray.Anchor(true));
        }
        else if (cmd == "show") Show();
        else if (cmd == "quit") Quit();
        else if (cmd != "tray" && Action != null) Action(cmd);
    }

    public static int Run(string[] args, Func<Form> create)
    {
        Smoke = Array.IndexOf(args, "--smoke-test") >= 0;
        string cmd = args.Length == 0 ? "panel" : args[0].TrimStart('-');
        int id = Array.IndexOf(Commands, cmd);
        if (!Smoke && id < 0) return 2;
        bool first;
        using (var mutex = new System.Threading.Mutex(false, @"Local\" + Caption(Name) + (Smoke ? ".test" : ""), out first))
        {
            if (!first && !Smoke)
            {
                for (int i = 0; i < 80; i++)
                {
                    var target = FindWindow(null, Caption(Name));
                    if (target != IntPtr.Zero) return PostMessage(target, MessageId, (IntPtr)id, IntPtr.Zero) ? 0 : 1;
                    System.Threading.Thread.Sleep(50);
                }
                return 1;
            }
            if (cmd == "quit") return 0;
            SetProcessDPIAware();
            Application.SetUnhandledExceptionMode(UnhandledExceptionMode.ThrowException);
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            try { return RunWindow(cmd, create); }
            catch (Exception ex)
            {
                Console.Error.WriteLine(ex);
                if (!Smoke) MessageBox.Show(ex.Message, Name, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
            finally
            {
                if (Smoke && folder != null)
                {
                    try { Directory.Delete(folder, true); } catch (IOException) { }
                }
            }
        }
    }

    static int RunWindow(string cmd, Func<Form> create)
    {
        using (var icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath))
        using (tray = new StatusIcon(1,null))
        using (var timer = new Timer { Interval = Smoke ? 850 : 1800 })
        using (main = create())
        using (Popup = new TrayPopup(Name,PaintTray))
        using (var receiver = Smoke ? null : new Receiver())
        {
            main.Icon = icon;
            Popup.VisibleChanged += (s,e) => { if (!Popup.Visible && PanelClosed != null) PanelClosed(); };
            if (Smoke)
            {
                tray.Update(MakeIcon(),Name);
                Popup.CheckLayout();
            }
            int theme = 0;
            main.FormClosing += (s,e) => {
                if (e.CloseReason == CloseReason.UserClosing && !Quitting && !Smoke)
                { e.Cancel = true; main.Hide(); }
            };
            main.Resize += (s,e) => { if (main.WindowState == FormWindowState.Minimized) main.Hide(); };
            string previous = null;
            bool painted = false;
            main.Shown += (s,e) => { painted = true; };
            EventHandler update = (s,e) => {
                if (Smoke) { Quit(); return; }
                bool hub = Name == "ToolHub";
                int color = StatusIcon.Foreground.ToArgb();
                if (theme != color)
                {
                    theme = color;
                    tray.Update(MakeIcon(),Name);
                }
                tray.Visible = hub || !Running("ToolHub") || !ReadStatus("ToolHub").StartsWith("merged\n");
                string status = (hub && MergeIcons ? "merged\n" : "") + (Status == null ? "" : Status());
                if (previous == status) return;
                try
                {
                    var file = Path.Combine(DataDir, "toolhub.status");
                    File.WriteAllText(file + ".tmp", status);
                    if (File.Exists(file)) File.Replace(file + ".tmp", file, null);
                    else File.Move(file + ".tmp", file);
                    previous = status;
                }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            };
            timer.Tick += update;
            timer.Start();
            if (Smoke)
            {
                main.ShowInTaskbar = false;
                main.Opacity = 0;
                if (!Desk.Present(main)) throw new InvalidOperationException("Main window remained hidden");
            }
            else
            {
                var handle = main.Handle;
                WindowsUpdate.Attach(main);
                update(null, EventArgs.Empty);
                main.BeginInvoke(new MethodInvoker(() => Dispatch(cmd)));
            }
            main.FormClosed += (s,e) => Application.ExitThread();
            Application.Run();
            tray.Visible = false;
            return Smoke && !painted ? 1 : 0;
        }
    }
}
