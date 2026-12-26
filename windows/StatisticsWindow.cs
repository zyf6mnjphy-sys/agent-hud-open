using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;
using System.Windows.Forms;

// A single dense overview. All drawing uses logical units so the same layout
// fits a small laptop screen, a high-DPI desktop, or a maximized window.
internal sealed partial class StatisticsWindow : Form
{
    static readonly Color Ink=Desk.Ink, Muted=Desk.Muted, Blue=Desk.Accent, Border=Desk.Rim, Paper=Desk.Bg;
    static readonly Color[] Colors = {
        Color.FromArgb(230,125,77), Color.FromArgb(41,194,138), Color.FromArgb(102,138,250),
        Color.FromArgb(166,133,245), Color.FromArgb(71,133,242), Color.FromArgb(40,159,187) };
    static readonly int[] Periods = { 1, 7, 30, 90, 364 };
    static readonly string[] Ranges = { "今天", "近 7 天", "近 30 天", "近 90 天", "近一年" };
    static readonly int[] Spans = { 6, 24, 168 };
    static readonly string[] SpanLabels = { "6h", "24h", "7d" };
    readonly Engine engine;
    readonly Button[] range = new Button[Periods.Length];
    readonly Button cache = ButtonOf(""), quota = ButtonOf(""), refresh = ButtonOf("刷新");
    readonly ComboBox agent = new DeskCombo { DropDownStyle = ComboBoxStyle.DropDownList, FlatStyle = FlatStyle.Flat };
    readonly Timer clock = new Timer { Interval = 15000 };
    readonly ToolTip hint = new ToolTip { InitialDelay = 150, ReshowDelay = 50, AutoPopDelay = 12000 };
    readonly List<Hit> hits = new List<Hit>();
    readonly Font small = TextFont(11.5f), label = TextFont(13f), title = TextFont(14f, true),
        value = TextFont(19f, true), heading = TextFont(16f, true);
    readonly List<string> ids = new List<string>();
    readonly float screenScale;
    float scale = 1;
    int period = 3, historyRange = 1, version, historyVersion;
    bool remaining, includeCache, parentCache, parentRemaining, rebuilding, loading, loadingHistory, stale;
    string vendor, error, historyError;
    SnapshotResponse model;
    StatisticsResponse stats;
    QuotaHistoryResponse history;
    CalendarData calendar;
    DateTime day, fetchedUtc;
    Provider[] groups = new Provider[0];
    int quotaPage, pageSize = 5;
    PointF mouse = new PointF(-1, -1);
    string lastTip;
    Color Accent { get { return ColorOf(vendor); } }
    public Action<bool, bool> PreferencesChanged { get; set; }
    public Action SnapshotRefreshRequested { get; set; }

    sealed class Hit
    {
        public RectangleF Region;
        public Action Click;
        public string Tip;
    }

    static Color ColorOf(string id)
    {
        int i = Rank(id);
        return i < Colors.Length ? Colors[i] : id == null ? Color.FromArgb(34, 178, 126) : Blue;
    }

    static Font TextFont(float size, bool bold = false)
    {
        return new Font("Microsoft YaHei UI", size, bold ? FontStyle.Bold : FontStyle.Regular, GraphicsUnit.Pixel);
    }

    static Button ButtonOf(string text)
    {
        var b = new DeskButton { Text = text, FlatStyle = FlatStyle.Flat, BackColor = Desk.Card, ForeColor = Ink, Cursor = Cursors.Hand };
        b.FlatAppearance.BorderSize = 0;
        return b;
    }

    public StatisticsWindow(Engine engine, SnapshotResponse snapshot, bool includeCache)
    {
        this.engine = engine;
        Text = "SwiftHUD  ·  用量统计";
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.None;
        BackColor = Paper;
        DoubleBuffered = true;
        ResizeRedraw = true;
        using (var g = CreateGraphics()) screenScale = Math.Max(1f, g.DpiX / 96f);
        var area = Screen.FromPoint(Cursor.Position).WorkingArea;
        MinimumSize = new Size(Math.Min(area.Width, 924), Math.Min(area.Height, 678));
        ClientSize = new Size(Math.Min(area.Width - 36, (int)(1152 * screenScale)),
            Math.Min(area.Height - 76, (int)(808 * screenScale)));
        this.includeCache = parentCache = includeCache;
        remaining = parentRemaining = snapshot != null && snapshot.settings != null && snapshot.settings.quotaDisplay == "remaining";
        agent.SelectedIndexChanged += delegate {
            if (!rebuilding && agent.SelectedIndex >= 0) SelectProvider(ids[agent.SelectedIndex]);
        };
        agent.AccessibleName = "按 Agent 筛选";
        for (int i = 0; i < range.Length; ++i)
        {
            int idx = i;
            range[i] = ButtonOf(Ranges[i]);
            range[i].Click += delegate {
                if (period == idx) return;
                period = idx;
                ResetSelection();
            };
            Controls.Add(range[i]);
        }
        cache.Click += delegate {
            if (PreferencesChanged != null) PreferencesChanged(!this.includeCache, remaining);
            else { this.includeCache = !this.includeCache; ResetSelection(); }
        };
        quota.Click += delegate {
            if (PreferencesChanged != null) PreferencesChanged(this.includeCache, !remaining);
            else { remaining = !remaining; Header(); Invalidate(); }
        };
        refresh.Click += delegate { LoadOverview(true); LoadHistory(); };
        Controls.AddRange(new Control[] { cache, quota, refresh, agent });
        Resize += delegate { LayoutToolbar(); };
        Desk.Apply(this);
        UpdateSnapshot(snapshot, includeCache);
        Header();
        LayoutToolbar();
        Shown += delegate {
            if (engine == null) return;
            LoadOverview(false);
            LoadHistory();
            clock.Start();
        };
        clock.Tick += delegate {
            if (day != DateTime.Today) ResetSelection();
            else if (!loading && (stats == null || stale || NeedsRefresh(fetchedUtc, DateTime.UtcNow))) LoadOverview(false);
            if (!loadingHistory) LoadHistory();
            Invalidate();
        };
        Disposed += delegate {
            clock.Dispose(); hint.Dispose();
            small.Dispose(); label.Dispose(); title.Dispose(); value.Dispose(); heading.Dispose();
            if (toolbarFont != null) toolbarFont.Dispose();
        };
    }

    Font toolbarFont;

    void LayoutToolbar()
    {
        if (ClientSize.Width < 30 || ClientSize.Height < 30) return;
        scale = Math.Min(Math.Max(screenScale, Math.Min(ClientSize.Width / 1180f, ClientSize.Height / 810f)),
            Math.Min(ClientSize.Width / 1000f, ClientSize.Height / 732f));
        float w = ClientSize.Width / scale;
        if (toolbarFont == null || Math.Abs(toolbarFont.Size - 13 * scale) > .25f)
        {
            var old = toolbarFont;
            toolbarFont = TextFont(13 * scale);
            foreach (Control c in Controls) c.Font = toolbarFont;
            if (old != null) old.Dispose();
        }
        for (int i = 0; i < range.Length; i++) Place(range[i], 117 + 70 * i, 12, 69, 32);
        Place(agent, 483, 15, Math.Min(195, w - 824), 28);
        Place(cache, w - 310, 12, 108, 32);
        Place(quota, w - 195, 12, 108, 32);
        Place(refresh, w - 80, 12, 65, 32);
    }

    void Place(Control c, float x, float y, float w, float h)
    {
        c.SetBounds((int)(scale * x), (int)(scale * y), (int)(scale * w), (int)(scale * h));
    }

    void Header()
    {
        for (int i = 0; i < range.Length; i++)
        {
            range[i].BackColor = i == period ? Desk.Blue : Desk.Card;
            range[i].ForeColor = i == period ? Color.White : Muted;
        }
        cache.Text = includeCache ? "Token 含缓存" : "Token 非缓存";
        quota.Text = remaining ? "限额 · 剩余 %" : "限额 · 已用 %";
        refresh.BackColor = Desk.Blue;
        refresh.ForeColor = Color.White;
    }

    void BuildProviders()
    {
        var names = new Dictionary<string, string>();
        if (agent.DroppedDown) return;
        if (stats != null && stats.available != null && stats.available.providers != null)
            foreach (var p in stats.available.providers)
                if (!String.IsNullOrEmpty(p.id) && !String.Equals(p.id, "gemini", StringComparison.OrdinalIgnoreCase))
                    names[p.id] = p.name ?? p.id;
        foreach (var g in groups) if (!names.ContainsKey(g.Id)) names[g.Id] = g.Title;
        if (vendor != null && !names.ContainsKey(vendor)) names[vendor] = vendor;
        var sorted = names.Keys.OrderBy(Rank).ThenBy(x => x).ToList();
        if (ids.Count == sorted.Count + 1 && sorted.SequenceEqual(ids.Skip(1)) &&
            sorted.Select(k => names[k]).SequenceEqual(agent.Items.Cast<string>().Skip(1))) return;
        rebuilding = true;
        agent.BeginUpdate();
        try
        {
            agent.Items.Clear();
            ids.Clear();
            ids.Add(null);
            agent.Items.Add("全部 Agent");
            foreach (string key in sorted)
            {
                ids.Add(key);
                agent.Items.Add(names[key]);
            }
            agent.SelectedIndex = ids.IndexOf(vendor);
        }
        finally { agent.EndUpdate(); rebuilding = false; }
    }

    public void UpdateSnapshot(SnapshotResponse snapshot, bool includeCache)
    {
        if (IsDisposed) return;
        bool revision = model != null && snapshot != null && model.statisticsRevision != snapshot.statisticsRevision;
        bool showRemaining = snapshot != null && snapshot.settings != null && snapshot.settings.quotaDisplay == "remaining";
        if (showRemaining != parentRemaining)
        {
            parentRemaining = remaining = showRemaining;
            Header();
        }
        bool change = parentCache != includeCache;
        parentCache = includeCache;
        if (change) this.includeCache = includeCache;
        model = snapshot ?? new SnapshotResponse();
        groups = Provider.Groups(model).Where(p => p.Windows.Length > 0).ToArray();
        BuildProviders();
        if (change) ResetSelection();
        else if (Visible && revision)
        {
            if (loading) stale = true;
            else LoadOverview(false);
        }
        Invalidate();
    }

    void SelectProvider(string id)
    {
        if (vendor == id) return;
        vendor = id;
        if (id != null)
        {
            int index = Array.FindIndex(groups, q => q.Id == id);
            if (index >= 0) quotaPage = index / pageSize;
        }
        agent.SelectedIndex = ids.IndexOf(vendor);
        ResetSelection();
    }

    void ResetSelection()
    {
        stats = null;
        calendar = null;
        Header();
        Invalidate();
        LoadOverview(false);
    }

    // Only the latest request may update the surface. Both halves must agree
    // on provider, token filter and local day, even across a midnight rollover.
    async void LoadOverview(bool force)
    {
        if (engine == null || IsDisposed) return;
        int request = ++version;
        day = DateTime.Today;
        stale = false;
        error = null;
        loading = true;
        refresh.Text = "加载中";
        Invalidate();
        try
        {
            if (force)
            {
                await engine.Refresh();
                if (!IsDisposed && SnapshotRefreshRequested != null) SnapshotRefreshRequested();
            }
            if (IsDisposed || request != version) return;
            DateTime started = DateTime.UtcNow;
            var result = await engine.Statistics(Periods[period], vendor, includeCache);
            if (IsDisposed || request != version) return;
            var daily = await engine.Statistics(168, vendor, includeCache);
            if (IsDisposed || request != version) return;
            if (day != DateTime.Today) { ResetSelection(); return; }
            if (result == null || daily == null) throw new InvalidOperationException("没有收到统计数据。");
            calendar = new CalendarData(daily.buckets ?? new StatisticsBucket[0], day);
            stats = result;
            fetchedUtc = started;
            BuildProviders();
        }
        catch (Exception ex) { if (request == version) error = ex.Message; }
        finally
        {
            if (!IsDisposed && request == version)
            {
                loading = false;
                refresh.Text = error == null ? "刷新" : "重试";
                hint.SetToolTip(refresh, error);
                Invalidate();
            }
        }
    }

    async void LoadHistory()
    {
        if (engine == null || IsDisposed) return;
        int request = ++historyVersion;
        loadingHistory = true;
        historyError = null;
        try
        {
            var result = await engine.History(Spans[historyRange]);
            if (request == historyVersion) history = result;
        }
        catch (Exception ex) { if (request == historyVersion) historyError = ex.Message; }
        finally
        {
            if (!IsDisposed && request == historyVersion) { loadingHistory = false; Invalidate(); }
        }
    }

    Hit UnderMouse() { return hits.LastOrDefault(h => h.Region.Contains(mouse)); }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        mouse = new PointF(e.X / scale, e.Y / scale);
        var hit = UnderMouse();
        Cursor = hit != null && hit.Click != null ? Cursors.Hand : Cursors.Default;
        string tip = hit == null ? null : hit.Tip;
        if (tip != lastTip)
        {
            lastTip = tip;
            hint.SetToolTip(this, tip);
            Invalidate();
        }
    }

    protected override void OnMouseLeave(EventArgs e)
    {
        mouse = new PointF(-1, -1);
        lastTip = null;
        hint.SetToolTip(this, null);
        Invalidate();
        base.OnMouseLeave(e);
    }

    protected override void OnMouseClick(MouseEventArgs e)
    {
        base.OnMouseClick(e);
        if (e.Button != MouseButtons.Left) return;
        mouse = new PointF(e.X / scale, e.Y / scale);
        var hit = UnderMouse();
        if (hit != null && hit.Click != null) hit.Click();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        if (ClientSize.Width < 100 || ClientSize.Height < 100 || scale <= 0) return;
        DrawOverview(e.Graphics, ClientSize.Width / scale, ClientSize.Height / scale, scale);
    }

    void DrawOverview(Graphics g, float w, float h, float factor)
    {
        hits.Clear();
        var state = g.Save();
        g.ScaleTransform(factor, factor);
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        g.Clear(Paper);
        using(var rule=new Pen(Border)) g.DrawLine(rule,14,55,w-14,55);
        Write(g, "用量统计", heading, Ink, 19, 0, 95, 56);
        if (stats == null)
        {
            Write(g, loading ? "正在加载总览数据…" : error ?? "暂无总览数据，请点击刷新。",
                title, Muted, 25, 65, w - 50, h - 75, StringAlignment.Center);
            g.Restore(state);
            return;
        }
        float col = (w - 36) / 2f, right = 24 + col;
        float y = 67;
        DrawKpis(g, new RectangleF(12, y, w - 24, 88));
        y += 98;
        if (groups.Length > 0)
        {
            int capacity = Math.Max(1, Math.Min(5, (int)((w - 83) / 196)));
            if (pageSize != capacity)
            {
                int firstVisible = quotaPage * pageSize;
                if (vendor != null) firstVisible = Math.Max(0, Array.FindIndex(groups, q => q.Id == vendor));
                quotaPage = firstVisible / capacity;
                pageSize = capacity;
            }
            quotaPage = Math.Min(quotaPage, (groups.Length - 1) / pageSize);
            float height = groups.Any(v => v.Windows.Length >= 4) ? 116 : 98;
            DrawGroups(g, new RectangleF(12, y, w - 24, height));
            y += height + 10;
        }
        float space = h - y - 32;
        float trend = space * .365f, heat = space * .308f;
        DrawHistory(g, new RectangleF(12, y, col, trend));
        DrawTokens(g, new RectangleF(right, y, col, trend));
        y += trend + 10;
        Heatmap(g, new RectangleF(12, y, col, heat), false);
        Heatmap(g, new RectangleF(right, y, col, heat), true);
        y += heat + 10;
        Breakdown(g, new RectangleF(12, y, col, h - y - 12), false);
        Breakdown(g, new RectangleF(right, y, col, h - y - 12), true);
        g.Restore(state);
    }
}
