using System.Runtime.InteropServices;

namespace FUtter;

public sealed class TrayIcon : IDisposable
{
    private readonly IntPtr _hwnd;
    private readonly Action _onOpen;
    private readonly Action _onSetup;
    private readonly Action _onQuit;
    private readonly Func<string>? _getLanguage;
    private readonly Func<string>? _getState;
    private readonly NativeMethods.SUBCLASSPROC _subclassProc;
    private IntPtr _icon;
    private bool _ownsIcon;
    private bool _added;
    private string _tip;

    public TrayIcon(
        IntPtr hwnd,
        string tip,
        Action onOpen,
        Action onSetup,
        Action onQuit,
        Func<string>? getLanguage = null,
        Func<string>? getState = null)
    {
        _hwnd = hwnd;
        _tip = tip;
        _onOpen = onOpen;
        _onSetup = onSetup;
        _onQuit = onQuit;
        _getLanguage = getLanguage;
        _getState = getState;
        _subclassProc = SubclassProc;

        NativeMethods.SetWindowSubclass(_hwnd, _subclassProc, (UIntPtr)17, IntPtr.Zero);
        AddIcon();
    }

    public void UpdateTip(string tip)
    {
        _tip = tip;
        if (!_added) return;
        var data = new NativeMethods.NOTIFYICONDATA
        {
            cbSize = Marshal.SizeOf<NativeMethods.NOTIFYICONDATA>(),
            hWnd = _hwnd,
            uID = 1,
            uFlags = NativeMethods.NIF_TIP,
            szTip = tip,
            szInfo = "",
            szInfoTitle = ""
        };
        NativeMethods.Shell_NotifyIconW(NativeMethods.NIM_MODIFY, ref data);
    }

    private void AddIcon()
    {
        IntPtr large = IntPtr.Zero;
        IntPtr small = IntPtr.Zero;
        try
        {
            var path = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(path))
            {
                NativeMethods.ExtractIconExW(path, 0, out large, out small, 1);
            }
        }
        catch
        {
            // Fall back to the stock application icon below.
        }
        _icon = small != IntPtr.Zero ? small : large;
        _ownsIcon = _icon != IntPtr.Zero;
        if (_icon == IntPtr.Zero)
        {
            _icon = NativeMethods.LoadIconW(IntPtr.Zero, (IntPtr)32512);
        }

        var data = new NativeMethods.NOTIFYICONDATA
        {
            cbSize = Marshal.SizeOf<NativeMethods.NOTIFYICONDATA>(),
            hWnd = _hwnd,
            uID = 1,
            uFlags = NativeMethods.NIF_MESSAGE | NativeMethods.NIF_ICON | NativeMethods.NIF_TIP,
            uCallbackMessage = NativeMethods.WM_APP_TRAY,
            hIcon = _icon,
            szTip = _tip,
            szInfo = "",
            szInfoTitle = ""
        };
        _added = NativeMethods.Shell_NotifyIconW(NativeMethods.NIM_ADD, ref data);
    }

    private IntPtr SubclassProc(IntPtr hWnd, uint uMsg, IntPtr wParam, IntPtr lParam, UIntPtr uIdSubclass, IntPtr dwRefData)
    {
        if (uMsg == NativeMethods.WM_APP_TRAY)
        {
            int mouseMessage = (int)(lParam.ToInt64() & 0xFFFF);
            if (mouseMessage is 0x0202 or 0x0203) // WM_LBUTTONUP, WM_LBUTTONDBLCLK
            {
                _onOpen();
                return IntPtr.Zero;
            }
            if (mouseMessage == 0x0205) // WM_RBUTTONUP
            {
                ShowMenu();
                return IntPtr.Zero;
            }
        }
        return NativeMethods.DefSubclassProc(hWnd, uMsg, wParam, lParam);
    }

    private void ShowMenu()
    {
        var menu = NativeMethods.CreatePopupMenu();
        if (menu == IntPtr.Zero) return;
        try
        {
            NativeMethods.AppendMenuW(menu, NativeMethods.MF_STRING, (UIntPtr)1, "Open FUtter");
            NativeMethods.AppendMenuW(menu, NativeMethods.MF_STRING, (UIntPtr)2, "Setup…");
            NativeMethods.AppendMenuW(menu, NativeMethods.MF_SEPARATOR, UIntPtr.Zero, null);
            if (_getLanguage is not null)
            {
                NativeMethods.AppendMenuW(menu, NativeMethods.MF_STRING | NativeMethods.MF_GRAYED, UIntPtr.Zero, "Language: " + _getLanguage());
            }
            if (_getState is not null)
            {
                NativeMethods.AppendMenuW(menu, NativeMethods.MF_STRING | NativeMethods.MF_GRAYED, UIntPtr.Zero, _getState());
            }
            if (_getLanguage is not null || _getState is not null)
            {
                NativeMethods.AppendMenuW(menu, NativeMethods.MF_SEPARATOR, UIntPtr.Zero, null);
            }
            NativeMethods.AppendMenuW(menu, NativeMethods.MF_STRING, (UIntPtr)3, "Quit FUtter");
            NativeMethods.GetCursorPos(out var point);
            NativeMethods.SetForegroundWindow(_hwnd);
            int command = NativeMethods.TrackPopupMenu(
                menu,
                NativeMethods.TPM_RIGHTBUTTON | NativeMethods.TPM_RETURNCMD | NativeMethods.TPM_NONOTIFY,
                point.X,
                point.Y,
                0,
                _hwnd,
                IntPtr.Zero);
            NativeMethods.PostMessageW(_hwnd, 0x0000, IntPtr.Zero, IntPtr.Zero);
            switch (command)
            {
                case 1: _onOpen(); break;
                case 2: _onSetup(); break;
                case 3: _onQuit(); break;
            }
        }
        finally
        {
            NativeMethods.DestroyMenu(menu);
        }
    }

    public void Dispose()
    {
        if (_added)
        {
            var data = new NativeMethods.NOTIFYICONDATA
            {
                cbSize = Marshal.SizeOf<NativeMethods.NOTIFYICONDATA>(),
                hWnd = _hwnd,
                uID = 1,
                szTip = "",
                szInfo = "",
                szInfoTitle = ""
            };
            NativeMethods.Shell_NotifyIconW(NativeMethods.NIM_DELETE, ref data);
            _added = false;
        }
        NativeMethods.RemoveWindowSubclass(_hwnd, _subclassProc, (UIntPtr)17);
        if (_ownsIcon && _icon != IntPtr.Zero)
        {
            NativeMethods.DestroyIcon(_icon);
        }
    }
}
