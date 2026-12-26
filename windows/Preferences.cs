using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Linq;
using System.Windows.Forms;
using Microsoft.Win32;

internal sealed class Preferences : Form
{
    const string Key=@"Software\Microsoft\Windows\CurrentVersion\Run", Entry="PersonalTools.SwiftHUD";
    readonly string command="\""+Application.ExecutablePath+"\" --tray";
    readonly List<Action> sync=new List<Action>();
    readonly Panel[] pages=new Panel[3];
    readonly DeskButton[] tabs=new DeskButton[3];
    readonly Options options;
    readonly Action changed;
    readonly Label[] memory=new Label[3];
    readonly Engine engine;
    readonly bool demo;
    readonly Action reloadProviders;
    string providerState;
    internal void UpdateProviders(SnapshotResponse data)
    {
        string signature=String.Join("\n",data.providers.Select(p=>p.id+" "+p.name+" "+p.enabled+" "+p.detected+" "+p.notice+
            (p.accountStatus==null ? "" : p.accountStatus.notice)));
        if(signature==providerState) return;
        providerState=signature;
        var page=pages[1];
        page.SuspendLayout();
        var scroll=page.AutoScrollPosition;
        page.AutoScrollPosition=Point.Empty;
        while(page.Controls.Count>0) page.Controls[0].Dispose();
        Providers(data,reloadProviders);
        if(IsHandleCreated && DeviceDpi!=96)
            foreach(Control c in page.Controls) c.Scale(new SizeF(DeviceDpi/96f,DeviceDpi/96f));
        page.ResumeLayout(true);
        page.AutoScrollPosition=new Point(0,-scroll.Y);
    }

    internal void SyncOptions() { foreach(var update in sync) update(); }

    void Toggle(Control parent,int y,string text,Func<bool> read,Action<bool> apply)
    {
        var box=new DeskSwitch { Text=text, Checked=read(), CheckAlign=ContentAlignment.MiddleRight,
            Bounds=new Rectangle(16,y+5,462,33) };
        box.Click+=(s,e)=>{ apply(box.Checked); changed(); };
        if(y>0) parent.Controls.Add(new Panel {BackColor=TrayPanel.Line,Bounds=new Rectangle(16,y,462,1)});
        sync.Add(()=>box.Checked=read());
        parent.Controls.Add(box);
    }
    void SelectPage(int selected)
    {
        for(int i=0;i<tabs.Length;i++)
        {
            pages[i].Visible=i==selected;
            tabs[i].BackColor=i==selected ? Desk.Rim : Desk.Bg;
            tabs[i].ForeColor=i==selected ? Desk.Ink : Desk.Muted;
        }
        if(selected==2) ReadMemory();
    }
    public Preferences(Engine engine, SnapshotResponse snapshot, Options options, Action changed, Action refresh, Action reload, bool demo)
    {
        this.engine=engine; this.options=options; this.changed=changed; this.demo=demo;
        SuspendLayout();
        Text="SwiftHUD  ·  设置";
        AutoScaleDimensions=new SizeF(96,96); AutoScaleMode=AutoScaleMode.Dpi;
        Font=new Font("Microsoft YaHei UI",9.75f);
        StartPosition=FormStartPosition.CenterScreen;
        FormBorderStyle=FormBorderStyle.FixedSingle; MaximizeBox=false;
        ClientSize=new Size(552,477);
        Paint+=(s,e)=>{
            var g=e.Graphics; float scale=g.DpiX/96f;
            g.ScaleTransform(scale,scale);
            g.TextRenderingHint=System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
            Desk.Logo(g,22,17,36);
            Desk.Text(g,"SwiftHUD",68,13,150,42,18,Desk.Ink,true);
        };
        for(int i=0;i<3;i++)
        {
            int index=i;
            var tab=new DeskButton { Text=new[]{"通用","智能体","运行状态"}[i], Bounds=new Rectangle(231+i*99,18,96,34) };
            tab.Click+=(s,e)=>SelectPage(index);
            var page=new Panel { Bounds=new Rectangle(20,68,512,395),AutoScroll=true };
            tabs[i]=tab; pages[i]=page; Controls.AddRange(new Control[]{tab,page});
        }
        General();
        reloadProviders=refresh;
        UpdateProviders(snapshot);
        Status(reload);
        SelectPage(0);
        Activated+=(s,e)=>SyncOptions();
        Desk.Apply(this); ResumeLayout(true);
    }
    void General()
    {
        var display=new DeskCard { Bounds=new Rectangle(0,0,494,174) };
        Toggle(display,0,"按智能体显示托盘额度图标",()=>options.Modules,v=>options.Modules=v);
        Toggle(display,43,"使用紧凑标签（CL / CX / AG）",()=>options.Compact,v=>options.Compact=v);
        Toggle(display,86,"Token 统计包含缓存读取",()=>options.IncludeCache,v=>options.IncludeCache=v);
        Toggle(display,129,"显示剩余额度百分比",()=>options.Remaining,v=>options.Remaining=v);
        var floating=new DeskCard { Bounds=new Rectangle(0,185,494,139) };
        Toggle(floating,0,"桌面悬浮条",()=>options.Floating,v=>options.Floating=v);
        var opacity=new Label { Bounds=new Rectangle(16,54,151,27) };
        var slider=new ModeSlider("悬浮条不透明度",45,100,Desk.Accent) {
            Value=options.Opacity,Bounds=new Rectangle(169,50,315,30) };
        slider.ValueChanged+=(s,e)=>{ options.Opacity=slider.Value; changed(); };
        var reset=new DeskButton { Text="重置悬浮条位置", Bounds=new Rectangle(15,92,153,33) };
        reset.Click+=(s,e)=>{ options.X=options.Y=null; changed(); };
        sync.Add(()=>{
            opacity.Text="不透明度   "+options.Opacity+"%";
            opacity.ForeColor=options.Floating ? Desk.Ink : Desk.Muted;
            slider.Enabled=options.Floating;
        });
        floating.Controls.AddRange(new Control[]{opacity,slider,reset});
        var login=new DeskCard { Bounds=new Rectangle(0,335,494,47), Enabled=!demo };
        Toggle(login,0,"登录 Windows 时启动",LoginEnabled,v=>{
            if(demo) return;
            try
            {
                using(var k=Registry.CurrentUser.CreateSubKey(Key))
                {
                    if(v) k.SetValue(Entry,command); else k.DeleteValue(Entry,false);
                }
            }
            catch(Exception ex) { MessageBox.Show(this,ex.Message,Text); }
        });
        pages[0].Controls.AddRange(new Control[]{display,floating,login});
        SyncOptions();
    }
    bool LoginEnabled()
    {
        if(demo) return false;
        using(var key=Registry.CurrentUser.OpenSubKey(Key))
            return key!=null && (string)key.GetValue(Entry)==command;
    }
    void Providers(SnapshotResponse snapshot,Action refresh)
    {
        int y=0;
        foreach(var p in snapshot.providers.Where(p=>p.id!="gemini").OrderByDescending(p=>p.detected))
        {
            string note=p.accountStatus==null ? p.notice : p.accountStatus.notice ?? p.notice;
            var row=new DeskCard { Bounds=new Rectangle(0,y,494,50) };
            var box=new DeskSwitch { Text=p.name ?? p.id, Checked=p.enabled,
                CheckAlign=ContentAlignment.MiddleRight,Bounds=new Rectangle(16,8,462,33) };
            var badge=new Label { Text=p.detected ? "已检测" : "未检测", ForeColor=p.detected ? Desk.Green : Desk.Muted,
                Bounds=new Rectangle(342,8,76,33), TextAlign=ContentAlignment.MiddleRight };
            box.Click+=async (s,e)=>{
                box.Enabled=false;
                try { await engine.SetProvider(p.id,box.Checked); if(!IsDisposed) refresh(); }
                catch(Exception ex) { if(!IsDisposed) { box.Checked=!box.Checked; MessageBox.Show(this,ex.Message,Text); } }
                finally { if(!IsDisposed) box.Enabled=true; }
            };
            row.Controls.AddRange(new Control[]{badge,box});
            if(!String.IsNullOrWhiteSpace(note))
            {
                var detail=new Label { Text=note, ForeColor=Desk.Muted, UseMnemonic=false, Bounds=new Rectangle(16,44,458,22) };
                row.Controls.Add(detail);
                detail.Height=detail.GetPreferredSize(new Size(458,0)).Height+4;
                row.Height=detail.Bottom+9;
            }
            pages[1].Controls.Add(row); y+=row.Height+9;
        }
        if(y==0) pages[1].Controls.Add(new Label { Text="正在连接引擎。连接后重新打开设置以查看智能体。", AutoSize=true, ForeColor=Desk.Muted });
    }
    void ReadMemory()
    {
        long mb,child=0;
        using(var p=Process.GetCurrentProcess()) mb=p.WorkingSet64/1048576;
        try { using(var p=Process.GetProcessById(engine.Pid)) child=p.WorkingSet64/1048576; } catch(ArgumentException) {}
        memory[0].Text=mb+" MB"; memory[1].Text=child+" MB"; memory[2].Text=(mb+child)+" MB";
    }
    void Status(Action reload)
    {
        var card=new DeskCard { Bounds=new Rectangle(0,0,494,179) };
        for(int i=0;i<3;i++)
        {
            card.Controls.Add(new Label { Text=new[]{"SwiftHUD","本地引擎  ·  PID "+engine.Pid,"内存合计"}[i],Bounds=new Rectangle(16,15+38*i,315,25) });
            memory[i]=new Label { TextAlign=ContentAlignment.TopRight,Bounds=new Rectangle(333,15+38*i,142,25),
                ForeColor=i==2 ? Desk.Green : Desk.Accent };
            card.Controls.Add(memory[i]);
        }
        var update=new DeskButton { Text="刷新内存读数",Bounds=new Rectangle(16,126,133,33) };
        update.Click+=(s,e)=>ReadMemory();
        var refresh=new DeskButton { Text="刷新全部额度",Bounds=new Rectangle(340,126,133,33),Primary=true };
        refresh.Click+=(s,e)=>reload();
        card.Controls.AddRange(new Control[]{update,refresh});
        var folder=new DeskCard { Bounds=new Rectangle(0,191,494,147) };
        var open=new DeskButton { Text="打开数据目录",Enabled=!demo,Bounds=new Rectangle(16,97,135,33) };
        open.Click+=(s,e)=>Process.Start("explorer.exe","\""+Engine.DataDirectory+"\"");
        folder.Controls.AddRange(new Control[]{new Label { Text="本地数据",Bounds=new Rectangle(16,15,400,23) },
            new Label { Text=demo ? "演示环境" : Engine.DataDirectory, UseMnemonic=false,ForeColor=Desk.Muted,Bounds=new Rectangle(16,44,458,50) },open});
        pages[2].Controls.AddRange(new Control[]{card,folder});
    }
}
