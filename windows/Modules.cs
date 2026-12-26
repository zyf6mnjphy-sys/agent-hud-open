using System;
using System.Collections.Generic;
using System.Windows.Forms;
using System.Linq;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Web.Script.Serialization;
using System.Diagnostics;
using Microsoft.Win32;

internal sealed class Options
{
    public bool Compact, Remaining, Floating;
    public bool IncludeCache = true;
    public bool Modules = true;
    public int Opacity = 92;
    public int? X, Y;
    static string FileName { get { return Path.Combine(ToolBridge.DataDir,"display.json"); } }
    internal static Options Read()
    {
        try
        {
            if (File.Exists(FileName)) return new JavaScriptSerializer().Deserialize<Options>(File.ReadAllText(FileName)) ?? new Options();
        }
        catch (IOException) { }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }
        return new Options();
    }
    internal void Save()
    {
        if (ToolBridge.Smoke) return;
        File.WriteAllText(FileName+".tmp", new JavaScriptSerializer().Serialize(this));
        if (File.Exists(FileName)) File.Replace(FileName+".tmp",FileName,null);
        else File.Move(FileName+".tmp",FileName);
    }
}

// Use the complete notification-area square for the number; the thin line
// underneath indicates utilization and changes colour at quota thresholds.
internal sealed class Modules : IDisposable
{
    readonly Dictionary<string,StatusIcon> icons = new Dictionary<string,StatusIcon>();
    readonly Dictionary<string,string> cache = new Dictionary<string,string>();
    int nextSlot = 10;

    internal static Icon MainIcon()
    {
        return StatusIcon.Create((g,n) => {
            var ink = StatusIcon.Foreground;
            g.ScaleTransform(n/16f,n/16f);
            using (var pen = new Pen(ink,1.8f) { StartCap=LineCap.Round, EndCap=LineCap.Round })
            {
                g.DrawArc(pen,1.3f,2,13.4f,13.4f,147,246);
                g.DrawLine(pen,8,9,11.3f,5.7f);
            }
            using (var fill = new SolidBrush(ink)) g.FillEllipse(fill,6.45f,7.45f,3.1f,3.1f);
        });
    }
    static Icon Gauge(Provider p,Options opts,Color ink)
    {
        return StatusIcon.Create((g,n) => {
            var q = p.Primary;
            bool available = q != null && q.usedPercent.HasValue;
            double number = available ? Provider.Value(q.usedPercent.Value,opts.Remaining) : 0;
            string label = opts.Compact ? p.Tag : available ? number.ToString("0") : "–";
            bool dark = ink == Color.White;
            var tone = dark ? Dashboard.Hue(q) : Provider.Health(q);
            int bar = Math.Max(2,n/8);
            int px = (int)Math.Round(n*(label.Length >= 3 ? .58 : .79));
            g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            using (var f = new Font("Segoe UI",px,FontStyle.Bold,GraphicsUnit.Pixel))
            using (var fmt = new StringFormat(StringFormat.GenericTypographic) {
                Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center })
            using (var brush = new SolidBrush(ink))
                g.DrawString(label,f,brush,new PointF(n/2f,(n-bar)/2f-.6f),fmt);
            g.SmoothingMode = SmoothingMode.None;
            g.PixelOffsetMode = PixelOffsetMode.Default;
            using (var track = new SolidBrush(Color.FromArgb(92,ink))) g.FillRectangle(track,0,n-bar,n,bar);
            if (number > 0) using (var fill = new SolidBrush(tone))
                g.FillRectangle(fill,0,n-bar,Math.Max(1,(int)Math.Round(n*number/100)),bar);
        });
    }
    internal void Sync(Provider[] groups,Options opts)
    {
        var visible = groups.Where(p => opts.Modules && p.Windows.Length > 0).ToArray();
        foreach (var id in icons.Keys.Where(id => !visible.Any(p => p.Id == id)).ToArray())
        {
            icons[id].Dispose(); icons.Remove(id); cache.Remove(id);
        }
        var ink = StatusIcon.Foreground;
        foreach (var p in visible)
        {
            StatusIcon item;
            if (!icons.TryGetValue(p.Id,out item))
            {
                int slot = Array.IndexOf(new[] {"codex","claude","antigravity","cursor","deepseek"},p.Id);
                item = new StatusIcon(slot < 0 ? nextSlot++ : 2+slot,p.Id);
                icons[p.Id] = item;
            }
            string text = p.Title + (opts.Remaining ? " 剩余 " : " 已用 ") +
                String.Join("  ",p.Windows.Take(4).Select(w => Provider.Short(w)+" "+Provider.Percent(w,opts.Remaining)));
            string key = text + opts.Compact + Provider.Percent(p.Primary,opts.Remaining) +
                Provider.Health(p.Primary).ToArgb() + ink.ToArgb();
            string previous;
            if (!cache.TryGetValue(p.Id,out previous) || key != previous)
            {
                item.Update(Gauge(p,opts,ink),text);
                cache[p.Id] = key;
            }
            item.Visible = true;
        }
    }
    public void Dispose()
    {
        foreach (var icon in icons.Values) icon.Dispose();
        icons.Clear();
    }
}
