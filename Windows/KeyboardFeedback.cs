using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;
using System.Windows.Automation;
using System.Windows.Threading;

namespace XiyanDesktopPet;

internal sealed class KeyboardFeedback : IDisposable
{
    private readonly Dispatcher ui = Dispatcher.CurrentDispatcher;
    private readonly Action<int, bool> input;
    private readonly Action reset;
    private readonly Thread hookThread;
    private readonly Native.KeyboardProc hookProc;
    private readonly Channel<Stroke> pending = Channel.CreateBounded<Stroke>(new BoundedChannelOptions(8)
    {
        SingleReader = true,
        SingleWriter = true,
        FullMode = BoundedChannelFullMode.DropOldest
    });
    private readonly TaskCompletionSource<Dispatcher> ready = new(TaskCreationOptions.RunContinuationsAsynchronously);
    private volatile bool enabled;
    private int epoch;
    private nint hook;
    private Target lastDelivered;
    private readonly HashSet<int> displayed = new();

    private readonly record struct Target(nint Window, nint Focus, uint Process)
    {
        internal bool IsValid => Focus != 0 && Process != 0;
    }

    private readonly record struct Stroke(int Key, bool Down, Target Target, long At, int Epoch);

    internal KeyboardFeedback(Action<int, bool> input, Action reset)
    {
        this.input = input;
        this.reset = reset;
        hookProc = OnKeyboard;
        hookThread = new Thread(RunHookThread) { IsBackground = true, Name = "Keyboard feedback" };
        hookThread.SetApartmentState(ApartmentState.STA);
        hookThread.Start();
        _ = Task.Run(ProcessAsync);
    }

    private void RunHookThread()
    {
        ready.SetResult(Dispatcher.CurrentDispatcher);
        Dispatcher.Run();
    }

    internal void SetEnabled(bool value)
    {
        if (enabled == value) return;
        enabled = false;
        Clear();
        ready.Task.GetAwaiter().GetResult().Invoke(() =>
        {
            if (!value)
            {
                RemoveHook();
                return;
            }
            if (hook == 0) hook = Native.SetWindowsHookEx(13, hookProc, Native.GetModuleHandle(null), 0);
            if (hook == 0) throw new Win32Exception();
            enabled = true;
        });
    }

    internal void Clear()
    {
        Interlocked.Increment(ref epoch);
        lastDelivered = default;
        displayed.Clear();
        reset();
    }

    internal void ReconcileFocusAndKeys()
    {
        if (!lastDelivered.IsValid) return;
        if (lastDelivered != GetTarget())
        {
            Clear();
            return;
        }
        if (displayed.Count == 0) return;
        foreach (var key in displayed.Where(key => (Native.GetAsyncKeyState(key) & 0x8000) == 0).ToArray())
        {
            displayed.Remove(key);
            input(key, false);
        }
    }

    private nint OnKeyboard(int code, nint message, nint data)
    {
        var kind = (int)message;
        if (code == 0 && enabled && (kind is 0x0100 or 0x0101 or 0x0104 or 0x0105)
            && (Marshal.ReadInt32(data, 8) & 0x10) == 0)
        {
            var generation = Volatile.Read(ref epoch);
            var target = GetTarget();
            if (target.IsValid && HasNativeEditFocus(target))
            {
                var key = Marshal.ReadInt32(data);
                var down = kind is 0x0100 or 0x0104;
                pending.Writer.TryWrite(new(key, down, target, Environment.TickCount64, generation));
            }
        }
        // The pet never intercepts keyboard events.
        return Native.CallNextHookEx(0, code, message, data);
    }

    private static Target GetTarget()
    {
        var window = Native.GetForegroundWindow();
        if (window == 0) return default;
        var thread = Native.GetWindowThreadProcessId(window, out var process);
        if (thread == 0 || process == 0 || process == Environment.ProcessId) return default;
        var info = new Native.GuiThreadInfo { Size = Marshal.SizeOf<Native.GuiThreadInfo>() };
        if (!Native.GetGUIThreadInfo(thread, ref info) || info.Active != window || info.Focus == 0)
            return default;
        return new(window, info.Focus, process);
    }

    private async Task ProcessAsync()
    {
        await foreach (var stroke in pending.Reader.ReadAllAsync())
        {
            if (!IsCurrent(stroke) || !CanShow(stroke.Target)) continue;
            await ui.InvokeAsync(() =>
            {
                if (!IsCurrent(stroke)) return;
                if (lastDelivered != stroke.Target)
                {
                    displayed.Clear();
                    reset();
                    lastDelivered = stroke.Target;
                }
                var changed = stroke.Down ? displayed.Add(stroke.Key) : displayed.Remove(stroke.Key);
                if (changed) input(stroke.Key, stroke.Down);
            }, DispatcherPriority.Input);
        }
    }

    private bool IsCurrent(Stroke stroke) => enabled && stroke.Epoch == Volatile.Read(ref epoch)
        && Environment.TickCount64 - stroke.At <= 200 && stroke.Target == GetTarget();

    private static bool HasNativeEditFocus(Target target)
    {
        // Windowless inputs can change fields through the same HWND.
        var className = new StringBuilder(128);
        if (Native.GetClassName(target.Focus, className, className.Capacity) == 0
            || className.ToString() is not ("Edit" or "RichEdit20W" or "RichEdit50W" or "RICHEDIT50W" or "RichEditD2DPT"))
            return false;

        var style = Native.GetWindowLong(target.Focus, -16);
        return (style & (0x0020 | 0x0800)) == 0; // ES_PASSWORD | ES_READONLY
    }

    private static bool CanShow(Target target)
    {
        if (!HasNativeEditFocus(target)) return false;
        try
        {
            var focused = AutomationElement.FocusedElement;
            return focused is not null
                && focused.Current.ProcessId == target.Process
                && new IntPtr(focused.Current.NativeWindowHandle) == target.Focus
                && focused.Current.IsEnabled
                && focused.Current.HasKeyboardFocus
                && !focused.Current.IsPassword
                && (focused.Current.ControlType == ControlType.Edit
                    || focused.Current.ControlType == ControlType.Document);
        }
        catch (Exception error) when (error is COMException or ElementNotAvailableException
            or ElementNotEnabledException or InvalidOperationException or UnauthorizedAccessException or ArgumentException)
        {
            return false;
        }
    }

    private void RemoveHook()
    {
        if (hook == 0) return;
        Native.UnhookWindowsHookEx(hook);
        hook = 0;
    }

    public void Dispose()
    {
        enabled = false;
        pending.Writer.TryComplete();
        ready.Task.GetAwaiter().GetResult().Invoke(() =>
        {
            RemoveHook();
            Dispatcher.CurrentDispatcher.BeginInvokeShutdown(DispatcherPriority.Send);
        });
    }
}

internal static class Native
{
    internal delegate nint KeyboardProc(int code, nint message, nint data);

    [StructLayout(LayoutKind.Sequential)]
    internal struct GuiThreadInfo
    {
        internal int Size;
        internal uint Flags;
        internal nint Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        internal int CaretLeft, CaretTop, CaretRight, CaretBottom;
    }

    [DllImport("user32.dll", EntryPoint = "SetWindowsHookExW", SetLastError = true)]
    internal static extern nint SetWindowsHookEx(int id, KeyboardProc callback, nint module, uint thread);

    [DllImport("user32.dll")]
    internal static extern bool UnhookWindowsHookEx(nint hook);

    [DllImport("user32.dll")]
    internal static extern nint CallNextHookEx(nint hook, int code, nint message, nint data);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    internal static extern nint GetModuleHandle(string? module);

    [DllImport("user32.dll")]
    internal static extern nint GetForegroundWindow();

    [DllImport("user32.dll")]
    internal static extern short GetAsyncKeyState(int key);

    [DllImport("user32.dll")]
    internal static extern uint GetWindowThreadProcessId(nint window, out uint process);

    [DllImport("user32.dll")]
    internal static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    internal static extern int GetClassName(nint window, StringBuilder name, int limit);

    [DllImport("user32.dll", EntryPoint = "GetWindowLongW")]
    internal static extern int GetWindowLong(nint window, int index);

    [DllImport("user32.dll", EntryPoint = "SetWindowLongW")]
    internal static extern int SetWindowLong(nint window, int index, int value);
}
