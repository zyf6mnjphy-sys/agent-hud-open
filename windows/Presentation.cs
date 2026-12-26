using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;
using System.Windows.Forms;

internal sealed class Provider
{
    internal string Id, Title, Tag, Plan, Note;
    internal AccountItem Account;
    internal ProviderItem Info;
    internal QuotaItem[] Windows;
    internal SessionItem[] Sessions;
    internal Color Accent;
    internal int Active { get { return Sessions.Count(s => s.state == "running" || s.state == "waiting"); } }
    internal QuotaItem Primary
    {
        get
        {
            return Windows.OrderBy(w => !w.usedPercent.HasValue).ThenBy(w => w.status == "stale")
                .ThenByDescending(w => w.usedPercent)
                .ThenBy(w => w.windowDurationSeconds ?? int.MaxValue).FirstOrDefault();
        }
    }
    static readonly string[] Order = { "claude","codex","antigravity","cursor","deepseek" };
    static int Rank(string id) { int i = Array.IndexOf(Order,id); return i < 0 ? 99 : i; }
    static readonly string[] Names = { "Claude","Codex","Antigravity","Cursor","DeepSeek" };
    static readonly string[] Tags = { "CL","CX","AG","CR","DS" };
    static readonly string[] Colors = { "#D56538","#008664","#456ADA","#895CCC","#2572DB" };

    internal static Provider[] Groups(SnapshotResponse s)
    {
        var items = (s.providers ?? new ProviderItem[0]).Where(p => !String.IsNullOrEmpty(p.id)).ToArray();
        var quotas = s.quotas ?? new QuotaItem[0];
        var ids = quotas.Select(w => w.vendor).Concat(items.Where(p => p.enabled && p.detected).Select(p => p.id));
        var result = new List<Provider>();
        foreach (var id in ids.Where(x => !String.IsNullOrEmpty(x) && x != "gemini").Distinct())
        {
            var info = items.FirstOrDefault(p => p.id == id);
            if (info != null && !info.enabled) continue;
            var windows = quotas.Where(w => w.vendor == id).OrderBy(w => w.windowDurationSeconds ?? int.MaxValue).ThenBy(Label).ToArray();
            var accountId = windows.Select(w => w.accountId).FirstOrDefault(x => x != null);
            var account = (s.accounts ?? new AccountItem[0]).Where(a => a.provider == id)
                .OrderByDescending(a => a.id == accountId).ThenByDescending(a => a.current == true).FirstOrDefault();
            int r = Rank(id);
            result.Add(new Provider {
                Id = id, Title = r < 5 ? Names[r] : info == null ? id : info.name ?? id,
                Tag = r < 5 ? Tags[r] : id.Substring(0, Math.Min(2,id.Length)).ToUpperInvariant(),
                Accent = r < 5 ? ColorTranslator.FromHtml(Colors[r]) : Ui.Blue,
                Windows = windows, Account = account, Info = info,
                Plan = account == null ? null : account.planLabel ?? account.plan,
                Note = (account == null ? null : account.warning ?? account.notice) ??
                    (info == null ? null : (info.accountStatus == null ? null : info.accountStatus.notice) ?? info.notice),
                Sessions = (s.sessions ?? new SessionItem[0]).Where(t => (t.provider ?? t.source) == id)
                    .OrderByDescending(t => t.updatedAt).ToArray()
            });
        }
        return result.OrderBy(p => Rank(p.Id)).ThenBy(p => p.Title).ToArray();
    }
    internal static string Label(QuotaItem w) { return String.IsNullOrEmpty(w.shortLabel) ? w.name ?? "—" : w.shortLabel; }
    internal static string Short(QuotaItem w)
    {
        string s = Label(w).ToLowerInvariant();
        string prefix = s.Contains("gemini") ? "G" : s.Contains("3rd") ? "3P" : "";
        if (s.Contains("5h") || w.windowDurationSeconds == 18000) return prefix + "5h";
        if (s.Contains("7d") || s.Contains("week") || w.windowDurationSeconds == 604800) return prefix + "7d";
        return Label(w);
    }
    internal static double Value(double used, bool remaining)
    {
        used = Math.Max(0, Math.Min(100,used));
        return remaining ? 100 - used : used;
    }
    internal static string Percent(QuotaItem w, bool remaining)
    {
        return w == null || !w.usedPercent.HasValue ? "—" : Value(w.usedPercent.Value,remaining).ToString("0.#") + "%";
    }
    internal static Color Health(QuotaItem w)
    {
        if (w == null || !w.usedPercent.HasValue || w.status == "stale") return Ui.Muted;
        if (w.usedPercent >= 90 || w.status == "critical") return Color.FromArgb(207,53,67);
        if (w.usedPercent >= 75 || w.status == "warning") return Color.FromArgb(194,111,12);
        return Color.FromArgb(0,139,92);
    }
    internal static string Countdown(string iso)
    {
        DateTimeOffset date;
        if (!DateTimeOffset.TryParse(iso, out date) || date.Year < 1971) return "—";
        var delta = date - DateTimeOffset.Now;
        if (delta.TotalSeconds <= 0) return "等待更新";
        if (delta.Days > 0) return delta.Days + "天 " + delta.Hours + "时";
        return (delta.Hours > 0 ? delta.Hours + "时 " : "") + Math.Max(1,delta.Minutes) + "分";
    }
}

internal static class Ui
{
    public static readonly Color Ink=Desk.Ink, Muted=Desk.Muted, Blue=Desk.Accent, Paper=Desk.Bg, Line=Desk.Rim;
    public static Font Font(int px, bool bold = false)
    {
        return new Font("Microsoft YaHei UI",px,bold ? FontStyle.Bold : FontStyle.Regular,GraphicsUnit.Pixel);
    }
    public static string Tokens(long n)
    {
        if (n >= 1000000000) return (n/1e9).ToString("0.00")+"B";
        if (n >= 1000000) return (n/1e6).ToString("0.00")+"M";
        return n >= 1000 ? (n/1e3).ToString("0.0")+"K" : n.ToString();
    }
    public static string Cost(StatisticsCost cost)
    {
        return StatisticsWindow.Price(cost,true);
    }
    public static Button Button(string text, EventHandler click)
    {
        var b = new DeskButton { Text=text, AutoSize=true, MinimumSize=new Size(64,32), Margin=new Padding(3), Font=Font(13) };
        b.Click += click;
        return b;
    }
    public static void Text(Graphics g, string s, int x, int y, int width, int px, Color c, bool bold = false, bool right = false)
    {
        if (width <= 0 || String.IsNullOrEmpty(s)) return;
        using (var f = Font(px,bold))
        using (var brush = new SolidBrush(c))
        using (var fmt = new StringFormat { Trimming = StringTrimming.EllipsisCharacter, FormatFlags = StringFormatFlags.NoWrap,
            Alignment = right ? StringAlignment.Far : StringAlignment.Near, LineAlignment = StringAlignment.Center })
            g.DrawString(s, f, brush, new RectangleF(x,y,width,px+10),fmt);
    }
    public static void Box(Graphics g, int x, int y, int width, int height, Color c, int radius = 0)
    {
        if (width <= 0 || height <= 0) return;
        using (var b = new SolidBrush(c))
        {
            int d = Math.Min(radius*2, Math.Min(width,height));
            if (d < 2) { g.FillRectangle(b,x,y,width,height); return; }
            using (var path = new GraphicsPath())
            {
                path.AddArc(x,y,d,d,180,90); path.AddArc(x+width-d,y,d,d,270,90);
                path.AddArc(x+width-d,y+height-d,d,d,0,90); path.AddArc(x,y+height-d,d,d,90,90);
                path.CloseFigure(); g.FillPath(b,path);
            }
        }
    }
    static readonly Dictionary<string,Bitmap> logos = new Dictionary<string,Bitmap>();
    public static void Logo(Graphics g, Provider p, int x, int y, int size)
    {
        Bitmap image;
        if (!logos.TryGetValue(p.Id,out image))
        {
            string key = p.Id == "codex" ? "chatgpt" : p.Id;
            using (var stream = typeof(Ui).Assembly.GetManifestResourceStream(key + ".png"))
            {
                if (stream != null) using (var original = Image.FromStream(stream)) image = new Bitmap(original);
                logos[p.Id] = image;
            }
        }
        if (image != null) g.DrawImage(image, x,y,size,size);
        else { Box(g,x,y,size,size,p.Accent,6); Text(g,size<22 ? p.Tag.Substring(0,1) : p.Tag,x+3,y+(size-21)/2,size-3,11,Color.White,true); }
    }
    public static void PaintRow(Graphics g, QuotaItem w, int x, int y, int width, bool remaining)
    {
        var c = Dashboard.Hue(w);
        Text(g,Provider.Label(w),x,y,104,13,Ink,true);
        int track = width-268;
        Box(g,x+110,y+8,track,7,Line,3);
        if (w.usedPercent.HasValue)
            Box(g,x+110,y+8,(int)Math.Round(track*Provider.Value(w.usedPercent.Value,remaining)/100),7,c,3);
        Text(g,Provider.Percent(w,remaining),x+width-156,y,62,13,c,true,true);
        Text(g,w.status == "stale" ? "数据已过期" : Provider.Countdown(w.resetAt),x+width-94,y,94,12,Muted,false,true);
    }
}

// Reuse the tray's provider cards, hit targets, reset times and meter colors.
internal sealed class Overview : ScrollableControl
{
    readonly Dashboard dashboard;
    readonly float scale;
    Provider[] groups = new Provider[0];
    Point pointer=new Point(-1,-1);
    List<TrayPanel.Target> targets=new List<TrayPanel.Target>();
    int focus=-1;
    internal Overview(Dashboard dashboard,float scale)
    {
        this.dashboard=dashboard; this.scale=scale;
        DoubleBuffered=AutoScroll=ResizeRedraw=true;
        Dock=DockStyle.Fill;
        TabStop=true; AccessibleName="智能体额度，按上下键选择，回车查看详情";
    }
    internal int RefreshGroups(Provider[] next)
    {
        groups=next;
        if(focus>=groups.Length) focus=-1;
        int height=groups.Length==0 ? 110 : groups.Sum(p=>Dashboard.ProviderRows(p.Windows.Length)+62);
        AutoScrollMinSize=new Size(0,(int)Math.Ceiling(height*scale));
        Invalidate();
        return height;
    }
    Point Local(Point p)
    {
        return new Point((int)(p.X/scale),(int)((p.Y-AutoScrollPosition.Y)/scale));
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        pointer=Local(e.Location); focus=-1;
        Cursor=targets.Any(t=>t.Bounds.Contains(pointer)) ? Cursors.Hand : Cursors.Default;
        Invalidate();
    }
    protected override void OnMouseLeave(EventArgs e)
    {
        base.OnMouseLeave(e); pointer=new Point(-1,-1); Invalidate();
    }
    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        var target=targets.FirstOrDefault(t=>t.Bounds.Contains(Local(e.Location)));
        if(target!=null && e.Button==MouseButtons.Left) target.Click();
    }
    protected override void OnLostFocus(EventArgs e)
    {
        base.OnLostFocus(e); focus=-1; Invalidate();
    }
    protected override bool ProcessCmdKey(ref Message msg,Keys key)
    {
        if(targets.Count>0 && (key==Keys.Up || key==Keys.Down))
        {
            focus=focus<0 ? 0 : (focus+targets.Count+(key==Keys.Up ? -1 : 1))%targets.Count;
            var bounds=targets[focus].Bounds;
            int scroll=-AutoScrollPosition.Y;
            if(bounds.Top*scale<scroll) scroll=(int)(bounds.Top*scale);
            else if(bounds.Bottom*scale>scroll+Height) scroll=(int)(bounds.Bottom*scale)-Height;
            AutoScrollPosition=new Point(0,scroll); Invalidate(); return true;
        }
        if(key==Keys.Enter && focus>=0 && focus<targets.Count) { targets[focus].Click(); return true; }
        return base.ProcessCmdKey(ref msg,key);
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics;
        g.TranslateTransform(0,AutoScrollPosition.Y); g.ScaleTransform(scale,scale);
        var p=new TrayPanel(g,false,null,pointer,focus,(int)(ClientSize.Width/scale));
        int y=0;
        foreach(var provider in groups) y=dashboard.PaintProvider(p,provider,y);
        targets=p.Targets;
        if(groups.Length==0)
        {
            p.Box(12,0,p.Width-24,98,12,Desk.Card);
            p.Text("尚无可显示的额度",20,20,p.Width-40,28,15,Desk.Ink,true,1);
            p.Text("在设置中查看已检测到的智能体",20,48,p.Width-40,25,13,Desk.Muted,false,1);
        }
    }
}
