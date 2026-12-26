using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;

// All layout, hit testing and scrolling use the same 96-DPI coordinates.
// A render pass returns both the measured height and the current actions.
internal sealed class TrayPanel
{
    internal static readonly Color Ink = Color.FromArgb(246,246,250), Muted = Color.FromArgb(172,175,187),
        Accent = Color.FromArgb(128,187,255), Surface = Color.FromArgb(48,49,55),
        Line = Color.FromArgb(65,66,72), Green = Color.FromArgb(89,219,174),
        Background = Color.FromArgb(35,36,41), Hover = Color.FromArgb(62,64,74);
    internal sealed class Target
    {
        internal string Label;
        internal Rectangle Bounds;
        internal Action Click;
        internal bool Dismiss;
    }
    internal readonly List<Target> Targets = new List<Target>();
    internal readonly Graphics G;
    internal readonly bool Preview;
    internal readonly string Source;
    internal readonly int Width;
    internal int Height { get; private set; }
    readonly Point pointer;
    readonly int focus;

    internal TrayPanel(Graphics g, bool preview, string source, Point pointer, int focus, int width=0)
    {
        G = g; Preview = preview; Source = source; Width = width>0 ? width : preview ? 308 : 364;
        this.pointer = pointer; this.focus = focus;
        G.SmoothingMode = SmoothingMode.AntiAlias;
        G.TextRenderingHint = System.Drawing.Text.TextRenderingHint.AntiAliasGridFit;
        G.InterpolationMode = InterpolationMode.HighQualityBicubic;
    }
    internal void Finish(int height) { Height = height; }

    internal static GraphicsPath Round(float x,float y,float width,float height,float radius)
    {
        float d = Math.Min(radius*2,Math.Min(width,height));
        var path = new GraphicsPath();
        if (d <= 1) path.AddRectangle(new RectangleF(x,y,width,height));
        else
        {
            path.AddArc(x,y,d,d,180,90);
            path.AddArc(x+width-d,y,d,d,270,90);
            path.AddArc(x+width-d,y+height-d,d,d,0,90);
            path.AddArc(x,y+height-d,d,d,90,90);
            path.CloseFigure();
        }
        return path;
    }
    internal void Box(int x,int y,int width,int height,int radius,Color color)
    {
        if (width <= 0 || height <= 0) return;
        using (var shape = Round(x,y,width,height,radius))
        using (var brush = new SolidBrush(color)) G.FillPath(brush,shape);
    }
    internal void Rule(int x,int y,int width) { Box(x,y,width,1,0,Line); }
    internal void Text(string text,int x,int y,int width,int height,int px,Color color,bool bold=false,int align=0)
    {
        if (String.IsNullOrEmpty(text) || width <= 0) return;
        bool latin = true;
        foreach (char c in text) if (c >= 0x3000) { latin = false; break; }
        string family = latin ? (bold ? "Segoe UI Semibold" : "Segoe UI") : "Microsoft YaHei UI";
        Print(text,x,y,width,height,px,color,bold && !latin,align,family);
    }
    void Print(string text,int x,int y,int width,int height,int px,Color color,bool bold,int align,string family)
    {
        using (var font = new Font(family,px,bold ? FontStyle.Bold : FontStyle.Regular,GraphicsUnit.Pixel))
        using (var brush = new SolidBrush(color))
        using (var format = new StringFormat(StringFormat.GenericTypographic) {
            Alignment = (StringAlignment)align, LineAlignment = StringAlignment.Center,
            FormatFlags = StringFormatFlags.NoWrap, Trimming = StringTrimming.EllipsisCharacter })
            G.DrawString(text,font,brush,new RectangleF(x,y,width,height),format);
    }
    internal void Symbol(string glyph,int x,int y,int size,Color color)
    {
        Print(glyph,x,y,size,size,Math.Min(15,size),color,false,1,"Segoe MDL2 Assets");
    }
    internal bool Hit(string label,int x,int y,int width,int height,Action click,bool dismiss=true)
    {
        if (Preview || click == null) return false;
        var bounds = new Rectangle(x,y,width,height);
        Targets.Add(new Target { Label = label, Bounds = bounds, Click = click, Dismiss = dismiss });
        return focus >= 0 ? Targets.Count-1 == focus : bounds.Contains(pointer);
    }
    internal void Button(string text,int x,int y,int width,int height,Action click,bool dismiss=true)
    {
        bool hot = Hit(text,x,y,width,height,click,dismiss);
        Box(x,y,width,height,7,hot ? Hover : Surface);
        Text(text,x,y,width,height,12,click == null ? Muted : Ink,false,1);
    }
}
