using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;
using System.Windows.Forms;

internal sealed class Details : Form
{
    readonly Engine engine;
    readonly float scale;
    readonly Label state = new Label { Dock = DockStyle.Bottom, Height = 30, ForeColor = Ui.Muted };
    readonly FlowLayoutPanel range = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 44, Padding = new Padding(6,3,0,0) };
    readonly Panel sheet = new Panel { Dock = DockStyle.Fill, AutoScroll = true };
    readonly Canvas graph = new Canvas { Dock = DockStyle.Top };
    sealed class Canvas : Control { public Canvas() { DoubleBuffered = true; ResizeRedraw = true; } }
    Provider item;
    StatisticsResponse stats;
    QuotaHistoryResponse history;
    bool remaining, cache;
    int hours = 24, request;
    int? revision;
    DateTime fetched, day;
    bool loading;

    public Details(Engine engine, float scale, Action statistics)
    {
        this.engine = engine;
        this.scale = scale;
        BackColor = Ui.Paper;
        Font = Ui.Font((int)(13*scale));
        range.Height=(int)(55*scale); range.Padding=new Padding((int)(8*scale)); state.Height=(int)(32*scale);
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size((int)(570*scale),Math.Min((int)(740*scale),Screen.PrimaryScreen.WorkingArea.Height-80));
        MinimumSize = new Size((int)(508*scale),(int)(380*scale));
        foreach (int duration in new[]{6,24,168})
        {
            int value = duration;
            var button = Ui.Button(duration == 168 ? "7 天" : duration+" 小时", (s,e) => { hours = value; history = null; Fetch(); });
            button.Tag = value;
            range.Controls.Add(button);
        }
        range.Controls.Add(Ui.Button("完整统计", (s,e) => statistics()));
        sheet.Controls.Add(graph);
        Controls.AddRange(new Control[]{sheet,range,state});
        foreach(Control action in range.Controls)
        {
            action.Font=Font;
            action.MinimumSize=new Size((int)(88*scale),(int)(32*scale));
        }
        Desk.Apply(this);
        graph.Paint += Draw;
        FormClosed += (s,e) => request++;
    }
    public void UpdateData(Provider p, bool showRemaining, bool include, int? rev)
    {
        bool changed = item == null || item.Id != p.Id || cache != include || day != DateTime.Today;
        bool stale = revision != rev || DateTime.UtcNow.Subtract(fetched).TotalSeconds > 30;
        if (changed) { stats = null; history = null; }
        item = p; remaining = showRemaining; cache = include; revision = rev;
        Text = "SwiftHUD   /   " + item.Title;
        graph.Height = (int)((598 + 28*p.Windows.Length + 24*ModelCount + 24*Math.Min(5,p.Sessions.Length))*scale);
        graph.Invalidate();
        if (changed || (stale && !loading)) Fetch();
    }
    int ModelCount { get { return stats==null || stats.models==null ? 0 : Math.Min(4,stats.models.Length); } }
    async void Fetch()
    {
        int generation = ++request;
        loading = true;
        day = DateTime.Today;
        state.Text = "   正在读取统计…";
        foreach (Control c in range.Controls)
            if (c.Tag != null) { c.BackColor = (int)c.Tag == hours ? Desk.Blue : Desk.Card; c.ForeColor = (int)c.Tag == hours ? Color.White : Ui.Blue; }
        try
        {
            string id = item.Id;
            var h = await engine.History(hours);
            if (generation != request) return;
            var data = await engine.Statistics(154,id,cache);
            if (generation != request || day != DateTime.Today) return;
            history = h; stats = data; fetched = DateTime.UtcNow;
            graph.Height=(int)((598+28*item.Windows.Length+24*ModelCount+24*Math.Min(5,item.Sessions.Length))*scale);
            state.Text = "   " + (data.coverage != null && !String.IsNullOrEmpty(data.coverage.notice) ? data.coverage.notice : "费用为 API 估算，* 表示含未定价 Token");
            graph.Invalidate();
        }
        catch (Exception ex) { if (generation == request) state.Text = "   " + ex.Message; }
        finally { if (generation == request) loading = false; }
    }

    void Draw(object sender, PaintEventArgs e)
    {
        if (item == null) return;
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias; g.ScaleTransform(scale,scale);
        int width = (int)(graph.ClientSize.Width/scale)-36;
        g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        Ui.Box(g,6,0,width+24,(int)(graph.Height/scale),Desk.Card,12);
        Ui.Box(g,17,10,32,32,item.Id=="cursor" ? Desk.Rim : Color.White,9);
        Ui.Logo(g,item,20,13,26);
        Ui.Text(g,item.Title + "    " + item.Plan,53,12,width-149,16,Ui.Ink,true);
        Ui.Text(g,remaining ? "剩余额度" : "已用额度",width-96,14,110,13,Ui.Muted,false,true);
        var account = item.Account;
        string identifier = account == null ? "" : account.label ?? account.name;
        if (account != null && account.resetCredits != null) identifier += "   ·   重置次数 " + account.resetCredits.availableCount;
        Ui.Text(g,identifier + "   " + item.Note,18,42,width,12,Ui.Muted);
        int y = 70;
        foreach (var w in item.Windows) { Ui.PaintRow(g,w,18,y,width,remaining); y += 28; }
        DrawChart(g,18,y,width);
        y += 180;
        Ui.Text(g,"Token 与估算费用",18,y,width,14,Ui.Ink,true);
        y += 30;
        int cell = width/3;
        for (int i=0; i<3; i++)
        {
            var id = new[]{"today","7d","30d"}[i];
            var period = stats == null || stats.recent == null ? null : stats.recent.FirstOrDefault(t => t.id == id);
            var total = period == null ? null : period.totals;
            int x = 18+i*cell;
            Ui.Box(g,x,y,cell-7,65,Ui.Paper,7);
            Ui.Text(g,new[]{"今天","近 7 天","近 30 天"}[i],x+8,y+5,cell-15,12,Ui.Muted);
            Ui.Text(g,total == null ? "—" : Ui.Tokens(total.selectedTokens)+"   "+Ui.Cost(total.cost),x+8,y+28,cell-17,13,Ui.Ink,true);
        }
        y += 76;
        Ui.Text(g,"活跃分布   ·   近 22 周",18,y,width,14,Ui.Ink,true); y+=30;
        if (stats != null)
        {
            var daily = stats.buckets ?? new StatisticsBucket[0];
            long max = Math.Max(1,daily.Select(b => b.selectedTokens).DefaultIfEmpty().Max());
            int start = daily.Length-154;
            var matrix = stats.heatmap == null ? null : stats.heatmap.intensity;
            int d = (width-22)/46;
            for (int r=0; r<7; r++) for (int i=0; i<46; i++)
            {
                double val = 0;
                int index = start + i*7 + r;
                if (i<22 && index >= 0 && index < daily.Length) val = Math.Sqrt(Math.Max(0,daily[index].selectedTokens)/(double)max);
                if (i>=22 && matrix != null && matrix.Length > r && matrix[r].Length > i-22) val = matrix[r][i-22];
                Ui.Box(g,18+d*i+(i>=22 ? 20 : 0),y+11*r,d-2,9,val <= 0 ? Ui.Paper : Color.FromArgb((int)(50+Math.Min(1,val)*205),Desk.Green),2);
            }
            Ui.Text(g,"每日 Token",18,y+79,width/2,11,Ui.Muted);
            Ui.Text(g,"周一至周日  ·  0–23 时",38+22*d,y+79,width/2,11,Ui.Muted);
        }
        y+=108;
        Ui.Text(g,"模型分布",18,y,width,14,Ui.Ink,true); y+=27;
        if (stats != null && stats.models != null)
            foreach (var m in stats.models.OrderByDescending(m => m.selectedTokens).Take(4))
            {
                Ui.Text(g,m.name,18,y,width-187,13,Ui.Ink);
                Ui.Text(g,Ui.Tokens(m.selectedTokens)+"      "+Ui.Cost(m.cost),width-168,y,184,12,Ui.Muted,false,true);
                y+=24;
            }
        Ui.Text(g,"最近会话   ·   " + item.Active + " 运行中",18,y+6,width,14,Ui.Ink,true); y+=33;
        foreach (var s in item.Sessions.Take(5))
        {
            Ui.Text(g,s.title ?? s.model ?? s.source,18,y,width-105,12,Ui.Ink);
            Ui.Text(g,s.state,width-84,y,100,12,Ui.Muted,false,true);
            y+=24;
        }
    }

    void DrawChart(Graphics g,int x,int y,int width)
    {
        double end = (DateTime.UtcNow - new DateTime(1970,1,1)).TotalMilliseconds;
        double span = hours*3600000d;
        Func<double,float> px = time => (float)(x + 31 + (time-end+span)/span*(width-42));
        Func<double,float> py = used => (float)(y + 136 - Provider.Value(used,remaining));
        for (int i=0; i<=100; i+=50)
        {
            Ui.Text(g,i.ToString(),x,y+126-i,31,11,Ui.Muted);
            Ui.Box(g,x+31,y+136-i,width-42,1,Ui.Line);
        }
        for (int i=0;i<5;i++)
        {
            var date = DateTime.Now.AddHours(-hours*(4-i)/4d);
            Ui.Text(g,date.ToString(hours == 168 ? "MM/dd" : "HH:mm"),x+14+i*(width-68)/4,y+139,58,11,Ui.Muted);
        }
        int j = 0;
        var colors = new[] { Desk.Accent, Desk.Green, Color.Orange, Color.Plum };
        foreach (var q in item.Windows.Take(4))
        {
            Color c = colors[j];
            Ui.Text(g,Provider.Label(q) + "  " + Provider.Percent(q,remaining),x+j*width/4,y,width/4,12,c,true);
            j++;
            var win = history == null || history.windows == null ? null :
                history.windows.FirstOrDefault(w => w.vendor == item.Id && w.id == q.id);
            using (var pen = new Pen(c,2))
            {
                PointF? last = null;
                double[] sample = null;
                if (win != null)
                {
                    foreach (var segment in win.segments ?? new double[0][][])
                    {
                        last = null;
                        foreach (var pair in segment.Where(a => a.Length >= 2 && a[0] >= end-span && a[0] <= end))
                        {
                            var point = new PointF(px(pair[0]),py(pair[1]));
                            if (last.HasValue) g.DrawLine(pen,last.Value,point);
                            last = point;
                            sample = pair;
                            Ui.Box(g,(int)point.X-2,(int)point.Y-2,4,4,c,2);
                        }
                    }
                    using (var mark = new Pen(Color.FromArgb(110,c)) { DashStyle = DashStyle.Dot })
                        foreach (var reset in (win.resets ?? new double[0]).Where(t => t >= end-span && t <= end))
                            g.DrawLine(mark,px(reset),y+36,px(reset),y+136);
                }
                if (q.usedPercent.HasValue && q.status != "stale")
                {
                    var current = new PointF(px(end),py(q.usedPercent.Value));
                    if (last.HasValue && StatisticsWindow.JoinLive(sample,win.resets,end,q)) g.DrawLine(pen,last.Value,current);
                    Ui.Box(g,(int)current.X-3,(int)current.Y-3,6,6,c,3);
                }
            }
        }
        if (j == 0) Ui.Text(g,"该智能体未提供额度窗口",x+36,y+53,width-60,13,Ui.Muted);
    }
}
