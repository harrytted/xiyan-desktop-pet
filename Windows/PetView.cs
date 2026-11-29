using System;
using System.Globalization;
using System.Windows;
using System.Windows.Media;

namespace XiyanDesktopPet;

internal sealed class PetView(PetState state, bool isPreview = false) : FrameworkElement
{
    internal const int CanvasWidth = 400;
    internal const int CanvasHeight = 172;
    private static readonly Brush Ink = Brush("#342A22");
    private static readonly Brush Paper = Brush("#FFF5DF");
    private static readonly Brush Gold = Brush("#D28C45");
    private static readonly Brush Hint = Brush("#756556");
    private static readonly Pen Outline = new(Brush("#D9B68B"), 1);
    private static readonly Typeface Body = new(
        new FontFamily("Segoe UI, Microsoft YaHei UI"), FontStyles.Normal, FontWeights.SemiBold, FontStretches.Normal);

    internal bool Repositioning { get; set; }
    internal double Now { get; set; }

    protected override void OnRender(DrawingContext dc)
    {
        if (ActualWidth <= 0 || ActualHeight <= 0) return;

        var scale = Math.Min(ActualWidth / CanvasWidth, ActualHeight / CanvasHeight);
        dc.PushTransform(new TranslateTransform((ActualWidth - CanvasWidth * scale) / 2, (ActualHeight - CanvasHeight * scale) / 2));
        dc.PushTransform(new ScaleTransform(scale, scale));
        if (Repositioning)
        {
            dc.DrawRoundedRectangle(Brush("#EAF7EDDB"), Outline, new Rect(4, 4, 392, 164), 18, 18);
            DrawLabel(dc, "拖动调整桌宠位置", new(200, 145), 12, Hint);
        }

        var theme = state.Theme;
        var anchors = theme?.Anchors ?? ThemeAnchors.KeyOnly;
        var reduce = state.Preferences.ReducedMotion || !SystemParameters.ClientAreaAnimation || state.Paused;
        if (theme is not null)
        {
            var tap = Now - state.LastTyping;
            var touch = Now - state.LastTouch;
            var impact = Ease(tap, 0.24) + Ease(touch, 0.29) * 0.5;
            var strength = state.Preferences.Motion.Strength;
            var pose = state.PoseAt(Now);
            if (reduce)
            {
                dc.DrawImage(theme.Frames[(int)Pose.Idle], new Rect(0, 0, CanvasWidth, CanvasHeight));
            }
            else
            {
                var breathe = Math.Sin(Now * 2.4) * 0.008;
                dc.PushTransform(new ScaleTransform(1 + impact * strength * 0.032 - breathe,
                    1 - impact * strength * 0.063 + breathe, CanvasWidth / 2, 150));
                dc.DrawImage(theme.Frames[(int)pose], new Rect(0, 0, CanvasWidth, CanvasHeight));
                dc.Pop();
            }
        }

        var sinceTap = Now - state.LastTap;
        if (!reduce && sinceTap is >= 0 and < 0.26)
            DrawRipple(dc, anchors.Tail, sinceTap / 0.26, 6, 22, state.Preferences.Motion.Strength);
        if (!reduce && state.Preferences.Motion.Bell && sinceTap is >= 0.07 and < 0.56)
            DrawRipple(dc, anchors.Bell, (sinceTap - 0.07) / 0.49, 7, 29, state.Preferences.Motion.Strength);

        if (state.Caption.Length > 0)
            DrawBadge(dc, state.Caption, anchors.Key, 16, Ink, Paper);
        if (state.Status is not null)
            DrawBadge(dc, state.Status, anchors.Status, 12, Paper, Ink);
        else if (isPreview && theme is null && state.Caption.Length == 0)
            DrawLabel(dc, "试按键盘", new(200, 82), 14, Hint);

        dc.Pop();
        dc.Pop();
    }

    private static double Ease(double age, double duration)
    {
        if (age < 0 || age >= duration) return 0;
        var remaining = 1 - age / duration;
        return remaining * remaining;
    }

    private static void DrawRipple(DrawingContext dc, Point anchor, double progress, double start, double end, double strength)
    {
        dc.PushOpacity((1 - progress) * 0.78);
        var radius = start + (end - start) * progress * strength;
        dc.DrawEllipse(null, new Pen(Gold, 1.6), anchor, radius, radius * 0.59);
        dc.Pop();
    }

    private void DrawBadge(DrawingContext dc, string text, Point center, double size, Brush ink, Brush fill)
    {
        var label = Text(text, size, ink);
        var width = label.Width + 25;
        var height = label.Height + 10;
        var x = Math.Clamp(center.X - width / 2, 2, Math.Max(2, CanvasWidth - width - 2));
        var y = Math.Clamp(center.Y - height / 2, 2, CanvasHeight - height - 2);
        dc.DrawRoundedRectangle(fill, Outline, new Rect(x, y, width, height), 8, 8);
        dc.DrawText(label, new Point(x + (width - label.Width) / 2, y + (height - label.Height) / 2));
    }

    private void DrawLabel(DrawingContext dc, string text, Point center, double size, Brush brush)
    {
        var label = Text(text, size, brush);
        dc.DrawText(label, new Point(center.X - label.Width / 2, center.Y - label.Height / 2));
    }

    private FormattedText Text(string text, double size, Brush brush) => new(text, CultureInfo.CurrentUICulture,
        FlowDirection.LeftToRight, Body, size, brush, VisualTreeHelper.GetDpi(this).PixelsPerDip);

    internal static SolidColorBrush Brush(string color)
    {
        var brush = new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
        brush.Freeze();
        return brush;
    }
}
