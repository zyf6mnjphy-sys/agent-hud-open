using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

// Native controls keep keyboard navigation, accessibility and system DPI behavior.
internal static class Desk
{
    internal static readonly Color Bg = TrayPanel.Background, Card = TrayPanel.Surface,
        Field = Color.FromArgb(27,28,33), Rim = Color.FromArgb(70,72,82),
        Ink = TrayPanel.Ink, Muted = TrayPanel.Muted, Accent = TrayPanel.Accent,
        Green = TrayPanel.Green, Blue = Color.FromArgb(40,107,215);
    internal static Font Font(int px=13, bool bold=false)
    {
        return new Font("Microsoft YaHei UI",px,bold ? FontStyle.Bold : FontStyle.Regular,GraphicsUnit.Pixel);
    }
    internal static void Box(Graphics g,int x,int y,int w,int h,int radius,Color color)
    {
        if(w<=0 || h<=0) return;
        var mode=g.SmoothingMode;
        g.SmoothingMode=SmoothingMode.AntiAlias;
        using(var path=TrayPanel.Round(x,y,w,h,radius))
        using(var brush=new SolidBrush(color)) g.FillPath(brush,path);
        g.SmoothingMode=mode;
    }
    internal static void Text(Graphics g,string text,int x,int y,int w,int h,int px,Color color,bool bold=false,int align=0)
    {
        if(String.IsNullOrEmpty(text) || w<=0 || h<=0) return;
        using(var font=Font(px,bold))
        using(var brush=new SolidBrush(color))
        using(var fmt=new StringFormat(StringFormat.GenericTypographic) { Alignment=(StringAlignment)align,
            LineAlignment=StringAlignment.Center, FormatFlags=StringFormatFlags.NoWrap, Trimming=StringTrimming.EllipsisCharacter })
            g.DrawString(text,font,brush,new RectangleF(x,y,w,h),fmt);
    }
    static Bitmap logo;
    internal static void Logo(Graphics g,int x,int y,int size)
    {
        if(logo==null) using(var icon=Icon.ExtractAssociatedIcon(Application.ExecutablePath))
            logo=(icon ?? SystemIcons.Application).ToBitmap();
        var mode=g.InterpolationMode;
        g.InterpolationMode=InterpolationMode.HighQualityBicubic;
        g.DrawImage(logo,x,y,size,size);
        g.InterpolationMode=mode;
    }
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr hwnd,int key,ref int value,int size);
    [DllImport("uxtheme.dll",CharSet=CharSet.Unicode)] static extern int SetWindowTheme(IntPtr hwnd,string app,string id);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd,int command);
    internal static bool Present(Form form,bool activate=true)
    {
        // A launcher can supply SW_HIDE for the first ShowWindow call even if
        // the first window is requested by the user long after tray startup.
        form.Show();
        if(!form.IsDisposed && form.Visible && !IsWindowVisible(form.Handle))
            ShowWindow(form.Handle,activate ? 5 : 8); // SW_SHOW / SW_SHOWNA
        return !form.IsDisposed && IsWindowVisible(form.Handle);
    }
    static void Theme(Control c)
    {
        if(c is Form)
        {
            int on=1, color=ColorTranslator.ToWin32(Bg);
            if(DwmSetWindowAttribute(c.Handle,20,ref on,4)!=0) DwmSetWindowAttribute(c.Handle,19,ref on,4);
            DwmSetWindowAttribute(c.Handle,35,ref color,4);
        }
        else SetWindowTheme(c.Handle,"DarkMode_Explorer",null);
    }
    internal static void Apply(Control c)
    {
        bool input=c is TextBoxBase || c is ListControl || c is ListView || c is TreeView || c is UpDownBase;
        if(c is Form || c is TabPage) c.BackColor=Bg;
        else if(c.BackColor.A!=0 && c.BackColor.GetBrightness()>.60f) c.BackColor=input ? Field : Card;
        if(c.ForeColor.GetBrightness()<.4f) c.ForeColor=Ink;
        if(c is Form || input || c is ScrollableControl || c is ScrollBar)
        {
            c.HandleCreated+=delegate { Theme(c); };
            if(c.IsHandleCreated) Theme(c);
        }
        var box=c as TextBoxBase;
        if(box!=null && box.BorderStyle==BorderStyle.Fixed3D) box.BorderStyle=BorderStyle.FixedSingle;
        var combo=c as ComboBox;
        if(combo!=null) combo.FlatStyle=FlatStyle.Flat;
        var list=c as ListView;
        if(list!=null && list.View==View.Details && !list.OwnerDraw)
        {
            list.BorderStyle=BorderStyle.None;
            list.GridLines=false;
            list.OwnerDraw=true;
            list.DrawColumnHeader+=delegate(object sender,DrawListViewColumnHeaderEventArgs e) {
                using(var brush=new SolidBrush(Card)) e.Graphics.FillRectangle(brush,e.Bounds);
                var b=e.Bounds; b.Inflate(-5,0);
                TextRenderer.DrawText(e.Graphics,e.Header.Text,e.Font,b,Muted,TextFormatFlags.VerticalCenter |
                    TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis | (e.Header.TextAlign==HorizontalAlignment.Right ?
                    TextFormatFlags.Right : e.Header.TextAlign==HorizontalAlignment.Center ? TextFormatFlags.HorizontalCenter : TextFormatFlags.Left));
            };
            list.DrawItem+=delegate(object sender,DrawListViewItemEventArgs e){e.DrawDefault=true;};
            list.DrawSubItem+=delegate(object sender,DrawListViewSubItemEventArgs e){e.DrawDefault=true;};
        }
        var grid=c as DataGridView;
        if(grid!=null)
        {
            grid.BackgroundColor=Bg; grid.GridColor=Rim; grid.BorderStyle=BorderStyle.None;
            grid.EnableHeadersVisualStyles=false;
            grid.ColumnHeadersDefaultCellStyle.BackColor=Card; grid.ColumnHeadersDefaultCellStyle.ForeColor=Muted;
            grid.RowHeadersDefaultCellStyle.BackColor=Card; grid.RowHeadersDefaultCellStyle.ForeColor=Muted;
            grid.DefaultCellStyle.BackColor=Field; grid.DefaultCellStyle.ForeColor=Ink;
            grid.DefaultCellStyle.SelectionBackColor=Blue; grid.DefaultCellStyle.SelectionForeColor=Color.White;
            grid.AlternatingRowsDefaultCellStyle.BackColor=Bg;
        }
        var menu=c as ToolStrip;
        if(menu!=null)
        {
            menu.Renderer=new ToolStripProfessionalRenderer(new MenuColors()) { RoundedEdges=false };
            menu.ForeColor=Ink;
        }
        if(c is UpDownBase) return;
        foreach(Control child in c.Controls) Apply(child);
    }
    sealed class MenuColors : ProfessionalColorTable
    {
        public override Color ToolStripDropDownBackground {get{return Card;}}
        public override Color MenuItemSelected {get{return Rim;}}
        public override Color MenuItemBorder {get{return Rim;}}
        public override Color MenuBorder {get{return Rim;}}
        public override Color ImageMarginGradientBegin {get{return Card;}}
        public override Color ImageMarginGradientMiddle {get{return Card;}}
        public override Color ImageMarginGradientEnd {get{return Card;}}
    }
    internal static void FocusRing(Control c,Graphics g)
    {
        using(var path=TrayPanel.Round(1,1,c.Width-3,c.Height-3,6))
        using(var pen=new Pen(Accent)) g.DrawPath(pen,path);
    }
}
internal class DeskCard : Panel
{
    public int Radius { get; set; }
    public DeskCard() { BackColor=Desk.Card; Radius=12; DoubleBuffered=true; }
    protected override void OnPaintBackground(PaintEventArgs e)
    {
        e.Graphics.Clear(Parent==null ? Desk.Bg : Parent.BackColor);
        Desk.Box(e.Graphics,0,0,Width-1,Height-1,(int)(Radius*e.Graphics.DpiX/96f),BackColor);
    }
}
internal class DeskButton : Button
{
    bool hot,down,primary;
    public bool Primary
    {
        get { return primary; }
        set { primary=value; BackColor=value ? Desk.Blue : Desk.Rim; ForeColor=value ? Color.White : Desk.Ink; }
    }
    public DeskButton()
    {
        FlatStyle=FlatStyle.Flat; FlatAppearance.BorderSize=0; DoubleBuffered=true;
        UseVisualStyleBackColor=false; Primary=false; Cursor=Cursors.Hand; Height=32;
    }
    protected override void OnMouseEnter(EventArgs e) { hot=true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { hot=down=false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs e) { down=true; Invalidate(); base.OnMouseDown(e); }
    protected override void OnMouseUp(MouseEventArgs e) { down=false; Invalidate(); base.OnMouseUp(e); }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics;
        g.Clear(Parent==null ? Desk.Bg : Parent.BackColor);
        var fill=!Enabled ? Desk.Card : down ? ControlPaint.Dark(BackColor,.07f) :
            hot ? ControlPaint.Light(BackColor,.14f) : BackColor;
        Desk.Box(g,0,0,Width-1,Height-1,(int)(7*g.DpiX/96f),fill);
        var flags=TextFormatFlags.VerticalCenter|TextFormatFlags.SingleLine|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPadding;
        if(!UseMnemonic) flags|=TextFormatFlags.NoPrefix;
        flags|=TextAlign==ContentAlignment.MiddleLeft ? TextFormatFlags.Left :
            TextAlign==ContentAlignment.MiddleRight ? TextFormatFlags.Right : TextFormatFlags.HorizontalCenter;
        TextRenderer.DrawText(g,Text,Font,new Rectangle(4,0,Width-8,Height-1),Enabled ? ForeColor : Desk.Muted,flags);
        if(Focused && ShowFocusCues) Desk.FocusRing(this,g);
    }
}
internal class DeskSwitch : CheckBox
{
    public DeskSwitch()
    {
        AutoSize=false; FlatStyle=FlatStyle.Flat; DoubleBuffered=true;
        Cursor=Cursors.Hand; Height=28; Width=160;
    }
    public override Size GetPreferredSize(Size proposedSize)
    {
        var text=TextRenderer.MeasureText(Text,Font);
        float scale=DeviceDpi/96f;
        return new Size(text.Width+(int)(48*scale),Math.Max(text.Height,(int)(26*scale)));
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics;
        g.Clear(Parent==null ? Desk.Bg : Parent.BackColor);
        float scale=g.DpiX/96f;
        int w=Math.Min(Width-2,(int)(36*scale)), h=Math.Min(Height-2,(int)(20*scale)), pad=Math.Max(2,(int)(2*scale));
        bool right=CheckAlign==ContentAlignment.MiddleRight;
        int x=right ? Width-1-w : 1, y=(Height-h)/2;
        Desk.Box(g,x,y,w,h,h/2,!Enabled ? Desk.Rim : Checked ? Desk.Blue : Color.FromArgb(98,100,111));
        Desk.Box(g,x+(Checked ? w-h : 0)+pad,y+pad,h-2*pad,h-2*pad,h,Enabled ? Color.White : Desk.Muted);
        int space=w+(int)(10*scale);
        if(Width>space) TextRenderer.DrawText(g,Text,Font,new Rectangle(right ? 0 : space,0,Width-space,Height),
            Enabled ? ForeColor : Desk.Muted,TextFormatFlags.VerticalCenter|TextFormatFlags.SingleLine|
            TextFormatFlags.EndEllipsis|TextFormatFlags.NoPadding| (UseMnemonic ? 0 : TextFormatFlags.NoPrefix));
        if(Focused && ShowFocusCues) Desk.FocusRing(this,g);
    }
}
internal class DeskTabs : TabControl
{
    public DeskTabs()
    {
        SetStyle(ControlStyles.UserPaint|ControlStyles.AllPaintingInWmPaint|ControlStyles.OptimizedDoubleBuffer,true);
        Padding=new Point(16,6);
    }
    protected override void OnPaint(PaintEventArgs e)
    {
        var g=e.Graphics; g.Clear(Desk.Bg);
        for(int i=0;i<TabCount;i++)
        {
            var b=GetTabRect(i); bool selected=i==SelectedIndex;
            b.Inflate(-2,-2);
            Desk.Box(g,b.X,b.Y,b.Width,b.Height,7,selected ? Desk.Rim : Desk.Card);
            TextRenderer.DrawText(g,TabPages[i].Text,Font,b,selected ? Desk.Ink : Desk.Muted,
                TextFormatFlags.VerticalCenter|TextFormatFlags.HorizontalCenter|TextFormatFlags.EndEllipsis);
        }
    }
    protected override void OnSelectedIndexChanged(EventArgs e) {base.OnSelectedIndexChanged(e); Invalidate();}
}

// Keep the native popup and keyboard handling, paint the closed selection and list.
internal class DeskCombo : ComboBox
{
    internal DeskCombo()
    {
        DropDownStyle=ComboBoxStyle.DropDownList; DrawMode=DrawMode.OwnerDrawFixed;
        FlatStyle=FlatStyle.Flat; BackColor=Desk.Field; ForeColor=Desk.Ink;
        ItemHeight=Font.Height+5;
    }
    protected override void OnFontChanged(EventArgs e)
    {
        base.OnFontChanged(e);
        ItemHeight=Font.Height+5;
    }
    protected override void OnDrawItem(DrawItemEventArgs e)
    {
        bool selected=(e.State & DrawItemState.Selected)!=0;
        using(var fill=new SolidBrush(selected ? Desk.Blue : Desk.Card)) e.Graphics.FillRectangle(fill,e.Bounds);
        if(e.Index>=0 && e.Index<Items.Count)
            TextRenderer.DrawText(e.Graphics,GetItemText(Items[e.Index]),Font,e.Bounds,Desk.Ink,
                TextFormatFlags.VerticalCenter|TextFormatFlags.NoPrefix|TextFormatFlags.EndEllipsis);
    }
    protected override void WndProc(ref Message m)
    {
        // WinForms can replace WM_PAINT's wParam with a temporary DC, then release it.
        int message=m.Msg;
        IntPtr dc=m.WParam;
        base.WndProc(ref m);
        if((message!=0xF && message!=0x318 && message!=0x317) || DropDownStyle!=ComboBoxStyle.DropDownList || !IsHandleCreated) return;
        using(var g=message!=0xF && dc!=IntPtr.Zero ? Graphics.FromHdc(dc) : CreateGraphics())
        {
            using(var bg=new SolidBrush(Parent==null ? Desk.Bg : Parent.BackColor)) g.FillRectangle(bg,ClientRectangle);
            Desk.Box(g,0,0,Width-1,Height-1,6,Focused ? Desk.Accent : Desk.Rim);
            Desk.Box(g,1,1,Width-3,Height-3,5,BackColor);
            int pad=Math.Max(4,Height/4), x=Width-pad*2;
            string caption=SelectedIndex>=0 && SelectedIndex<Items.Count ? GetItemText(Items[SelectedIndex]) : "";
            TextRenderer.DrawText(g,caption,Font,new Rectangle(pad,0,Width-4*pad,Height-1),Enabled ? ForeColor : Desk.Muted,
                TextFormatFlags.VerticalCenter|TextFormatFlags.NoPrefix|TextFormatFlags.EndEllipsis|TextFormatFlags.NoPadding);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            using(var pen=new Pen(Desk.Muted,1.5f))
                g.DrawLines(pen,new[]{new Point(x-4,Height/2-2),new Point(x,Height/2+2),new Point(x+4,Height/2-2)});
        }
    }
}
