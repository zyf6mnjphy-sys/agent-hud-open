using System;
using System.Drawing;
using System.Windows.Forms;

// A discrete slider. Dragging only changes the selected value, never invokes
// an application action. Keyboard users can move by one step or by a page.
internal sealed class ModeSlider : Control
{
    readonly Color tint;
    int position, maximum;
    bool dragging;
    public int Minimum { get; private set; }
    public int Maximum {
        get { return maximum; }
        set { maximum = Math.Max(Minimum, value); Value = position; Invalidate(); }
    }
    public int Value {
        get { return position; }
        set {
            int target = Math.Max(Minimum, Math.Min(maximum, value));
            if (target == position) return;
            position = target;
            Invalidate();
            if (ValueChanged != null) ValueChanged(this, EventArgs.Empty);
        }
    }
    public event EventHandler ValueChanged;

    internal ModeSlider(string title, int min, int max, Color ink)
    {
        AccessibleName = title;
        AccessibleRole = AccessibleRole.Slider;
        Cursor = Cursors.Hand;
        SetStyle(ControlStyles.Selectable | ControlStyles.ResizeRedraw, true);
        TabStop = DoubleBuffered = true;
        Minimum = position = min;
        maximum = max;
        tint = ink;
        Paint+=(s,e)=>{
            var g=e.Graphics; float scale=g.DpiX/96f;
            g.ScaleTransform(scale,scale);
            PaintBar(g,(int)(Width/scale),(int)(Height/scale));
        };
    }

    void PaintBar(Graphics g, int w, int h)
    {
        int n = maximum - Minimum;
        int span = Math.Max(0, w - 24);
        int x = 12 + (n == 0 ? 0 : (int)Math.Round(span * (double)(position - Minimum) / n));
        int y = h / 2;
        Desk.Box(g,12,y-3,span,6,3,Desk.Field);
        if (x > 12) Desk.Box(g,12,y-3,x-12,6,3,Enabled ? tint : Desk.Rim);
        if (n > 1 && n <= 22)
            for (int i = 0; i <= n; i++)
                Desk.Box(g,11 + (int)Math.Round(span*(double)i/n),y-1,2,2,1,Color.FromArgb(110,Desk.Ink));
        if (Focused || dragging) Desk.Box(g,x-12,y-12,24,24,12,Color.FromArgb(90,tint));
        Desk.Box(g,x-7,y-7,14,14,7,!Enabled || n == 0 ? Desk.Muted : Desk.Ink);
    }
    void MoveThumb(int x)
    {
        int pad = (int)Math.Round(12*DeviceDpi/96f);
        double fraction = (double)(x - pad) / Math.Max(1, Width - 2*pad);
        Value = Minimum + (int)Math.Round(Math.Min(1, Math.Max(0, fraction)) * (maximum - Minimum));
    }
    protected override void OnMouseDown(MouseEventArgs e)
    {
        base.OnMouseDown(e);
        if (e.Button != MouseButtons.Left) return;
        Focus();
        Capture = dragging = true;
        MoveThumb(e.X);
    }
    protected override void OnMouseMove(MouseEventArgs e)
    {
        base.OnMouseMove(e);
        if (dragging && Capture) MoveThumb(e.X);
    }
    protected override void OnMouseUp(MouseEventArgs e)
    {
        base.OnMouseUp(e);
        if (e.Button == MouseButtons.Left) Capture = dragging = false;
        Invalidate();
    }
    protected override void OnMouseCaptureChanged(EventArgs e)
    {
        base.OnMouseCaptureChanged(e);
        if (!Capture) dragging = false;
    }
    protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
    protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
    protected override bool IsInputKey(Keys k)
    {
        return k == Keys.Right || k == Keys.Left || k == Keys.Up || k == Keys.Down || base.IsInputKey(k);
    }
    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        int page = Math.Max(1, (maximum - Minimum) / 10);
        switch (e.KeyCode) {
            case Keys.Left: case Keys.Down: Value--; break;
            case Keys.Right: case Keys.Up: Value++; break;
            case Keys.PageDown: Value -= page; break;
            case Keys.PageUp: Value += page; break;
            case Keys.Home: Value = Minimum; break;
            case Keys.End: Value = maximum; break;
            default: return;
        }
        e.Handled = true;
    }
}
