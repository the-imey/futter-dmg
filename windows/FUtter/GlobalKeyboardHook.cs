using System.Runtime.InteropServices;

namespace FUtter;

public sealed class GlobalKeyboardHook : IDisposable
{
    private readonly NativeMethods.LowLevelKeyboardProc _proc;
    private IntPtr _hook;
    private readonly HashSet<int> _down = new();
    private WindowsShortcut _shortcut = WindowsShortcut.Control;
    private bool _active;
    private bool _suppressedUntilModifiersReleased;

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
        _suppressedUntilModifiersReleased = false;
        _down.Clear();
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
        _down.Clear();
        _active = false;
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
                const uint LLKHF_INJECTED = 0x10;
                if ((info.flags & LLKHF_INJECTED) == 0)
                {
                    int vk = (int)info.vkCode;
                    if (isDown) _down.Add(vk); else _down.Remove(vk);
                    Evaluate();
                }
            }
        }
        return NativeMethods.CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    private void Evaluate()
    {
        bool pressed;
        if (_shortcut.Vk is int targetVk)
        {
            pressed = _down.Contains(targetVk) && HasModifiers(_shortcut.Modifiers);
        }
        else
        {
            bool modifiersMatch = HasModifiers(_shortcut.Modifiers);
            bool otherKeyDown = _down.Any(vk => !IsModifierKey(vk));
            if (!modifiersMatch)
            {
                _suppressedUntilModifiersReleased = false;
                pressed = false;
            }
            else if (otherKeyDown)
            {
                if (_active)
                {
                    _suppressedUntilModifiersReleased = true;
                }
                pressed = false;
            }
            else
            {
                pressed = !_suppressedUntilModifiersReleased;
            }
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
