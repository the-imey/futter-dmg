namespace FUtter;

[Flags]
public enum ShortcutModifiers
{
    None = 0,
    Control = 1,
    Alt = 2,
    Shift = 4,
    Win = 8
}

public sealed record WindowsShortcut(string Id, string DisplayName, ShortcutModifiers Modifiers, int? Vk)
{
    public static readonly WindowsShortcut Control = new("ctrl", "Ctrl", ShortcutModifiers.Control, null);
    public static readonly WindowsShortcut Shift = new("shift", "Shift", ShortcutModifiers.Shift, null);
    public static readonly WindowsShortcut CtrlShift = new(
        "ctrl_shift", "Ctrl + Shift", ShortcutModifiers.Control | ShortcutModifiers.Shift, null);
    public static readonly WindowsShortcut F9 = new("f9", "F9", ShortcutModifiers.None, 0x78);

    public static readonly WindowsShortcut[] All = { Control, Shift, CtrlShift, F9 };

    public static WindowsShortcut FromId(string? id) =>
        All.FirstOrDefault(s => s.Id == id) ?? Control;

    public static bool IsReserved(WindowsShortcut shortcut)
    {
        if (shortcut.Modifiers.HasFlag(ShortcutModifiers.Win)) return true;
        if (shortcut.Vk == 0x20 && shortcut.Modifiers.HasFlag(ShortcutModifiers.Alt)) return true; // Alt+Space
        if (shortcut.Vk is null && shortcut.Modifiers == ShortcutModifiers.None) return true;
        if (shortcut.Vk is null && shortcut.Modifiers == (ShortcutModifiers.Control | ShortcutModifiers.Alt)) return true;
        return false;
    }
}
