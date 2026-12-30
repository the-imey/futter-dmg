using System.Runtime.InteropServices;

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
    public static readonly WindowsShortcut Alt = new("alt", "Alt", ShortcutModifiers.Alt, null);
    public static readonly WindowsShortcut Shift = new("shift", "Shift", ShortcutModifiers.Shift, null);
    public static readonly WindowsShortcut CtrlShiftSpace = new("ctrl_shift_space", "Ctrl + Shift + Space", ShortcutModifiers.Control | ShortcutModifiers.Shift, 0x20);
    public static readonly WindowsShortcut AltSpace = new("alt_space", "Alt + Space", ShortcutModifiers.Alt, 0x20);

    public static readonly WindowsShortcut[] All = { Control, Alt, Shift, CtrlShiftSpace, AltSpace };

    public static WindowsShortcut FromId(string? id) =>
        All.FirstOrDefault(s => s.Id == id) ?? Control;
}

public sealed class GlobalKeyboardHook : IDisposable
{
    private readonly NativeMethods.LowLevelKeyboardProc _proc;
    private IntPtr _hook;
    private readonly HashSet<int> _down = new();
    private WindowsShortcut _shortcut = WindowsShortcut.Control;
    private bool _active;

    public event Action? Pressed;
    public event Action? Released;
    public bool IsInstalled => _hook != IntPtr.Zero;

    public GlobalKeyboardHook()
    {
        _proc = HookCallback;
    }

    public void SetShortcut(WindowsShortcut shortcut)
    {
        _shortcut = shortcut;
        _active = false;
    }

    public bool Install()
    {
        if (_hook != IntPtr.Zero) return true;
        _hook = NativeMethods.SetWindowsHookExW(
            NativeMethods.WH_KEYBOARD_LL,
            _proc,
            NativeMethods.GetModuleHandleW(null),
            0);
        return _hook != IntPtr.Zero;
    }

    public void Uninstall()
    {
        if (_hook != IntPtr.Zero)
        {
            NativeMethods.UnhookWindowsHookEx(_hook);
            _hook = IntPtr.Zero;
        }
    }

    private IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            int message = wParam.ToInt32();
            bool isDown = message == NativeMethods.WM_KEYDOWN || message == NativeMethods.WM_SYSKEYDOWN;
            bool isUp = message == NativeMethods.WM_KEYUP || message == NativeMethods.WM_SYSKEYUP;
            if (isDown || isUp)
            {
                var info = Marshal.PtrToStructure<NativeMethods.KBDLLHOOKSTRUCT>(lParam);
                int vk = (int)info.vkCode;
                if (isDown) _down.Add(vk); else _down.Remove(vk);
                Evaluate(isDown ? vk : 0);
            }
        }
        return NativeMethods.CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    private void Evaluate(int changedVk)
    {
        bool pressed;
        if (_shortcut.Vk is int targetVk)
        {
            bool modifiersMatch = HasModifiers(_shortcut.Modifiers);
            if (changedVk == targetVk)
            {
                pressed = _down.Contains(targetVk) && modifiersMatch;
            }
            else
            {
                pressed = _down.Contains(targetVk) && modifiersMatch;
            }
        }
        else
        {
            bool modifiersMatch = HasModifiers(_shortcut.Modifiers);
            bool otherKeyDown = _down.Any(vk => !IsModifierKey(vk));
            pressed = modifiersMatch && !otherKeyDown;
        }

        if (pressed == _active) return;
        _active = pressed;
        if (pressed) Pressed?.Invoke(); else Released?.Invoke();
    }

    private bool HasModifiers(ShortcutModifiers required)
    {
        if (required.HasFlag(ShortcutModifiers.Control) && !IsAnyDown(NativeMethods.VK_CONTROL, NativeMethods.VK_LCONTROL, NativeMethods.VK_RCONTROL)) return false;
        if (required.HasFlag(ShortcutModifiers.Alt) && !IsAnyDown(NativeMethods.VK_MENU, NativeMethods.VK_LMENU, NativeMethods.VK_RMENU)) return false;
        if (required.HasFlag(ShortcutModifiers.Shift) && !IsAnyDown(NativeMethods.VK_SHIFT, NativeMethods.VK_LSHIFT, NativeMethods.VK_RSHIFT)) return false;
        if (required.HasFlag(ShortcutModifiers.Win) && !IsAnyDown(NativeMethods.VK_LWIN, NativeMethods.VK_RWIN)) return false;
        return true;
    }

    private bool IsAnyDown(params int[] keys) => keys.Any(_down.Contains);

    private static bool IsModifierKey(int vk) =>
        vk is NativeMethods.VK_CONTROL or NativeMethods.VK_LCONTROL or NativeMethods.VK_RCONTROL
            or NativeMethods.VK_MENU or NativeMethods.VK_LMENU or NativeMethods.VK_RMENU
            or NativeMethods.VK_SHIFT or NativeMethods.VK_LSHIFT or NativeMethods.VK_RSHIFT
            or NativeMethods.VK_LWIN or NativeMethods.VK_RWIN;

    public void Dispose()
    {
        Uninstall();
    }
}
