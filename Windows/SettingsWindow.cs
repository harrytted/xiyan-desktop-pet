using System;
using System.ComponentModel;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using Microsoft.Win32;

namespace XiyanDesktopPet;

internal sealed class SettingsWindow : Window
{
    private static readonly Brush Ink = PetView.Brush("#372D25");
    private static readonly Brush MutedInk = PetView.Brush("#6C5B50");
    private static readonly Brush Card = PetView.Brush("#FFFAF1");
    private static readonly Brush Line = PetView.Brush("#E5D8C5");
    private readonly PetApplication app;
    private readonly PetView pet;
    private readonly Border focusArea;
    private readonly Button trialButton;
    private readonly TextBlock inputStatus = Text("");
    private readonly ComboBox themes = new() { MinWidth = 165, DisplayMemberPath = nameof(ThemeChoice.Name) };
    private readonly CheckBox global;
    private readonly Slider interval;
    private readonly Slider strength;
    private readonly CheckBox bell;
    private CancellationTokenSource? demo;
    private bool refreshing;

    internal SettingsWindow(PetApplication app)
    {
        this.app = app;
        Title = "溪言桌宠 · 设置";
        Background = PetView.Brush("#F1E8DB");
        Foreground = Ink;
        FontFamily = new FontFamily("Segoe UI, Microsoft YaHei UI");
        FontSize = 14;
        UseLayoutRounding = true;
        Width = 540;
        Height = 730;
        MinWidth = 430;
        MinHeight = 445;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        var contents = new StackPanel { Margin = new Thickness(24, 18, 24, 18) };
        contents.Children.Add(new TextBlock
        {
            Text = "溪言桌宠", FontSize = 28, FontWeight = FontWeights.SemiBold, Margin = new Thickness(2, 0, 0, 12)
        });

        pet = new PetView(app.Preview, isPreview: true) { Height = 140, ClipToBounds = true };
        focusArea = new Border
        {
            Focusable = true, BorderThickness = new Thickness(1), BorderBrush = Line,
            CornerRadius = new CornerRadius(9), Child = pet, Background = PetView.Brush("#F4E9D9")
        };
        AutomationProperties.SetName(focusArea, "按键预览区，Escape 结束");
        KeyboardNavigation.SetIsTabStop(focusArea, false);
        focusArea.PreviewKeyDown += PreviewDown;
        focusArea.PreviewKeyUp += PreviewUp;
        focusArea.GotKeyboardFocus += (_, _) => { focusArea.BorderBrush = Ink; LabelTrialButton(true); };
        focusArea.LostKeyboardFocus += (_, _) =>
        {
            app.Preview.Clear();
            focusArea.BorderBrush = Line;
            LabelTrialButton(false);
        };
        trialButton = ActionButton("试按键盘", () =>
        {
            CancelDemo();
            focusArea.Focus();
        });
        var sample = ActionButton("播放示例", () => _ = PlaySampleAsync());
        var previewCard = Section(contents, "预览");
        previewCard.Children.Add(focusArea);
        previewCard.Children.Add(Row(trialButton, sample));

        var themeCard = Section(contents, "角色主题");
        themes.SelectionChanged += (_, _) =>
        {
            if (refreshing || themes.SelectedItem is not ThemeChoice choice) return;
            Run(() => app.SelectTheme(choice.Id));
            RefreshThemes();
        };
        themeCard.Children.Add(Row(themes, ActionButton("导入主题…", ImportTheme)));

        var actionCard = Section(contents, "动作节奏");
        actionCard.Children.Add(Row(
            ActionButton("安静", () => SetMotion(Motion.Quiet)),
            ActionButton("自然", () => SetMotion(Motion.Natural)),
            ActionButton("活泼", () => SetMotion(Motion.Lively))));
        interval = AddSlider(actionCard, "转身间隔", 0.7, 3, app.Settings.Motion.TurnInterval, " 秒",
            value => SetMotion(app.Settings.Motion with { TurnInterval = value }));
        strength = AddSlider(actionCard, "动作幅度", 0.4, 1.6, app.Settings.Motion.Strength, " ×",
            value => SetMotion(app.Settings.Motion with { Strength = value }));
        bell = Toggle(actionCard, "铃铛振波", app.Settings.Motion.Bell,
            value => SetMotion(app.Settings.Motion with { Bell = value }));

        var inputCard = Section(contents, "按键与窗口");
        global = Toggle(inputCard, "跨应用按键反馈", app.Settings.GlobalKeyboard,
            value => Run(() => app.UpdateSettings(app.Settings with { GlobalKeyboard = value })));
        inputCard.Children.Add(inputStatus);
        inputCard.Children.Add(Text("仅在可识别的原生编辑框中显示键位。按键反馈在本机处理。"));
        Toggle(inputCard, "鼠标穿透", app.Settings.ClickThrough,
            value => Run(() => app.UpdateSettings(app.Settings with { ClickThrough = value })));
        Toggle(inputCard, "减少动画", app.Settings.ReducedMotion,
            value => Run(() => app.UpdateSettings(app.Settings with { ReducedMotion = value })));
        UpdateKeyboardStatus();

        var soundCard = Section(contents, "音效");
        Toggle(soundCard, "静音", app.Settings.Muted,
            value => Run(() => app.UpdateSettings(app.Settings with { Muted = value })));
        AddSlider(soundCard, "音量", 0, 1, app.Settings.Volume, "",
            value => Run(() => app.UpdateSettings(app.Settings with { Volume = value })));
        AddSound(soundCard, Sound.Bounce, "按键反馈");
        AddSound(soundCard, Sound.Touch, "点击桌宠");
        AddSound(soundCard, Sound.Finished, "任务结束");
        AddSound(soundCard, Sound.Attention, "任务异常");

        var integration = Section(contents, "Codex 联动");
        var copy = ActionButton("复制 PowerShell 命令", () => Run(() =>
        {
            var path = app.BridgePath.Replace("'", "''", StringComparison.Ordinal);
            Clipboard.SetText($"codex exec --json '替换为你的任务' | & '{path}'");
        }));
        copy.IsEnabled = File.Exists(app.BridgePath);
        integration.Children.Add(Row(copy));
        if (!copy.IsEnabled) integration.Children.Add(Text("打包版附带联动接入器。"));

        RefreshThemes();
        Content = new ScrollViewer { Content = contents, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
        Closed += (_, _) => CancelDemo();
    }

    internal void UpdateKeyboardStatus()
    {
        inputStatus.Text = app.KeyboardStatus;
        Refresh(() => global.IsChecked = app.Settings.GlobalKeyboard);
    }

    internal void AdvancePreview(double now)
    {
        app.Preview.Tick(now);
        pet.Now = now;
        pet.InvalidateVisual();
    }

    private void LabelTrialButton(bool active) => trialButton.Content = active ? "试按中（Esc 结束）" : "试按键盘";

    private void PreviewDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            trialButton.Focus();
            e.Handled = true;
            return;
        }
        app.Input(app.Preview, KeyInterop.VirtualKeyFromKey(e.Key == Key.System ? e.SystemKey : e.Key), true);
        e.Handled = true;
    }

    private void PreviewUp(object sender, KeyEventArgs e)
    {
        app.Input(app.Preview, KeyInterop.VirtualKeyFromKey(e.Key == Key.System ? e.SystemKey : e.Key), false);
        e.Handled = true;
    }

    private async Task PlaySampleAsync()
    {
        CancelDemo();
        var cancellation = new CancellationTokenSource();
        demo = cancellation;
        var token = cancellation.Token;
        try
        {
            app.TaskFeedback(app.Preview, "工作中");
            var taps = (int)Math.Ceiling(app.Settings.Motion.TurnInterval / 0.24) + 3;
            for (int i = 0; i < taps; i++)
            {
                var key = i % 2 == 0 ? 'A' : 'S';
                app.Input(app.Preview, key, true);
                await Task.Delay(95, token);
                app.Input(app.Preview, key, false);
                await Task.Delay(145, token);
            }
            app.Preview.Touch(app.Now);
            app.TaskFeedback(app.Preview, "已完成", Sound.Finished);
            await Task.Delay(2000, token);
            app.TaskFeedback(app.Preview, "需留意", Sound.Attention);
            await Task.Delay(1800, token);
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        finally
        {
            if (demo == cancellation) CancelDemo();
        }
    }

    private void CancelDemo()
    {
        if (demo is null) return;
        demo.Cancel();
        demo.Dispose();
        demo = null;
        app.TaskFeedback(app.Preview, null);
        app.Preview.Clear();
    }

    private void ImportTheme()
    {
        var dialog = new OpenFolderDialog { Title = "选中包含 theme.json 的文件夹" };
        if (dialog.ShowDialog(this) != true) return;
        Run(() => app.ImportTheme(dialog.FolderName));
        RefreshThemes();
    }

    private void RefreshThemes()
    {
        Run(() => Refresh(() =>
        {
            themes.ItemsSource = app.ThemeChoices;
            themes.SelectedValuePath = nameof(ThemeChoice.Id);
            themes.SelectedValue = app.SelectedTheme;
        }));
    }

    private void SetMotion(Motion motion)
    {
        if (refreshing) return;
        Run(() => app.UpdateSettings(app.Settings with { Motion = motion.Normalize() }));
        Refresh(() =>
        {
            interval.Value = app.Settings.Motion.TurnInterval;
            strength.Value = app.Settings.Motion.Strength;
            bell.IsChecked = app.Settings.Motion.Bell;
        });
    }

    private void AddSound(Panel parent, Sound sound, string name)
    {
        var play = ActionButton("试听", () => app.PreviewSound(sound));
        play.IsEnabled = app.HasSound(sound);
        var add = ActionButton("导入…");
        add.Click += async (_, _) =>
        {
            var dialog = new OpenFileDialog { Title = name, Filter = "音频 (*.wav;*.mp3;*.m4a)|*.wav;*.mp3;*.m4a" };
            if (dialog.ShowDialog(this) != true) return;
            add.IsEnabled = false;
            try
            {
                await app.ImportSoundAsync(sound, dialog.FileName);
                play.IsEnabled = true;
            }
            catch (Exception error) when (LocalData.IsFileError(error))
            {
                if (IsLoaded) MessageBox.Show(this, error.Message, "溪言桌宠", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
            finally { add.IsEnabled = true; }
        };
        var label = Text(name);
        label.Width = 76;
        label.VerticalAlignment = VerticalAlignment.Center;
        parent.Children.Add(Row(label, add, play));
    }

    private void Refresh(Action method)
    {
        var previous = refreshing;
        refreshing = true;
        try { method(); }
        finally { refreshing = previous; }
    }

    private void Run(Action action)
    {
        try { action(); }
        catch (Exception error) when (LocalData.IsFileError(error) || error is Win32Exception or System.Runtime.InteropServices.ExternalException)
        {
            MessageBox.Show(this, error.Message, "溪言桌宠", MessageBoxButton.OK, MessageBoxImage.Warning);
            UpdateKeyboardStatus();
        }
    }

    private static StackPanel Section(Panel parent, string title)
    {
        var panel = new StackPanel();
        panel.Children.Add(new TextBlock
        {
            Text = title, Foreground = Ink, FontSize = 16, FontWeight = FontWeights.SemiBold,
            Margin = new Thickness(0, 0, 0, 8)
        });
        parent.Children.Add(new Border
        {
            Child = panel, Background = Card, BorderBrush = Line, BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(12), Padding = new Thickness(13), Margin = new Thickness(0, 0, 0, 12)
        });
        return panel;
    }

    private static TextBlock Text(string label) => new()
    {
        Text = label, Foreground = MutedInk, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 3, 0, 3)
    };

    private static Button ActionButton(string label, Action? action = null)
    {
        var button = new Button
        {
            Content = label, Foreground = Ink, Background = PetView.Brush("#F8EBD6"), BorderBrush = Line,
            Padding = new Thickness(10, 4, 10, 4), MinHeight = 30, MinWidth = 64
        };
        if (action is not null) button.Click += (_, _) => action();
        return button;
    }

    private static StackPanel Row(params FrameworkElement[] items)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 4, 0, 2) };
        foreach (var item in items)
        {
            item.Margin = new Thickness(0, 0, 7, 0);
            row.Children.Add(item);
        }
        return row;
    }

    private CheckBox Toggle(Panel parent, string label, bool initial, Action<bool> change)
    {
        var box = new CheckBox { Content = label, Foreground = Ink, IsChecked = initial, Margin = new Thickness(0, 5, 0, 5) };
        box.Checked += (_, _) => { if (!refreshing) change(true); };
        box.Unchecked += (_, _) => { if (!refreshing) change(false); };
        parent.Children.Add(box);
        return box;
    }

    private Slider AddSlider(Panel parent, string label, double minimum, double maximum, double value,
        string suffix, Action<double> change)
    {
        var caption = Text($"{label}  {value:0.00}{suffix}");
        var control = new Slider
        {
            Minimum = minimum, Maximum = maximum, Value = value, TickFrequency = 0.05,
            IsSnapToTickEnabled = true, Margin = new Thickness(0, 1, 0, 7)
        };
        AutomationProperties.SetName(control, label);
        control.ValueChanged += (_, e) =>
        {
            caption.Text = $"{label}  {e.NewValue:0.00}{suffix}";
            if (!refreshing) change(e.NewValue);
        };
        parent.Children.Add(caption);
        parent.Children.Add(control);
        return control;
    }
}
