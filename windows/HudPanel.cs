using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;

// The tray paints the last snapshot only. No account or statistics requests
// are made by hover, measurement, keyboard navigation or scrolling.
internal sealed partial class Dashboard
{
    static readonly Color HudCard = Color.FromArgb(46, 47, 54);
    static readonly Color HudHover = Color.FromArgb(55, 57, 65);
    static readonly Color HudTrack = Color.FromArgb(74, 76, 86);
    static readonly Color HudAmber = Color.FromArgb(252, 189, 98);
    static readonly Color HudRose = Color.FromArgb(255, 129, 128);

    void PaintTray(TrayPanel p)
    {
        bool all = String.IsNullOrEmpty(p.Source);
        Provider[] shown = groups.Where(g => all || g.Id == p.Source)
            .OrderByDescending(g => g.Windows.Length > 0).ToArray();
        // Keep the overview focused on live quotas. Clients without a quota
        // are still accessible in the expanded panel and in the dashboard.
        if (p.Preview && all && shown.Any(g => g.Windows.Length != 0))
            shown = shown.Where(g => g.Windows.Length != 0).ToArray();

        int y = p.Preview ? 15 : PaintHeader(p);
        if (!ready || shown.Length == 0)
        {
            bool reconnect = !ready && !pending;
            p.Symbol(reconnect ? "\uE7BA" : "\uE9D9", (p.Width - 32) / 2, y + 3, 32,
                reconnect ? HudAmber : TrayPanel.Muted);
            string message = !ready ? (reconnect ? "正在重新连接引擎" : "正在读取本地数据…") :
                AwaitingQuota ? "正在读取额度…" : all ? "暂无可用的智能体" : "暂时没有该服务商的数据";
            p.Text(message, 12, y + 38, p.Width - 24, 23, 14, TrayPanel.Ink, true, 1);
            y += 78;
        }
        else
        {
            if (p.Preview && shown.Length > 1)
                y = PaintCompactList(p, shown, y);
            else foreach (Provider provider in shown) y = PaintProvider(p, provider, y);
            y = PaintUsage(p, shown, y);
        }
        if (!p.Preview) y = PaintActions(p, y);
        p.Finish(y);
    }

    int PaintHeader(TrayPanel p)
    {
        DateTimeOffset generated;
        var index = snapshot.indexing;
        string time = DateTimeOffset.TryParse(snapshot.generatedAt, out generated)
            ? "更新于 " + generated.ToLocalTime().ToString("HH:mm:ss") : "等待更新";
        if (!refresh.Enabled) time = "正在刷新…";
        else if (index != null && !index.complete && index.pending > 0) time = "正在索引 · 剩余 " + index.pending + " 个文件";
        p.Text(demo ? "SwiftHUD   ·   演示" : "SwiftHUD", 16, 10, 170, 24, 16, TrayPanel.Ink, true);
        p.Text(time, 16, 33, 187, 18, 11, TrayPanel.Muted);

        int start = p.Width - 153;
        p.Box(start, 16, 98, 30, 9, TrayPanel.Surface);
        for (int i = 0; i < 2; ++i)
        {
            bool remaining = i == 1;
            bool selected = options.Remaining == remaining;
            int x = start + i * 47 + 2;
            string name = remaining ? "剩余" : "已用";
            bool highlight = p.Hit("显示" + name + "额度", x, 18, 47, 26, () => {
                if (options.Remaining == remaining) return;
                options.Remaining = remaining;
                Apply();
            }, false);
            if (selected || highlight) p.Box(x, 18, 47, 26, 7, selected ? Color.FromArgb(84, 86, 97) : HudHover);
            p.Text(name, x, 18, 47, 26, 12, selected || highlight ? TrayPanel.Ink : TrayPanel.Muted, selected, 1);
        }
        int rx = p.Width - 46;
        bool hot = p.Hit("立即刷新", rx, 15, 32, 32, async () => { if (!closing) await Poll(true); }, false);
        p.Box(rx, 15, 32, 32, 16, hot ? HudTrack : TrayPanel.Surface);
        p.Symbol("\uE72C", rx, 15, 32, refresh.Enabled ? TrayPanel.Ink : TrayPanel.Muted);
        return 63;
    }

    internal static Color Hue(QuotaItem q)
    {
        if (q == null || !q.usedPercent.HasValue || q.status == "stale") return TrayPanel.Muted;
        if (q.usedPercent >= 90 || q.status == "critical") return HudRose;
        if (q.usedPercent >= 75 || q.status == "warning") return HudAmber;
        return TrayPanel.Green;
    }

    static void PaintMeter(TrayPanel p, QuotaItem q, bool remaining, int x, int y, int width, int height)
    {
        p.Box(x, y, width, height, height / 2, HudTrack);
        if (!q.usedPercent.HasValue) return;
        double percent = Provider.Value(q.usedPercent.Value, remaining);
        if (percent <= 0) return;
        Color end = Hue(q);
        Color begin = end == TrayPanel.Green ? Color.FromArgb(44, 182, 180) :
            end == HudAmber ? Color.FromArgb(239, 148, 77) : end == HudRose ? Color.FromArgb(233, 92, 111) : end;
        int filled = Math.Max(2, (int)Math.Round(width * percent / 100));
        if (filled <= height)
        {
            p.Box(x, y, filled, height, filled / 2, end);
            return;
        }
        using (var path = new GraphicsPath())
        using (var brush = new LinearGradientBrush(new Rectangle(x, y, filled, height), begin, end, LinearGradientMode.Horizontal))
        {
            path.AddArc(x, y, height, height, 90, 180);
            path.AddArc(x + filled - height, y, height, height, -90, 180);
            path.CloseFigure();
            p.G.FillPath(brush, path);
        }
    }

    // Only collapse an unambiguous single window. Multiple windows may be
    // account- or model-specific, even when their durations are identical.
    static string WindowName(QuotaItem q, bool solo)
    {
        if (solo)
        {
            if (q.windowDurationSeconds == 604800) return "每周额度";
            if (q.windowDurationSeconds == 18000) return "5 小时额度";
            if (q.windowDurationSeconds == 86400) return "每日额度";
        }
        return Provider.Label(q);
    }

    static string ResetText(QuotaItem q, bool exact)
    {
        DateTimeOffset when;
        if (q.status == "stale") return "数据已过期";
        if (!DateTimeOffset.TryParse(q.resetAt, out when) || when.Year < 1971) return "暂无重置时间";
        TimeSpan left = when - DateTimeOffset.Now;
        if (left.TotalSeconds <= 0) return "等待额度更新";
        if (exact) return when.ToLocalTime().ToString("M 月 d 日  HH:mm");
        if (left.Days > 0) return left.Days + " 天 " + left.Hours + " 小时后重置";
        if (left.Hours > 0) return left.Hours + " 小时 " + left.Minutes + " 分后重置";
        return Math.Max(1, left.Minutes) + " 分钟后重置";
    }

    static void ProviderTitle(TrayPanel p, Provider g, int x, int y, int width, bool action)
    {
        const int size = 27;
        p.Box(x, y, size, size, 8, g.Id == "cursor" ? Color.FromArgb(68,69,76) : Color.FromArgb(247, 247, 249));
        Ui.Logo(p.G, g, x + 3, y + 3, size - 6);
        int right = x + width - (action ? 19 : 0);
        if (action) p.Symbol("\uE76C", right + 1, y + 3, 22, TrayPanel.Muted);
        int active = g.Active;
        bool stale = (g.Account != null && g.Account.stale) ||
            (g.Windows.Length > 0 && g.Windows.All(w => w.status == "stale"));
        string activity = stale ? "数据已过期" : active > 0 ? active + " 个活跃会话" : "无活跃会话";
        int activityWidth = active > 9 ? 93 : 86;
        int statusX = right - activityWidth;
        p.Text(activity, statusX, y, activityWidth, size, 11, stale ? HudAmber : TrayPanel.Muted, false, 2);
        if (!stale && active > 0) p.Box(right - (active > 9 ? 83 : 76), y + 11, 6, 6, 3, TrayPanel.Green);

        int tx = x + size + 8;
        int available = statusX - tx - 4;
        int titleWidth;
        using (var f = new Font("Segoe UI Semibold", 15, FontStyle.Regular, GraphicsUnit.Pixel))
            titleWidth = (int)Math.Ceiling(p.G.MeasureString(g.Title, f).Width);
        p.Text(g.Title, tx, y, Math.Min(available, titleWidth), size, 15, TrayPanel.Ink, true);
        string plan = g.Plan;
        if (!String.IsNullOrWhiteSpace(plan))
        {
            int room = available - titleWidth - 4;
            int w;
            using (var f = Ui.Font(11, true)) w = Math.Min(room, (int)Math.Ceiling(p.G.MeasureString(plan, f).Width) + 12);
            if (w >= 34)
            {
                int px = tx + titleWidth + 1;
                p.Box(px, y + 4, w, 19, 6, Color.FromArgb(34, TrayPanel.Accent));
                p.Text(plan, px + 2, y + 4, w - 4, 19, 11, TrayPanel.Accent, true, 1);
            }
        }
    }

    internal static int ProviderRows(int count)
    {
        return count == 0 ? 32 : count == 1 ? 83 : 43 * count + 5;
    }
    internal int PaintProvider(TrayPanel p, Provider g, int y)
    {
        bool preview = p.Preview;
        int x = preview ? 17 : 26;
        int width = p.Width - 2 * x;
        int count = preview ? Math.Min(4, g.Windows.Length) : g.Windows.Length;
        bool solo = count == 1;
        int rows = ProviderRows(count);
        int height = 13 + 27 + rows + 14;
        if (!preview)
        {
            bool over = p.Hit(g.Title + " 详情", 12, y, p.Width - 24, height, () => Detail(g.Id));
            p.Box(12, y, p.Width - 24, height, 13, over ? HudHover : HudCard);
            y += 13;
        }
        ProviderTitle(p, g, x, y, width, !preview);
        y += 27;
        if (count == 0)
        {
            p.Text(AwaitingQuota ? "正在读取额度…" : "暂无额度数据", x, y + 7, width, 25, 12, TrayPanel.Muted);
            y += rows;
        }
        else if (solo)
        {
            var q = g.Windows[0];
            string kind = options.Remaining ? "剩余" : "已用";
            p.Text(WindowName(q, true) + "  ·  " + kind, x, y + 13, width - 113, 26, 13, TrayPanel.Ink);
            p.Text(Provider.Percent(q, options.Remaining), x + width - 117, y + 3, 117, 41, 28, Hue(q), true, 2);
            PaintMeter(p, q, options.Remaining, x, y + 45, width, 8);
            string text = ResetText(q, false), date = ResetText(q, true);
            p.Symbol("\uE823", x - 3, y + 60, 19, TrayPanel.Muted);
            p.Text(text, x + 20, y + 59, width - 129, 22, 12, TrayPanel.Muted);
            if (date != text) p.Text(date, x + width - 117, y + 59, 117, 22, 12, TrayPanel.Muted, false, 2);
            y += rows;
        }
        else
        {
            y += 5;
            foreach (var q in g.Windows.Take(count))
            {
                string name = WindowName(q, false) + (preview ? options.Remaining ? " · 剩余" : " · 已用" : "");
                p.Text(name, x, y + 2, width - 174, 26, 12, TrayPanel.Ink);
                p.Text(ResetText(q, false), x + width - 181, y + 2, 122, 26, 11, TrayPanel.Muted, false, 2);
                p.Text(Provider.Percent(q, options.Remaining), x + width - 62, y + 2, 62, 26, 14, Hue(q), true, 2);
                PaintMeter(p, q, options.Remaining, x, y + 31, width, 6);
                y += 43;
            }
        }
        return y + (preview ? 11 : 22);
    }

    int PaintCompactList(TrayPanel p, Provider[] providers, int y)
    {
        int width = p.Width - 34;
        string mode = options.Remaining ? "剩余" : "已用";
        p.Text(demo ? "SwiftHUD · 演示" : "SwiftHUD", 17, y, 135, 23, 15, TrayPanel.Ink, true);
        p.Text(providers.Sum(g => g.Active) + " 个活跃会话", 149, y, p.Width - 166, 23, 12, TrayPanel.Muted, false, 2);
        y += 32;
        foreach (var g in providers.Take(4))
        {
            var q = g.Primary;
            p.Box(17, y + 2, 25, 25, 7, g.Id == "cursor" ? HudTrack : Color.White);
            Ui.Logo(p.G, g, 20, y + 5, 19);
            p.Text(g.Title, 51, y, 108, 20, 13, TrayPanel.Ink, true);
            if (q != null)
            {
                p.Text(Provider.Short(q) + " " + mode + "  " + Provider.Percent(q, options.Remaining), 159, y, p.Width - 176, 20, 12, Hue(q), true, 2);
                PaintMeter(p, q, options.Remaining, 51, y + 25, width - 34, 5);
                p.Text(ResetText(q, false), 51, y + 32, width - 34, 19, 11, TrayPanel.Muted);
                y += 58;
            }
            else
            {
                p.Text(AwaitingQuota ? "读取中…" : "暂无额度", 160, y, p.Width - 177, 20, 12, TrayPanel.Muted, false, 2);
                y += 36;
            }
        }
        if (providers.Length > 4)
        {
            p.Text("另有 " + (providers.Length - 4) + " 个服务商", 17, y - 2, width, 22, 11, TrayPanel.Muted, false, 2);
            y += 26;
        }
        return y;
    }

    // View::recent in database/metering/spend.rs counts all token kinds
    // (including cache reads) over the preceding 24 hours, at list prices.
    int PaintUsage(TrayPanel p, Provider[] providers, int y)
    {
        var recent = providers.Where(g => g.Info != null && g.Info.recent != null).Select(g => g.Info.recent).ToArray();
        if (recent.Length == 0)
        {
            // Snapshot totals span all selected logs, not the current provider.
            if (String.IsNullOrEmpty(p.Source) && snapshot.totals != null && snapshot.totals.total > 0)
            {
                var totals = snapshot.totals;
                long tokens = Math.Max(0, totals.total - (options.IncludeCache ? 0 : totals.cacheRead));
                if (p.Preview) p.Rule(17, y, p.Width - 34);
                p.Text("累计 Token · " + (options.IncludeCache ? "含缓存" : "不含缓存读取"), 17, y + 7, p.Width - 135, 27, 12, TrayPanel.Muted);
                p.Text(Ui.Tokens(tokens), p.Width - 120, y + 7, 103, 27, 16, TrayPanel.Ink, true, 2);
                return y + 43;
            }
            if (p.Preview) return y + 5;
            p.Text("近 24 小时暂无用量记录", 17, y, p.Width - 34, 28, 12, TrayPanel.Muted);
            return y + 35;
        }
        var prices = new Dictionary<string, double>();
        foreach (var item in recent)
        {
            if (item.costs == null) continue;
            foreach (var part in item.costs)
            {
                double old;
                prices.TryGetValue(part.Key, out old);
                prices[part.Key] = old + part.Value;
            }
        }
        var cost = new StatisticsCost { amounts = prices, unpricedTokens = recent.Sum(row => row.unpricedTokens) };
        string display = StatisticsWindow.Price(cost);
        int x = 17, width = p.Width - 2 * x;
        if (p.Preview) p.Rule(x, y, width);
        y += p.Preview ? 10 : 4;
        p.Text("近 24h Token · 含缓存", x, y, 138, 19, 11, TrayPanel.Muted);
        p.Text(cost.unpricedTokens > 0 ? "API 估算 · 含未计价项" : "API 估算", x + 132, y, width - 132, 19, 11, TrayPanel.Muted, false, 2);
        p.Text(Ui.Tokens(recent.Sum(row => row.tokens)), x, y + 19, 112, 28, 17, TrayPanel.Ink, true);
        p.Text(display, x + 101, y + 19, width - 101, 28, display.Length > 14 ? 13 : 17, TrayPanel.Ink, true, 2);
        return y + (p.Preview ? 59 : 56);
    }

    int PaintActions(TrayPanel p, int y)
    {
        p.Rule(15, y, p.Width - 30);
        y += 10;
        bool over = p.Hit("悬浮窗", 12, y, 93, 34, Toggle, false);
        if (over) p.Box(12, y, 93, 34, 8, TrayPanel.Surface);
        p.Box(18, y + 8, 32, 18, 9, options.Floating ? Color.FromArgb(37, 168, 128) : HudTrack);
        p.Box(options.Floating ? 34 : 20, y + 10, 14, 14, 7, TrayPanel.Ink);
        p.Text("悬浮窗", 55, y, 51, 34, 12, TrayPanel.Ink);
        p.Button("统计", 117, y, 55, 34, Stats);
        p.Button("主窗口", 179, y, 68, 34, ToolBridge.Show);
        if (p.Hit("设置", 265, y, 36, 34, Settings)) p.Box(265, y, 36, 34, 9, HudHover);
        p.Symbol("\uE713", 266, y, 34, TrayPanel.Muted);
        if (p.Hit("退出 SwiftHUD", 312, y, 36, 34, ToolBridge.Quit)) p.Box(312, y, 36, 34, 9, HudHover);
        p.Symbol("\uE7E8", 313, y, 34, TrayPanel.Muted);
        return y + 11 + 34;
    }
}
