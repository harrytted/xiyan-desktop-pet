using System;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using Screen = System.Windows.Forms.Screen;
using DrawingPoint = System.Drawing.Point;

namespace XiyanDesktopPet;

internal sealed class Overlay : Window
{
    private const int ExtendedStyle = -20;
    private const int Transparent = 0x20;
    private const int ToolWindow = 0x80;
    private const int NoActivate = 0x08000000;
    private readonly Action<int, int> positionChanged;
    private readonly Action touched;
    private bool clickThrough;
    private nint handle;
    private DrawingPoint? dragOrigin;
    private DrawingPoint windowOrigin;
    private bool moved;

    internal PetView View { get; }

    internal Overlay(PetState state, Action touched, Action<int, int> positionChanged)
    {
        this.touched = touched;
        this.positionChanged = positionChanged;
        View = new PetView(state);
        Content = View;
        Title = "溪言桌宠";
        Width = PetView.CanvasWidth;
        Height = PetView.CanvasHeight;
        ResizeMode = ResizeMode.NoResize;
        WindowStyle = WindowStyle.None;
        WindowStartupLocation = WindowStartupLocation.Manual;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowActivated = false;
        ShowInTaskbar = false;
        Focusable = false;
        View.ClipToBounds = true;
        MouseLeftButtonDown += StartDrag;
        MouseMove += MoveDrag;
        MouseLeftButtonUp += EndDrag;
        LostMouseCapture += (_, _) => FinishDrag();
    }

    protected override void OnSourceInitialized(EventArgs e)
    {
        base.OnSourceInitialized(e);
        handle = new WindowInteropHelper(this).Handle;
        HwndSource.FromHwnd(handle)?.AddHook(WindowMessage);
        UpdateStyle();
    }

    internal void Place(double? savedX, double? savedY)
    {
        if (!GetWindowRect(handle, out var rect)) return;
        var saved = savedX is >= int.MinValue and <= int.MaxValue && savedY is >= int.MinValue and <= int.MaxValue;
        var point = saved ? new DrawingPoint((int)savedX!.Value, (int)savedY!.Value) : default;
        var screen = saved && Screen.AllScreens.Any(item => item.WorkingArea.Contains(point))
            ? Screen.FromPoint(point)
            : Screen.PrimaryScreen ?? Screen.FromHandle(handle);

        var area = screen.WorkingArea;
        if (!saved || !area.Contains(point))
            point = new DrawingPoint(area.Right - (rect.Right - rect.Left) - 28, area.Bottom - (rect.Bottom - rect.Top) - 30);

        MoveTo(point, area, rect);
    }

    internal void SetClickThrough(bool enabled)
    {
        clickThrough = enabled;
        UpdateStyle();
    }

    internal void SetRepositioning(bool active)
    {
        View.Repositioning = active;
        UpdateStyle();
        View.InvalidateVisual();
    }

    private void UpdateStyle()
    {
        if (handle == 0) return;
        var style = Native.GetWindowLong(handle, ExtendedStyle) | ToolWindow | NoActivate;
        Native.SetWindowLong(handle, ExtendedStyle,
            clickThrough && !View.Repositioning ? style | Transparent : style & ~Transparent);
    }

    private static nint WindowMessage(nint window, int message, nint wParam, nint lParam, ref bool handled)
    {
        if (message != 0x0021) return 0; // WM_MOUSEACTIVATE
        handled = true;
        return 3; // MA_NOACTIVATE
    }

    private void StartDrag(object sender, MouseButtonEventArgs e)
    {
        if (!GetCursorPos(out var cursor) || !GetWindowRect(handle, out var rect) || !CaptureMouse()) return;
        dragOrigin = cursor;
        windowOrigin = new DrawingPoint(rect.Left, rect.Top);
        moved = false;
        e.Handled = true;
    }

    private void MoveDrag(object sender, MouseEventArgs e)
    {
        if (dragOrigin is not { } origin || !GetCursorPos(out var cursor) || !GetWindowRect(handle, out var rect)) return;
        var dx = cursor.X - origin.X;
        var dy = cursor.Y - origin.Y;
        if (!moved && Math.Abs(dx) < 4 && Math.Abs(dy) < 4) return;
        moved = true;
        MoveTo(new DrawingPoint(windowOrigin.X + dx, windowOrigin.Y + dy), Screen.FromPoint(cursor).WorkingArea, rect);
    }

    private void EndDrag(object sender, MouseButtonEventArgs e)
    {
        if (dragOrigin is null) return;
        var tap = !moved && !View.Repositioning;
        FinishDrag();
        if (tap) touched();
        e.Handled = true;
    }

    private void FinishDrag()
    {
        if (dragOrigin is null) return;
        dragOrigin = null;
        ReleaseMouseCapture();
        if (moved && GetWindowRect(handle, out var rect))
            positionChanged(rect.Left, rect.Top);
    }

    private void MoveTo(DrawingPoint point, System.Drawing.Rectangle area, NativeRect rect)
    {
        var x = Math.Clamp(point.X, area.Left, Math.Max(area.Left, area.Right - (rect.Right - rect.Left)));
        var y = Math.Clamp(point.Y, area.Top, Math.Max(area.Top, area.Bottom - (rect.Bottom - rect.Top)));
        SetWindowPos(handle, 0, x, y, 0, 0, 0x0015); // NOACTIVATE | NOZORDER | NOSIZE
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeRect { internal int Left, Top, Right, Bottom; }

    [DllImport("user32.dll")]
    private static extern bool GetWindowRect(nint window, out NativeRect rect);

    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out DrawingPoint point);

    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(nint window, nint after, int x, int y, int cx, int cy, uint flags);
}
