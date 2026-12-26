using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;

internal sealed partial class StatisticsWindow
{
    static void Write(Graphics g, string str, Font font, Color color, float x, float y, float w, float h,
        StringAlignment align = StringAlignment.Near)
    {
        if (String.IsNullOrEmpty(str) || w <= 0 || h <= 0) return;
        using (var ink = new SolidBrush(color))
        using (var fmt = new StringFormat {
            FormatFlags = StringFormatFlags.NoWrap | StringFormatFlags.LineLimit,
            Alignment = align, LineAlignment = StringAlignment.Center, Trimming = StringTrimming.EllipsisCharacter })
            g.DrawString(str, font, ink, new RectangleF(x, y, w, h), fmt);
    }

    static void Round(Graphics g, RectangleF r, float radius, Color fill, Color? stroke = null)
    {
        if (r.Width <= 0 || r.Height <= 0) return;
        float d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
        using (var shape = new GraphicsPath())
        using (var b = new SolidBrush(fill))
        {
            shape.AddArc(r.Left, r.Top, d, d, 180, 90);
            shape.AddArc(r.Right - d, r.Top, d, d, 270, 90);
            shape.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            shape.AddArc(r.Left, r.Bottom - d, d, d, 90, 90);
            shape.CloseFigure();
            g.FillPath(b, shape);
            if (stroke.HasValue) using (var pen = new Pen(stroke.Value, 1)) g.DrawPath(pen, shape);
        }
    }

    static void Dot(Graphics g, float x, float y, Color color)
    {
        using (var brush = new SolidBrush(color)) g.FillEllipse(brush, x - 3.5f, y - 3.5f, 7, 7);
    }

    static void Bar(Graphics g, float x, float y, float width, double fraction, Color color)
    {
        Round(g, new RectangleF(x, y - 3, width, 6), 3, Border);
        if (fraction > 0) Round(g, new RectangleF(x, y - 3, Math.Max(2, width * (float)Math.Min(1, fraction)), 6), 3, color);
    }

    void Card(Graphics g, RectangleF r, string text, string summary = null, float left = 173)
    {
        Round(g, r, 9, Desk.Card, Border);
        Write(g, text, title, Ink, r.X + 11, r.Y + 3, left, 30);
        Write(g, summary, small, Muted, r.X + left + 10, r.Y + 3, r.Width - left - 21, 30, StringAlignment.Far);
    }

    void Empty(Graphics g, RectangleF r, string text)
    {
        Write(g, text, label, Muted, r.X + 10, r.Y + 28, r.Width - 20, r.Height - 34, StringAlignment.Center);
    }

    void DrawKpis(Graphics g, RectangleF r)
    {
        Round(g, r, 9, Desk.Card, Border);
        var total = stats.totals ?? new StatisticsTotal();
        var t = total.tokens ?? new StatisticsTokens();
        long nonCache = t.input + t.output + t.reasoning + t.cacheWrite, withCache = nonCache + t.cacheRead;
        var today = (stats.recent ?? new StatisticsPeriod[0]).FirstOrDefault(p => p.id == "today");
        var now = today == null || today.totals == null ? new StatisticsTotal() : today.totals;
        int sessions = stats.sessionCount ?? (stats.providers ?? new StatisticsProvider[0]).Sum(p => p.sessionCount ?? 0);
        bool partial = stats.coverage != null && (stats.coverage.state == "partial" || stats.coverage.state == "unavailable");
        string[] labels = { (includeCache ? "总 Token（含缓存）" : "非缓存 Token") + (partial ? " · 不完整" : ""),
            total.cost != null && total.cost.unpricedTokens > 0 ? "API 估算 · 含未计价项" : "API 估算费用", "缓存读取", "新增输入 / 输出", "活跃会话" };
        string[] main = { Tokens(includeCache ? withCache : nonCache), Price(total.cost), Tokens(t.cacheRead),
            Tokens(t.input) + " / " + Tokens(t.output), sessions.ToString() };
        string[] notes = { (includeCache ? "非缓存 " : "含缓存 ") + Tokens(includeCache ? nonCache : withCache),
            "今日 " + Price(now.cost), "写入 " + Tokens(t.cacheWrite),
            t.reasoning > 0 ? "推理 " + Tokens(t.reasoning) : "无推理计数", "今日 Token " + Tokens(now.selectedTokens) };
        float width = r.Width / 5;
        for (int i = 0; i < 5; i++)
        {
            float x = r.X + i * width;
            if (i > 0) using (var pen = new Pen(Border)) g.DrawLine(pen, x, r.Y + 17, x, r.Bottom - 17);
            Write(g, labels[i], label, Muted, x + 14, r.Y + 5, width - 18, 22);
            Font type = i == 3 && width < 220 ? heading : value;
            if (i == 1 && g.MeasureString(main[i], type).Width > width - 18)
            {
                type = title;
                if (g.MeasureString(main[i], type).Width > width - 18) main[i] = Price(total.cost, true);
            }
            Write(g, main[i], type, i == 0 ? Blue : Ink, x + 13, r.Y + 26, width - 18, 32);
            Write(g, notes[i], small, Muted, x + 14, r.Y + 58, width - 18, 22);
        }
        if (partial) hits.Add(new Hit { Region = new RectangleF(r.X, r.Y, width, r.Height),
            Tip = stats.coverage.notice ?? "当前时段数据不完整" });
        hits.Add(new Hit { Region = new RectangleF(r.X + width, r.Y, width, r.Height),
            Tip = "当前时段 " + PriceInfo(total.cost) + "\n今日 " + PriceInfo(now.cost) +
                "\n各币种分别列出，未进行汇率换算。费用包含缓存读取。" });
    }

    void DrawGroups(Graphics g, RectangleF bounds)
    {
        int pages = (groups.Length + pageSize - 1) / pageSize;
        if (pages > 1)
        {
            float x = bounds.Right - 54;
            bounds.Width -= 64;
            Write(g, (quotaPage + 1) + " / " + pages, small, Muted, x, bounds.Y + (bounds.Height - 23) / 2, 54, 23, StringAlignment.Center);
            for (int step = -1; step <= 1; step += 2)
            {
                int direction = step;
                var button = new RectangleF(x, step == -1 ? bounds.Top : bounds.Bottom - 34, 54, 34);
                Round(g, button, 5, button.Contains(mouse) ? Border : Desk.Card, Border);
                string text = step == -1 ? "上一页" : "下一页";
                Write(g, text, small, Blue, button.X, button.Y, button.Width, button.Height, StringAlignment.Center);
                hits.Add(new Hit { Region = button, Tip = text + "额度", Click = () => {
                    quotaPage = (quotaPage + direction + pages) % pages;
                    Invalidate();
                } });
            }
        }
        float width = (bounds.Width + 10) / Math.Min(groups.Length, pageSize) - 10;
        int index = 0;
        foreach (var group in groups.Skip(quotaPage * pageSize).Take(pageSize))
        {
            var r = new RectangleF(bounds.X + (width + 10) * index++, bounds.Y, width, bounds.Height);
            var account = group.Account;
            var accent = ColorOf(group.Id);
            bool selected = vendor == group.Id;
            bool hover = r.Contains(mouse);
            Round(g, r, 9, Desk.Card, selected || hover ? accent : Border);
            if(group.Id=="codex") Round(g,new RectangleF(r.X+7,r.Y+7,22,22),6,Color.White);
            Ui.Logo(g, group, (int)r.X + 9, (int)r.Y + 9, 18);
            int credits = account == null || account.resetCredits == null ? 0 : account.resetCredits.availableCount;
            string plan = account == null ? "" : account.planLabel ?? account.plan;
            string extra = credits == 0 ? "" : "重置卡 ×" + credits;
            float size = Math.Min(r.Width - 35 - (credits > 0 ? 59 : 0), g.MeasureString(group.Title, title).Width + 4);
            Write(g, group.Title, title, Ink, r.X + 31, r.Y + 4, size, 27);
            Write(g, plan, small, Muted, r.X + 34 + size, r.Y + 4, width - size - 40 - (credits > 0 ? 63 : 0), 27);
            Write(g, extra, small, Blue, r.Right - 79, r.Y + 4, 70, 27, StringAlignment.Far);
            float row = Math.Min(25, (r.Height - 36) / Math.Max(1,Math.Min(4, group.Windows.Length)));
            int k = 0;
            foreach (var q in group.Windows.Take(4))
            {
                float y = r.Y + 31 + (k++ + .5f) * row;
                string tag = group.Windows.Count(w=>TagOf(w)==TagOf(q))>1 ? Provider.Label(q) : TagOf(q), reset = Countdown(q.resetAt);
                double pct = Percent(q.usedPercent ?? 0, remaining);
                Color color = Dashboard.Hue(q);
                float left = width > 188 ? 56 : 46;
                Write(g, tag, small, Muted, r.X + 10, y - 11, left - 9, 22);
                if (width > 154) Bar(g, r.X + left, y, width - left - 108, q.usedPercent.HasValue ? pct / 100 : 0, color);
                Write(g, q.usedPercent.HasValue ? Math.Round(pct) + "%" : "—", small, color,
                    r.Right - 107, y - 11, 42, 22, StringAlignment.Far);
                Write(g, reset, small, Muted, r.Right - 65, y - 11, 56, 22, StringAlignment.Far);
            }
            string id = group.Id;
            var desc = group.Title + "   " + plan + (selected ? "   点击取消筛选" : "   点击筛选");
            foreach (var q in group.Windows)
                desc += "\n" + LabelOf(q) + "   " + (q.usedPercent.HasValue ? "已用 " + q.usedPercent.Value.ToString("F1") + "%" : "—") +
                    "   重置 " + Countdown(q.resetAt) + (q.status == "stale" ? "   已过期" : "");
            hits.Add(new Hit { Region = r, Tip = desc, Click = () => SelectProvider(vendor == id ? null : id) });
        }
    }

    sealed class Detail
    {
        public string Id, Name;
        public StatisticsTokens Tokens;
        public long Count;
        public StatisticsCost Cost;
        public bool Priced { get { return Cost != null && Cost.amounts != null && Cost.amounts.Count != 0; } }
        public double Amount { get { return Priced && Cost.amounts.Count == 1 ? Cost.amounts.Values.First() : 0; } }
    }

    static bool UseTokenShares(Detail[] rows)
    {
        return rows.Any(d => !d.Priced || d.Cost.unpricedTokens > 0) ||
            rows.SelectMany(d => d.Cost.amounts.Keys).Distinct().Count() != 1 || rows.All(d => d.Amount == 0);
    }

    void Breakdown(Graphics g, RectangleF r, bool models)
    {
        IEnumerable<Detail> source;
        if (models)
            source = (stats.models ?? new StatisticsModel[0]).Select(m => new Detail {
                Id = m.provider, Name = m.name, Tokens = m.tokens, Count = m.selectedTokens, Cost = m.cost });
        else
            source = (stats.providers ?? new StatisticsProvider[0]).Select(p => new Detail {
                Id = p.id, Name = p.name, Tokens = p.tokens, Count = p.selectedTokens, Cost = p.cost });
        var rows = source.Where(d => d.Count > 0 || d.Priced).ToArray();
        bool byTokens = UseTokenShares(rows);
        Func<Detail, double> metric = d => byTokens ? d.Count : d.Amount;
        string basis = byTokens ? "Token" : "费用";
        Card(g, r, models ? "主要模型明细" : "按 Agent 分布",
            models ? "按 " + basis + " 排序 · 有效模型前五" : basis + " 占比   ·   缓存命中   ·   Token   ·   估算");
        if (rows.Length == 0) { Empty(g, r, "当前时段无数据"); return; }
        double sum = rows.Sum(metric);
        float h = Math.Min(36, (r.Height - 39) / 5);
        int i = 0;
        foreach (var d in rows.OrderByDescending(metric).Take(5))
        {
            float y = r.Y + 33 + i++ * h;
            var zone = new RectangleF(r.X + 7, y, r.Width - 14, h);
            if (zone.Contains(mouse)) Round(g, zone, 4, Paper);
            var color = ColorOf(d.Id);
            if (models)
            {
                Round(g, new RectangleF(r.X + 12, y + (h - 17) / 2, 31, 17), 4, Color.FromArgb(43, color));
                Write(g, Short(d.Id), small, Ink, r.X + 12, y - 1, 31, h + 2, StringAlignment.Center);
                Write(g, d.Name, label, Ink, r.X + 49, y - 1, r.Width - 230, h + 2);
            }
            else
            {
                Dot(g, r.X + 16, y + h / 2, color);
                Write(g, d.Name, label, Ink, r.X + 25, y - 1, 98, h + 2);
                Bar(g, r.X + 126, y + h / 2, r.Width - 362, sum > 0 ? metric(d) / sum : 0, color);
                Write(g, HitRate(d.Tokens), small, Muted, r.Right - 235, y - 1, 57, h + 2, StringAlignment.Far);
            }
            Write(g, Tokens(d.Count), label, Muted, r.Right - 177, y - 1, 74, h + 2, StringAlignment.Far);
            Write(g, Price(d.Cost, true), label, Ink, r.Right - 104, y - 1, 94, h + 2, StringAlignment.Far);
            hits.Add(new Hit { Region = zone, Tip = d.Name + "    " + d.Count.ToString("N0") + " Token\n" +
                "费用 " + PriceInfo(d.Cost) + (sum <= 0 ? "" : "    " + basis + " 占比 " + (metric(d) / sum).ToString("P1")) +
                "    缓存命中 " + HitRate(d.Tokens) });
        }
    }

    static readonly int[] OpacityLevels = { 0, 72, 133, 194, 250 };

    void Heatmap(Graphics g, RectangleF r, bool hourly)
    {
        var hm = stats.heatmap;
        string summary = "0h   ·   6h   ·   12h   ·   18h   ·   23h";
        if (!hourly)
            summary = "活跃 " + calendar.Active + " 天  ·  连续 " + calendar.Streak + " 天  ·  均 " + Tokens(calendar.Average) +
                (calendar.Peak == null ? "" : "  ·  峰 " + calendar.Peak.Date.ToString("MM/dd") + " " + Tokens(calendar.Peak.Count));
        Card(g, r, hourly ? "7 × 24 时段热力图" : "日历热力图 · 近 24 周", summary, 157);
        if (hourly && hm == null) { Empty(g, r, "暂无时段热力图数据"); return; }
        const string week = "一二三四五六日";
        float w = (r.Width - 42) / 24, h = (r.Height - 43) / 7;
        for (int row = 0; row < 7; row++)
        {
            float y = r.Y + 34 + h * row;
            Write(g, week[row].ToString(), small, Muted, r.X + 11, y + h / 2 - 11, 20, 22);
            for (int col = 0; col < 24; col++)
            {
                int level;
                string tip;
                if (hourly)
                {
                    level = Intensity(GridValue(hm.intensity, row, col));
                    long n = GridValue(hm.tokens, row, col);
                    tip = "周" + week[row] + "  " + col.ToString("D2") + ":00    " + n.ToString("N0") + " Token";
                }
                else
                {
                    int idx = col * 7 + row;
                    if (idx >= calendar.Days.Length) continue;
                    Day d = calendar.Days[idx];
                    level = d.Level;
                    tip = d.Date.ToString("yyyy-MM-dd") + "    " + d.Count.ToString("N0") + " Token\n" +
                        BucketPrice(d.Price) + "    " + d.Sessions + " 个会话";
                }
                var box = new RectangleF(r.X + 31 + col * w, y, w - 3, h - 2.5f);
                Round(g, box, 2.5f, level > 0 ? Color.FromArgb(OpacityLevels[level], Accent) : Desk.Rim,
                    box.Contains(mouse) ? Ink : (Color?)null);
                hits.Add(new Hit { Region = box, Tip = tip });
            }
        }
    }
}
