using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

namespace XiyanDesktopPet;

internal sealed class PetApplication : Application
{
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly ThemeLibrary themes = new();
    private readonly PetState desktop = new();
    private readonly PetState preview = new();
    private readonly Audio audio = new();
    private readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(33) };
    private Preferences preferences = Preferences.Load();
    private Overlay overlay = null!;
    private KeyboardFeedback keyboard = null!;
    private Forms.NotifyIcon tray = null!;
    private Forms.ToolStripMenuItem pauseItem = null!;
    private Forms.ToolStripMenuItem positionItem = null!;
    private Drawing.Icon trayIcon = null!;
    private SettingsWindow? settings;
    private bool paused;
    private TaskReceiver? receiver;
    private readonly HashSet<Guid> tasks = new();
    private double resultUntil;

    internal string BridgePath => Path.Combine(AppContext.BaseDirectory, "XiyanDesktopPet.Bridge.exe");

    internal Preferences Settings => preferences;
    internal PetState Preview => preview;
    internal IReadOnlyList<ThemeChoice> ThemeChoices => themes.Choices();
    internal string SelectedTheme => desktop.Theme?.Choice.Id ?? ThemeLibrary.BuiltIn.Id;
    internal string KeyboardStatus => paused ? "已暂停跨应用反馈"
        : preferences.GlobalKeyboard ? "已开启 · 在可识别的编辑框中生效" : "已关闭";
    internal double Now => clock.Elapsed.TotalSeconds;

    [STAThread]
    private static void Main()
    {
        using var instance = new Mutex(initiallyOwned: true, @"Local\XiyanDesktopPet.Windows", out var first);
        if (!first)
        {
            MessageBox.Show("溪言桌宠已在运行。可从系统托盘打开设置。", "溪言桌宠");
            return;
        }
        var app = new PetApplication { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.Run();
        instance.ReleaseMutex();
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        desktop.Preferences = preview.Preferences = preferences;
        try { desktop.Theme = themes.Load(preferences.ThemeId); }
        catch (Exception error) when (LocalData.IsFileError(error)) { }
        preview.Theme = desktop.Theme;
        overlay = new Overlay(desktop, Touch, SavePosition);
        overlay.SetClickThrough(preferences.ClickThrough);
        overlay.Show();
        overlay.Place(preferences.Left, preferences.Top);

        keyboard = new KeyboardFeedback((key, down) => Input(desktop, key, down), desktop.Clear);
        trayIcon = MakeTrayIcon();
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("设置…", null, (_, _) => OpenSettings());
        positionItem = new Forms.ToolStripMenuItem("调整桌宠位置", null, (_, _) => Reposition());
        menu.Items.Add(positionItem);
        pauseItem = new Forms.ToolStripMenuItem("暂停反馈", null, (_, _) => TogglePause());
        menu.Items.Add(pauseItem);
        menu.Items.Add(new Forms.ToolStripSeparator());
        menu.Items.Add("退出", null, (_, _) => Shutdown());
        tray = new Forms.NotifyIcon { Icon = trayIcon, Text = "溪言桌宠", ContextMenuStrip = menu, Visible = true };
        tray.DoubleClick += (_, _) => OpenSettings();

        ApplyKeyboard();
        receiver = new TaskReceiver(DisplayTask);
        timer.Tick += (_, _) => Advance();
        timer.Start();
        OpenSettings();
    }

    internal void UpdateSettings(Preferences value)
    {
        var startOrStopKeyboard = value.GlobalKeyboard != preferences.GlobalKeyboard;
        if (startOrStopKeyboard)
            keyboard.SetEnabled(value.GlobalKeyboard && !paused);

        var silence = !preferences.Muted && value.Muted;
        preferences = value;
        desktop.Preferences = preview.Preferences = preferences;
        overlay.SetClickThrough(preferences.ClickThrough);
        if (silence) audio.Stop();
        preferences.Save();
        settings?.UpdateKeyboardStatus();
    }

    internal void SelectTheme(string id)
    {
        var theme = themes.Load(id);
        desktop.Theme = preview.Theme = theme;
        UpdateSettings(preferences with { ThemeId = id });
    }

    internal void ImportTheme(string path)
    {
        var theme = themes.Import(path);
        desktop.Theme = preview.Theme = theme;
        UpdateSettings(preferences with { ThemeId = theme.Choice.Id });
    }

    internal bool HasSound(Sound sound) => audio.Has(sound);
    internal Task ImportSoundAsync(Sound sound, string path) => audio.ImportAsync(sound, path);
    internal void PreviewSound(Sound sound) => audio.Play(sound, preferences.Volume);

    internal void Input(PetState state, int key, bool down)
    {
        if (state.Input(key, down, Now) && !preferences.Muted)
            audio.Play(Sound.Bounce, preferences.Volume * 0.53);
    }

    internal void TaskFeedback(PetState state, string? status, Sound? sound = null)
    {
        state.Status = status;
        if (sound is { } clip && !preferences.Muted && (state == preview || !paused))
            audio.Play(clip, preferences.Volume);
    }

    private void DisplayTask(Guid id, TaskPhase phase)
    {
        if (phase == TaskPhase.Working)
        {
            tasks.Add(id);
            if (Now >= resultUntil) TaskFeedback(desktop, "工作中");
            return;
        }
        if (!tasks.Remove(id)) return;

        desktop.Touch(Now);
        resultUntil = Now + 4;
        switch (phase)
        {
            case TaskPhase.Finished:
                TaskFeedback(desktop, "本轮已结束", Sound.Finished);
                break;
            case TaskPhase.Failed:
                TaskFeedback(desktop, "运行失败", Sound.Attention);
                break;
            case TaskPhase.Interrupted:
                TaskFeedback(desktop, "连接中断", Sound.Attention);
                break;
        }
    }

    private void Touch()
    {
        if (paused) return;
        desktop.Touch(Now);
        if (!preferences.Muted) audio.Play(Sound.Touch, preferences.Volume);
    }

    private void SavePosition(int left, int top)
    {
        try { UpdateSettings(preferences with { Left = left, Top = top }); }
        catch (Exception error) when (LocalData.IsFileError(error))
        {
            tray.ShowBalloonTip(3000, "溪言桌宠", "保存桌宠位置失败。", Forms.ToolTipIcon.Warning);
        }
    }

    private void OpenSettings()
    {
        if (settings is not null)
        {
            if (settings.WindowState == WindowState.Minimized) settings.WindowState = WindowState.Normal;
            settings.Activate();
            return;
        }
        var panel = new SettingsWindow(this);
        settings = panel;
        panel.Closed += (_, _) => { settings = null; preview.Clear(); };
        panel.Show();
        panel.Activate();
    }

    private void Reposition()
    {
        positionItem.Checked = !positionItem.Checked;
        positionItem.Text = positionItem.Checked ? "完成位置调整" : "调整桌宠位置";
        overlay.SetRepositioning(positionItem.Checked);
    }

    private void TogglePause()
    {
        paused = !paused;
        pauseItem.Checked = paused;
        pauseItem.Text = paused ? "恢复反馈" : "暂停反馈";
        desktop.Paused = paused;
        if (paused) audio.Stop();
        ApplyKeyboard();
    }

    private void ApplyKeyboard()
    {
        try { keyboard.SetEnabled(preferences.GlobalKeyboard && !paused); }
        catch (Win32Exception error)
        {
            preferences = preferences with { GlobalKeyboard = false };
            desktop.Preferences = preview.Preferences = preferences;
            tray.ShowBalloonTip(4000, "溪言桌宠", "无法开启跨应用反馈。 " + error.Message, Forms.ToolTipIcon.Warning);
        }
        settings?.UpdateKeyboardStatus();
    }

    private void Advance()
    {
        keyboard.ReconcileFocusAndKeys();
        var now = Now;
        desktop.Tick(now);
        if (resultUntil > 0 && now >= resultUntil)
        {
            resultUntil = 0;
            TaskFeedback(desktop, tasks.Count > 0 ? "工作中" : null);
        }
        overlay.View.Now = now;
        overlay.View.InvalidateVisual();
        settings?.AdvancePreview(now);
    }

    protected override void OnExit(ExitEventArgs e)
    {
        timer.Stop();
        keyboard?.Dispose();
        receiver?.Dispose();
        audio.Dispose();
        if (tray is not null)
        {
            tray.Visible = false;
            tray.ContextMenuStrip?.Dispose();
            tray.Dispose();
        }
        trayIcon?.Dispose();
        base.OnExit(e);
    }

    private static Drawing.Icon MakeTrayIcon()
    {
        using var bitmap = new Drawing.Bitmap(32, 32);
        using var canvas = Drawing.Graphics.FromImage(bitmap);
        using var shell = new Drawing.SolidBrush(Drawing.Color.FromArgb(255, 242, 218, 183));
        using var keys = new Drawing.SolidBrush(Drawing.Color.FromArgb(255, 54, 41, 32));
        canvas.FillRectangle(keys, 1, 5, 30, 22);
        canvas.FillRectangle(shell, 3, 7, 26, 18);
        for (var row = 0; row < 2; row++)
            for (var column = 0; column < 5; column++)
                canvas.FillRectangle(keys, 6 + column * 4, 10 + row * 4, 3, 2);
        canvas.FillRectangle(keys, 10, 19, 12, 2);
        var handle = bitmap.GetHicon();
        try
        {
            using var temporary = Drawing.Icon.FromHandle(handle);
            return (Drawing.Icon)temporary.Clone();
        }
        finally { DestroyIcon(handle); }
    }

    [DllImport("user32.dll")]
    private static extern bool DestroyIcon(nint icon);
}
