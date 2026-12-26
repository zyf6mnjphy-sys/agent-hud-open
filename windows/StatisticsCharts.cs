using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;

internal sealed partial class StatisticsWindow
{
    void Grid(Graphics g, RectangleF plot, Func<double, string> yLabel, Func<double, string> xLabel)
    {
        using (var pen = new Pen(Border, 1) { DashStyle = DashStyle.Dash })
        for (int i = 0; i <= 2; i++)
        {
            float y = plot.Bottom - plot.Height * i / 2;
            g.DrawLine(pen, plot.Left, y, plot.Right, y);
            Write(g, yLabel(i / 2.0), small, Muted, plot.X - 59, y - 10, 54, 20, StringAlignment.Far);
        }
        for (int i = 0; i <= 4; i++)
        {
            float x = plot.X + plot.Width * i / 4;
            if (i == 4) x -= 12;
            Write(g, xLabel(i / 4.0), small, Muted, x - 27, plot.Bottom + 3, 54, 19, StringAlignment.Center);
        }
    }

    sealed class Sample
    {
        public DateTime Date;
        public StatisticsBucket Bucket;
    }

    void DrawTokens(Graphics g, RectangleF r)
    {
        var samples = new List<Sample>();
        foreach (var b in stats.buckets ?? new StatisticsBucket[0])
        {
            DateTime d;
            if (Parse(b.timestamp, out d)) samples.Add(new Sample { Date = d, Bucket = b });
        }
        samples.Sort((a, b) => a.Date.CompareTo(b.Date));
        string suffix = "MM/dd" + (period == 0 ? " HH:mm" : "");
        long peak = samples.Count == 0 ? 0 : samples.Max(s => s.Bucket.selectedTokens);
        var latest = samples.LastOrDefault(s => s.Bucket.selectedTokens > 0);
        string sub = latest == null ? "" : "最近 " + latest.Date.ToString(suffix) + "  " +
            Tokens(latest.Bucket.selectedTokens) + "   ·   峰值 " + Tokens(peak);
        Card(g, r, "Token 消耗趋势 · " + Ranges[period], sub, 190);
        bool dailyExports = period == 0 && stats.coverage != null && stats.coverage.dailyAggregates == true;
        if (peak == 0)
        {
            Empty(g, r, dailyExports ? "每日汇总没有小时明细" : "当前时段无用量记录");
            return;
        }
        RectangleF plot = new RectangleF(r.X + 61, r.Y + 47, r.Width - 87, r.Height - 81);
        Grid(g, plot, t => Tokens((long)(t * peak)),
            t => samples[(int)Math.Round((samples.Count - 1) * t)].Date.ToString(period == 0 ? "HH:mm" : "MM/dd"));
        float per = plot.Width / samples.Count;
        using (var brush = new LinearGradientBrush(plot, Accent, Color.FromArgb(142, Accent), LinearGradientMode.Vertical))
        {
            for (int i = 0; i < samples.Count; i++)
            {
                var item = samples[i];
                float height = item.Bucket.selectedTokens * plot.Height / peak;
                var area = new RectangleF(plot.X + per * i, plot.Y, per, plot.Height);
                float width = Math.Max(1, Math.Min(per * .77f, 50));
                if (area.Contains(mouse))
                    using (var shade = new SolidBrush(Color.FromArgb(25, Accent))) g.FillRectangle(shade, area);
                if (height > 0)
                    g.FillRectangle(brush, area.X + (per - width) / 2, area.Bottom - height, width, Math.Max(1, height));
                hits.Add(new Hit { Region = area, Tip = item.Date.ToString(suffix) + "    " +
                    item.Bucket.selectedTokens.ToString("N0") + " Token\n" +
                    BucketPrice(item.Bucket.costUSD) + "    " + (item.Bucket.sessions ?? 0) + " 个会话" +
                    (dailyExports ? "\n小时明细不含每日汇总" : "") });
            }
        }
    }

    // A series is deliberately split on resets. Never interpolate a line
    // across a plan reset or treat the absence of a reading as zero usage.
    sealed class Curve
    {
        public string Name;
        public Color Color;
        public readonly List<List<PointF>> Segments = new List<List<PointF>>();
        public bool Live;
        public PointF Last { get { return Segments.Last().Last(); } }
    }

    // Keep the live point separate across the same discontinuities as the
    // Rust quota_history transport. A stale snapshot is not a new reading.
    internal static bool JoinLive(double[] last, double[] resets, double end, QuotaItem q)
    {
        if (last == null || !q.usedPercent.HasValue || q.status == "stale") return false;
        if (resets != null && resets.Any(t => t > last[0] && t <= end)) return false;
        double delta = last[1] - q.usedPercent.Value;
        if (delta >= 5) return false;
        return end - last[0] <= 1200000;
    }

    List<Curve> Curves(double start, double end, HashSet<float> markers)
    {
        var lines = new List<Curve>();
        var windows = history == null || history.windows == null ? new QuotaHistoryWindow[0] : history.windows;
        var visible = vendor == null ? groups.Skip(quotaPage * pageSize).Take(pageSize) : groups.Where(x => x.Id == vendor);
        foreach (var group in visible)
        {
            var palette = new[] { ColorOf(group.Id), Color.FromArgb(44, 178, 149), Color.FromArgb(244, 159, 47), Color.FromArgb(166, 115, 240) };
            int index = 0;
            foreach (var q in vendor == null ? new[] { group.Primary } : group.Windows.Take(4))
            {
                var curve = new Curve {
                    Name = (vendor == null ? Short(group.Id) + "·" : "") + TagOf(q), Color = palette[index++] };
                var hw = windows.FirstOrDefault(w => w.id == q.id) ?? windows.FirstOrDefault(w => w.vendor == q.vendor &&
                    (String.IsNullOrEmpty(w.shortLabel) ? w.name : w.shortLabel) == LabelOf(q));
                double[] last = null;
                if (hw != null)
                {
                    foreach (var seg in hw.segments ?? new double[0][][])
                    {
                        var points = new List<PointF>();
                        foreach (var pair in seg ?? new double[0][])
                        {
                            if (pair == null || pair.Length < 2 || pair[0] < start || pair[0] > end ||
                                Double.IsNaN(pair[0]) || Double.IsNaN(pair[1])) continue;
                            points.Add(new PointF((float)((pair[0] - start) / (end - start)), (float)Percent(pair[1], remaining)));
                            last = pair;
                        }
                        if (points.Count > 0) curve.Segments.Add(points);
                    }
                    foreach (double reset in hw.resets ?? new double[0])
                        if (reset >= start && reset <= end) markers.Add((float)((reset - start) / (end - start)));
                }
                if (q.usedPercent.HasValue && q.status != "stale")
                {
                    curve.Live = true;
                    if (hw == null || !JoinLive(last, hw.resets, end, q)) curve.Segments.Add(new List<PointF>());
                    curve.Segments.Last().Add(new PointF(1, (float)Percent(q.usedPercent.Value, remaining)));
                }
                if (curve.Segments.Count > 0) lines.Add(curve);
            }
        }
        return lines;
    }

    void DrawHistory(Graphics g, RectangleF r)
    {
        string titleText = remaining ? "实时剩余额度曲线" : "实时额度消耗曲线";
        if (vendor == null && groups.Length > pageSize) titleText += " · 本页";
        Card(g, r, titleText);
        for (int i = 0; i < Spans.Length; i++)
        {
            int idx = i;
            var button = new RectangleF(r.Right - 147 + i * 46, r.Top + 7, 42, 23);
            bool active = historyRange == i;
            Round(g, button, 5, active ? Desk.Blue : button.Contains(mouse) ? Border : Paper);
            Write(g, SpanLabels[i], small, active ? Color.White : Muted, button.X, button.Y, button.Width, button.Height, StringAlignment.Center);
            hits.Add(new Hit { Region = button, Tip = "最近 " + Spans[idx] + " 小时", Click = () => {
                if (historyRange == idx) return;
                historyRange = idx;
                history = null;
                LoadHistory();
                Invalidate();
            } });
        }
        var end = DateTimeOffset.Now;
        double endMs = end.ToUnixTimeMilliseconds(), startMs = endMs - Spans[historyRange] * 3600000.0;
        var markers = new HashSet<float>();
        var lines = Curves(startMs, endMs, markers);
        if (lines.Count == 0)
        {
            Empty(g, r, loadingHistory ? "正在加载额度记录…" : historyError ?? "暂无额度记录");
            return;
        }

        float max = lines.SelectMany(line => line.Segments).SelectMany(seg => seg).Max(p => p.Y);
        float ceiling = remaining ? 100 : max <= 25 ? 30 : max <= 50 ? 60 : 100;
        var plot = new RectangleF(r.X + 53, r.Y + 46, r.Width - 79, r.Height - 99);
        Grid(g, plot, t => Math.Round(t * ceiling) + "%",
            t => end.AddHours((t - 1) * Spans[historyRange]).ToLocalTime().ToString(historyRange == 2 ? "MM/dd" : "HH:mm"));
        using (var pen = new Pen(Color.FromArgb(130, Muted), 1) { DashStyle = DashStyle.Dot })
            foreach (var reset in markers)
            {
                float x = plot.X + reset * plot.Width;
                g.DrawLine(pen, x, plot.Y, x, plot.Bottom);
            }
        int legend = 0;
        float slot = Math.Min(108, (r.Width - 16) / lines.Count);
        foreach (var curve in lines)
        {
            using (var pen = new Pen(curve.Color, 2) { LineJoin = LineJoin.Round })
                foreach (var seg in curve.Segments)
                {
                    var path = seg.Select(p => new PointF(plot.X + p.X * plot.Width, plot.Bottom - p.Y * plot.Height / ceiling)).ToArray();
                    if (path.Length > 1) g.DrawLines(pen, path);
                    else Dot(g, path[0].X, path[0].Y, curve.Color);
                }
            if (curve.Live) Dot(g, plot.Right, plot.Bottom - curve.Last.Y * plot.Height / ceiling, curve.Color);
            float x = r.X + 17 + slot * legend++;
            Dot(g, x, r.Bottom - 15, curve.Color);
            Write(g, curve.Name + " " + Math.Round(curve.Last.Y) + "%", small, Muted, x + 7, r.Bottom - 26, slot - 10, 21);
        }
    }
}
