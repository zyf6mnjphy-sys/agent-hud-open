using System;
using System.IO;
using System.Windows.Forms;
using System.Drawing;
using System.Linq;
using System.Threading.Tasks;

internal sealed partial class Dashboard : Form
{
    readonly Engine engine;
    readonly bool demo;
    readonly Options options;
    readonly Modules modules;
    readonly Capsule capsule;
    readonly Timer timer = new Timer { Interval = 2000 };
    readonly Label state = new Label { ForeColor = Ui.Muted, AutoEllipsis = true };
    readonly Panel usage=new Panel { Dock=DockStyle.Top };
    readonly DeskSwitch floating=new DeskSwitch { Text="悬浮条" };
    bool sized;
    readonly Overview overview;
    readonly Button mode, refresh;
    readonly float scale;
    SnapshotResponse snapshot = new SnapshotResponse();
    Provider[] groups = new Provider[0];
    Details details;
    string vendor;
    StatisticsWindow statistics;
    Preferences preferences;
    bool pending, force, refreshQueued, closing, ready;
    readonly DateTime started = DateTime.UtcNow;
    bool AwaitingQuota
    {
        get { return !demo && (DateTime.UtcNow-started).TotalSeconds < 15 && !groups.Any(g => g.Windows.Length > 0); }
    }

    string HubStatus()
    {
        if (demo) return "演示环境";
        if (!ready) return "正在连接引擎";
        if (AwaitingQuota) return "正在读取额度…";
        var sources = groups.Where(g => g.Primary != null).ToArray();
        if (sources.Length == 1)
        {
            var group = sources[0];
            var q = group.Primary;
            if (q.status == "stale") return group.Title + " · 额度已过期";
            if (q.usedPercent.HasValue)
                return group.Title + "  " + Provider.Short(q) + (options.Remaining ? " 剩余 " : " 已用 ") +
                    Provider.Percent(q,options.Remaining);
        }
        return groups.Length + " 个智能体   ·   " + groups.Sum(g => g.Active) + " 个活跃会话";
    }

    Dashboard(bool sample)
    {
        demo = sample || ToolBridge.Smoke;
        engine = new Engine(demo);
        options = demo ? new Options { Modules = false } : Options.Read();
        Text = "SwiftHUD" + (demo ? "    /    演示数据" : "");
        Font = Ui.Font(14);
        ForeColor = Ui.Ink; BackColor = Desk.Bg;
        AutoScaleMode = AutoScaleMode.None;
        using (var g = CreateGraphics()) scale = g.DpiX/96f;
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize=new Size(Px(508),Px(415));
        MinimumSize=new Size(Px(494),Px(373));
        overview=new Overview(this,scale);
        var header=new Panel { Dock=DockStyle.Top, Height=Px(78), Width=ClientSize.Width };
        header.Paint+=(s,e)=>Desk.Logo(e.Graphics,Px(17),Px(19),Px(40));
        var title=new Label { Text=demo ? "SwiftHUD   ·   演示" : "SwiftHUD", Font=Ui.Font(Px(19),true),
            AutoSize=true,Location=new Point(Px(65),Px(12)) };
        state.Text="正在启动本地引擎…";
        state.Font=Ui.Font(Px(12));
        state.SetBounds(Px(66),Px(42),ClientSize.Width-Px(246),Px(25));
        mode=Ui.Button("",(s,e)=>{ options.Remaining=!options.Remaining; Apply(); });
        refresh=Ui.Button("刷新",async (s,e)=>await Poll(true));
        foreach(var b in new[]{mode,refresh})
        {
            b.AutoSize=false; b.Font=Ui.Font(Px(13));
            b.SetBounds(ClientSize.Width-Px(b==mode ? 172 : 90),Px(23),Px(74),Px(32));
            b.Anchor=AnchorStyles.Right|AnchorStyles.Top; b.BackColor=Desk.Card;
        }
        mode.ForeColor=Desk.Accent;
        state.Anchor=AnchorStyles.Left|AnchorStyles.Top|AnchorStyles.Right;
        header.Controls.AddRange(new Control[]{title,state,mode,refresh});
        var footer=new Panel { Dock=DockStyle.Bottom,Height=Px(160), Width=ClientSize.Width };
        usage.Height=Px(99);
        usage.Paint+=PaintUsageCard;
        usage.Resize+=(s,e)=>usage.Invalidate();
        footer.Controls.Add(usage);
        floating.Font=Ui.Font(Px(13));
        floating.SetBounds(Px(20),Px(110),Px(116),Px(34));
        floating.Click+=(s,e)=>Toggle();
        footer.Controls.Add(floating);
        Button[] actions={ Ui.Button("用量统计",(s,e)=>Stats()),Ui.Button("设置",(s,e)=>Settings()),
            Ui.Button("退出",(s,e)=>ToolBridge.Quit()) };
        for(int i=0;i<actions.Length;i++)
        {
            var b=actions[i]; b.AutoSize=false; b.Font=Ui.Font(Px(13),i==0);
            b.SetBounds(ClientSize.Width-Px(new[]{277,170,89}[i]),Px(110),Px(i==0 ? 99 : 73),Px(34));
            b.Anchor=AnchorStyles.Right|AnchorStyles.Top;
            if(i==0) ((DeskButton)b).Primary=true;
            else if(i==2) { b.BackColor=Desk.Card; b.ForeColor=Desk.Muted; }
            footer.Controls.Add(b);
        }
        Controls.AddRange(new Control[]{overview,header,footer});
        Desk.Apply(this);
        modules = new Modules();
        capsule = new Capsule(options,scale,Detail);
        ToolBridge.Status = HubStatus;
        ToolBridge.Action = cmd => { if (cmd == "stats") Stats(); if (cmd == "togglehud") Toggle(); };
        ToolBridge.PaintTray = PaintTray;
        ToolBridge.MakeIcon = Modules.MainIcon;
        FormClosed += (s,e) => {
            closing = true; timer.Dispose();
            if (details != null) details.Dispose();
            if (statistics != null) statistics.Dispose();
            if (preferences != null) preferences.Dispose();
            modules.Dispose(); capsule.Dispose(); engine.Dispose();
        };
        timer.Tick += async (s,e) => await Poll(false);
        if (ToolBridge.Smoke)
        {
            snapshot = engine.Snapshot(false).GetAwaiter().GetResult();
            if (snapshot.quotas.Length == 0) throw new InvalidDataException("演示引擎没有返回额度");
            ready = true; state.Text = "已连接演示引擎   ·   数据仅供预览"; Render();
        }
        else
        {
            timer.Start();
            BeginInvoke(new MethodInvoker(async delegate { await Poll(false); }));
        }
    }

    int Px(int units) { return (int)Math.Round(units*scale); }
    async Task Poll(bool manual)
    {
        if (pending) { if (manual) refreshQueued = true; return; }
        if (closing) return;
        pending = true;
        try
        {
            if (manual) { refresh.Enabled = false; state.Text = "正在刷新…"; await engine.Refresh(); }
            bool full = force || !ready || manual; force = false;
            var next = await engine.Snapshot(!full);
            if (closing) return;
            if (next.unchanged != true) snapshot = next;
            ready = true;
            DateTimeOffset time;
            string timestamp = DateTimeOffset.TryParse(snapshot.generatedAt,out time) ? time.ToLocalTime().ToString("HH:mm:ss") : "—";
            bool indexing = snapshot.indexing != null && !snapshot.indexing.complete && snapshot.indexing.pending > 0;
            state.Text = indexing ? "正在索引本地日志，剩余 " + snapshot.indexing.pending + " 个文件" : "更新于 " + timestamp +
                "    ·    " + snapshot.sessions.Count(t => t.state == "running" || t.state == "waiting") + " 个活跃会话";
            Render();
            timer.Interval = indexing || AwaitingQuota ? 1500 : Visible || options.Floating ? 3000 : 6000;
        }
        catch (Exception ex)
        {
            if (!closing) { ready = false; state.Text = "重试中   ·   " + ex.Message; timer.Interval = 7000; }
        }
        finally
        {
            pending = false;
            if (!closing)
            {
                refresh.Enabled = true;
                if (ToolBridge.Popup != null) ToolBridge.Popup.RefreshContent();
                if (force || refreshQueued)
                {
                    bool retryManual = refreshQueued;
                    refreshQueued = false;
                    BeginInvoke(new MethodInvoker(async delegate { await Poll(retryManual); }));
                }
            }
        }
    }
    void Render()
    {
        groups = Provider.Groups(snapshot);
        mode.Text = options.Remaining ? "剩余 %" : "已用 %";
        usage.Invalidate(); floating.Checked=options.Floating;
        int height=overview.RefreshGroups(groups);
        if(!sized && groups.Length>0 && !AwaitingQuota)
        {
            sized=true;
            if(WindowState==FormWindowState.Normal)
            {
                var area=Screen.FromControl(this).WorkingArea;
                ClientSize=new Size(ClientSize.Width,Math.Min(Px(Math.Min(755,238+height)),area.Height-90));
                if(Bottom>area.Bottom) Top=Math.Max(area.Top,area.Bottom-Height);
            }
        }
        if(preferences!=null && !preferences.IsDisposed) { preferences.SyncOptions(); preferences.UpdateProviders(snapshot); }
        modules.Sync(groups,options);
        capsule.UpdateData(groups,AwaitingQuota);
        if (snapshot.settings == null) snapshot.settings = new AppSettingsModel();
        snapshot.settings.quotaDisplay = options.Remaining ? "remaining" : "consumed";
        if (statistics != null && !statistics.IsDisposed) statistics.UpdateSnapshot(snapshot,options.IncludeCache);
        var current = groups.FirstOrDefault(p => p.Id == vendor);
        if (details != null && !details.IsDisposed)
        {
            if (current == null) details.Close();
            else details.UpdateData(current,options.Remaining,options.IncludeCache,snapshot.statisticsRevision);
        }
    }
    void PaintUsageCard(object sender,PaintEventArgs e)
    {
        var g=e.Graphics;
        g.ScaleTransform(scale,scale);
        int width=(int)(usage.Width/scale);
        var p=new TrayPanel(g,false,null,Point.Empty,-1,width);
        p.Box(12,0,width-24,97,12,Desk.Card);
        var t=snapshot.totals;
        if(t==null) { p.Text("暂无用量记录",12,0,width-24,96,13,Desk.Muted,false,1); return; }
        long count=Math.Max(0,t.total-(options.IncludeCache ? 0 : t.cacheRead));
        p.Text(options.IncludeCache ? "累计 Token · 含缓存" : "累计 Token · 不含缓存读取",28,9,width-180,24,13,Desk.Ink,true);
        p.Text(Ui.Tokens(count),width-173,4,144,33,21,Desk.Accent,true,2);
        p.Rule(28,40,width-56);
        int cell=(width-48)/4;
        string cost=t.usd.HasValue ? "$"+t.usd.Value.ToString("N2") : t.cny.HasValue ? "¥"+t.cny.Value.ToString("N2") : "—";
        string[] labels={"新增输入","输出","缓存读取",cost=="—" ? "缓存写入" : "API 估算"};
        if(cost=="—") cost=Ui.Tokens(t.cacheWrite);
        string[] values={Ui.Tokens(t.input),Ui.Tokens(t.output),Ui.Tokens(t.cacheRead),cost};
        for(int i=0;i<4;i++)
        {
            int x=24+i*cell;
            p.Text(labels[i],x,46,cell,19,11,Desk.Muted,false,1);
            p.Text(values[i],x,65,cell,24,15,Desk.Ink,true,1);
        }
    }
    void Apply()
    {
        if (!demo) options.Save();
        Render();
        if (ToolBridge.Popup != null) ToolBridge.Popup.RefreshContent();
    }
    void Toggle() { options.Floating = !options.Floating; Apply(); }
    void Detail(string id)
    {
        var p = groups.FirstOrDefault(x => x.Id == id);
        if (p == null) return;
        vendor = id;
        if (details == null || details.IsDisposed) details = new Details(engine,scale,Stats) { Icon = Icon };
        details.UpdateData(p,options.Remaining,options.IncludeCache,snapshot.statisticsRevision);
        Open(details);
    }
    static void Open(Form form)
    {
        if (form.WindowState == FormWindowState.Minimized) form.WindowState = FormWindowState.Normal;
        Desk.Present(form); form.Activate();
    }
    void Stats()
    {
        if (statistics == null || statistics.IsDisposed) statistics = new StatisticsWindow(engine,snapshot,options.IncludeCache) {
            Icon = Icon, SnapshotRefreshRequested = async () => { force = true; await Poll(false); },
            PreferencesChanged = (cache, remaining) => {
                options.IncludeCache = cache; options.Remaining = remaining; Apply();
            }
        };
        Open(statistics);
    }
    void Settings()
    {
        if (preferences == null || preferences.IsDisposed)
            preferences = new Preferences(engine,snapshot,options,Apply,async () => { force = true; await Poll(false); },async ()=>await Poll(true),demo) { Icon = Icon };
        Open(preferences);
    }
    static int Test()
    {
        if (!Engine.SelfTest() || !StatisticsWindow.SelfTest()) return 1;
        var active = new QuotaItem { id = "a", vendor = "codex", usedPercent = 91, windowDurationSeconds = 18000 };
        var expired = new QuotaItem { id = "b", vendor = "codex", usedPercent = 100, status = "stale" };
        var list = Provider.Groups(new SnapshotResponse { quotas = new[] {expired, active,
            new QuotaItem {vendor="gemini"}, new QuotaItem {vendor="cursor"}},
            providers = new[] {new ProviderItem {id="cursor",enabled=false}} });
        if (list.Length != 1 || list[0].Primary != active || Provider.Percent(active,true) != "9%") return 2;
        if (Provider.Countdown("1970-01-01T00:00:00Z") != "—" || Provider.Percent(null,true) != "—") return 3;
        return 0;
    }
    [STAThread] static int Main(string[] args)
    {
        if (args.Contains("--self-test")) return Test();
        if (args.Contains("--engine-test")) return Integration.Test();
        bool demo = args.Contains("--demo");
        return ToolBridge.Run(args.Where(a => a != "--demo").ToArray(), () => new Dashboard(demo));
    }
}
