using System;
using System.Collections.Generic;
using System.Linq;

namespace XiyanDesktopPet;

internal sealed class PetState
{
    private readonly List<int> pressed = new();
    private double releaseUntil;
    private double lastTurn;
    private double lastAudio = double.NegativeInfinity;
    private Pose facing = Pose.Front;

    internal Theme? Theme { get; set; }
    internal Preferences Preferences { get; set; } = new();
    internal string Caption { get; private set; } = "";
    internal double LastTyping { get; private set; } = double.NegativeInfinity;
    internal double LastTap { get; private set; } = double.NegativeInfinity;
    internal double LastTouch { get; private set; } = double.NegativeInfinity;
    internal string? Status { get; set; }
    internal bool Paused { get; set; }

    internal void Touch(double now) => LastTouch = now;

    internal Pose PoseAt(double now) => now - LastTyping < 0.46 ? facing : Pose.Idle;

    internal void Tick(double now)
    {
        if (pressed.Count == 0 && now >= releaseUntil)
            Caption = "";
    }

    internal void Clear()
    {
        pressed.Clear();
        Caption = "";
        LastTyping = LastTap = LastTouch = double.NegativeInfinity;
        facing = Pose.Front;
    }

    internal bool Input(int key, bool down, double now)
    {
        if (KeyLabel(key) is null) return false;
        if (!down)
        {
            if (!pressed.Remove(key)) return false;
            releaseUntil = now + 0.35;
            if (pressed.Count > 0) UpdateCaption();
            return false;
        }
        if (pressed.Contains(key)) return false;

        pressed.Add(key);
        UpdateCaption();
        if (IsModifier(key)) return false;

        if (IsTypingKey(key) && !pressed.Any(item => KeyLabel(item) is "Ctrl" or "Alt" or "Win"))
        {
            if (now - LastTyping >= 0.46)
            {
                if (now - LastTyping >= 1.30) facing = Pose.Front;
                lastTurn = now;
            }
            else if (now - lastTurn >= Preferences.Motion.TurnInterval)
            {
                facing = facing switch { Pose.Front => Pose.Side, Pose.Side => Pose.OverShoulder, _ => Pose.Front };
                lastTurn = now;
            }
            LastTyping = now;
        }
        if (now - LastTap >= 0.105) LastTap = now;
        if (now - lastAudio < 0.18) return false;
        lastAudio = now;
        return true;
    }

    private void UpdateCaption()
    {
        var keys = pressed.Where(IsModifier).Select(KeyLabel).Distinct();
        var last = pressed.FindLastIndex(key => !IsModifier(key));
        if (last >= 0) keys = keys.Append(KeyLabel(pressed[last]));
        Caption = string.Join(" + ", keys);
    }

    private static bool IsModifier(int key) =>
        key is 0x10 or 0x11 or 0x12 or 0x5B or 0x5C or >= 0xA0 and <= 0xA5;

    private static bool IsTypingKey(int key) =>
        key is 0x20 or >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A
            or >= 0x60 and <= 0x6F or >= 0xBA and <= 0xC0 or >= 0xDB and <= 0xDF or 0xE2;

    private static string? KeyLabel(int key) => key switch
    {
        >= 0x30 and <= 0x39 or >= 0x41 and <= 0x5A => ((char)key).ToString(),
        >= 0x70 and <= 0x87 => $"F{key - 0x6F}",
        >= 0x60 and <= 0x69 => $"Num {key - 0x60}",
        0x08 => "Backspace", 0x09 => "Tab", 0x0D => "Enter",
        0x10 or 0xA0 or 0xA1 => "Shift",
        0x11 or 0xA2 or 0xA3 => "Ctrl",
        0x12 or 0xA4 or 0xA5 => "Alt",
        0x13 => "Pause", 0x14 => "Caps Lock", 0x1B => "Esc", 0x20 => "Space",
        0x21 => "Page Up", 0x22 => "Page Down", 0x23 => "End", 0x24 => "Home",
        0x25 => "←", 0x26 => "↑", 0x27 => "→", 0x28 => "↓",
        0x2C => "Print Screen", 0x2D => "Insert", 0x2E => "Delete",
        0x5B or 0x5C => "Win", 0x5D => "Menu",
        0x6A => "Num *", 0x6B => "Num +", 0x6D => "Num -", 0x6E => "Num .", 0x6F => "Num /",
        0x90 => "Num Lock", 0x91 => "Scroll Lock",
        0xBA => ";", 0xBB => "=", 0xBC => ",", 0xBD => "-", 0xBE => ".", 0xBF => "/",
        0xC0 => "`", 0xDB => "[", 0xDC => "\\", 0xDD => "]", 0xDE => "'", 0xE2 => "OEM 102",
        _ => null
    };
}
