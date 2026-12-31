using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;

namespace FUtter;

/// Borderless layered popup window. Its footprint stays at the maximum logical
/// size while visible; only the drawn capsule grows, so there is no per-frame
/// MoveAndResize and no one-bit GDI window region.
public sealed class OverlayWindow : IDisposable
{
    private const string WindowClassName = "FUtterOverlayWindow";
    private const double BackdropRefreshSeconds = 0.18;

    private readonly AppModel _model;
    private readonly DispatcherQueue _dispatcher;
    private readonly NativeMethods.WndProcDelegate _wndProc;
    private readonly OverlayRenderer _renderer = new();
    private readonly LayeredSurface _surface = new();
    private readonly BackdropCapture _capture = new();
    private readonly AutoResetEvent _frameSignal = new(false);
    private readonly AutoResetEvent _frameDone = new(false);
    private readonly IntPtr _hwnd;
    private Thread? _frameThread;

    private volatile bool _frameWanted;
    private volatile bool _disposed;
    private volatile bool _positionDirty;
    private int _framePending;
    private bool _windowShown;
    private bool _hiding;
    private double _lastFrameTime;
    private double _lastCaptureTime;

    private int _surfaceWidthPx;
    private int _surfaceHeightPx;
    private int _surfaceLeft;
    private int _surfaceTop;
    private double _scale = 1.0;
    private bool _surfaceReady;

    public IntPtr Hwnd => _hwnd;

    public OverlayWindow(AppModel model)
    {
        _model = model;
        _dispatcher = DispatcherQueue.GetForCurrentThread();
        _renderer.SetFonts(Ui.UiFont.Source, Ui.UiTextFont.Source, Ui.PersianFontFamilyName);
        _wndProc = WndProc;

        IntPtr instance = NativeMethods.GetModuleHandleW(null);
        var windowClass = new NativeMethods.WNDCLASSEX
        {
            cbSize = Marshal.SizeOf<NativeMethods.WNDCLASSEX>(),
            lpfnWndProc = Marshal.GetFunctionPointerForDelegate(_wndProc),
            hInstance = instance,
            lpszClassName = WindowClassName
        };
        ushort atom = NativeMethods.RegisterClassExW(ref windowClass);
        if (atom == 0)
        {
            int error = Marshal.GetLastWin32Error();
            if (error != 1410) // ERROR_CLASS_ALREADY_EXISTS
            {
                throw new InvalidOperationException("Could not register the overlay window class: " + error);
            }
        }

        long exStyle = NativeMethods.WS_EX_LAYERED
            | NativeMethods.WS_EX_TOOLWINDOW
            | NativeMethods.WS_EX_NOACTIVATE
            | NativeMethods.WS_EX_TRANSPARENT
            | NativeMethods.WS_EX_TOPMOST;
        _hwnd = NativeMethods.CreateWindowExW(
            unchecked((uint)exStyle),
            WindowClassName,
            "FUtter Overlay",
            NativeMethods.WS_POPUP,
            0, 0, 1, 1,
            IntPtr.Zero,
            IntPtr.Zero,
            instance,
            IntPtr.Zero);
        if (_hwnd == IntPtr.Zero)
        {
            throw new InvalidOperationException("Could not create the overlay window: " + Marshal.GetLastWin32Error());
        }
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);

        _frameThread = new Thread(FrameLoop)
        {
            IsBackground = true,
            Name = "FUtter overlay frames"
        };
        _frameThread.Start();

        _model.StateChanged += OnModelChanged;
    }

    private static void OverlayMark(string message)
    {
        if (!Environment.GetCommandLineArgs().Contains("--ui-selftest", StringComparer.OrdinalIgnoreCase)) return;
        try
        {
            File.AppendAllText(Path.Combine(Path.GetTempPath(), "futter-selftest.log"), message + "\n");
        }
        catch
        {
        }
    }

    private IntPtr WndProc(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam)
    {
        switch (msg)
        {
            case 0x0084: // WM_NCHITTEST
                return (IntPtr)(-1); // HTTRANSPARENT
            case 0x0021: // WM_MOUSEACTIVATE
                return (IntPtr)3; // MA_NOACTIVATE
            case 0x02E0: // WM_DPICHANGED
            case 0x007E: // WM_DISPLAYCHANGE
                _positionDirty = true;
                if (_windowShown) EnsureFrames();
                break;
        }
        return NativeMethods.DefWindowProcW(hWnd, msg, wParam, lParam);
    }

    private void OnModelChanged()
    {
        if (_disposed) return;
        try
        {
            SyncModel();
        }
        catch (Exception ex)
        {
            OverlayMark("overlay:model-error: " + ex);
            if (_windowShown && !_hiding)
            {
                _hiding = true;
                _renderer.BeginHide();
                EnsureFrames();
            }
        }
    }

    private void SyncModel()
    {
        double now = OverlayMotion.Now();
        bool hasContent = _model.OverlayMode != OverlayMode.Hidden
            || !string.IsNullOrEmpty(_model.OverlayNotice);

        if (!hasContent)
        {
            if (_windowShown && !_hiding)
            {
                _hiding = true;
                _renderer.BeginHide();
                EnsureFrames();
            }
            return;
        }

        if (!_windowShown)
        {
            ShowOverlay(now);
            return;
        }
        if (_hiding || !_renderer.IsShowing)
        {
            _hiding = false;
            _renderer.BeginShow();
        }
        ApplyModelState(now);
        EnsureFrames();
    }

    private void ApplyModelState(double now)
    {
        _renderer.UpdateState(
            _model.OverlayMode,
            _model.OverlayMode == OverlayMode.Listening ? _model.JoinedLiveText : "",
            _model.OverlayMode == OverlayMode.Hidden ? _model.OverlayNotice : null,
            _model.IsRtl,
            now);
    }

    private void ShowOverlay(double now)
    {
        EnsureGeometry();
        CaptureBackdrop(now);
        _renderer.BeginShow();
        ApplyModelState(now);
        _lastFrameTime = now;
        PresentFrame(_renderer.Render(now, 0, advance: false));

        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_SHOWNOACTIVATE);
        NativeMethods.SetWindowPos(
            _hwnd,
            NativeMethods.HWND_TOPMOST,
            0, 0, 0, 0,
            NativeMethods.SWP_NOMOVE | NativeMethods.SWP_NOSIZE | NativeMethods.SWP_NOACTIVATE);
        _windowShown = true;
        _hiding = false;
        EnsureFrames();
    }

    private bool EnsureGeometry()
    {
        IntPtr target = _model.TargetWindow;
        IntPtr anchor = target != IntPtr.Zero ? target : NativeMethods.GetForegroundWindow();
        IntPtr monitor = NativeMethods.MonitorFromWindow(
            anchor != IntPtr.Zero ? anchor : _hwnd,
            NativeMethods.MONITOR_DEFAULTTONEAREST);
        var info = new NativeMethods.MONITORINFO
        {
            cbSize = Marshal.SizeOf<NativeMethods.MONITORINFO>()
        };
        if (!NativeMethods.GetMonitorInfoW(monitor, ref info)) return false;

        uint dpi = target != IntPtr.Zero
            ? NativeMethods.GetDpiForWindow(target)
            : (anchor != IntPtr.Zero ? NativeMethods.GetDpiForWindow(anchor) : 0);
        if (dpi == 0) dpi = 96;
        double scale = dpi / 96.0;
        double workWidthPx = info.rcWork.Right - info.rcWork.Left;
        double workHeightPx = info.rcWork.Bottom - info.rcWork.Top;
        if (workWidthPx <= 0 || workHeightPx <= 0) return false;
        double workWidthLogical = workWidthPx / scale;
        double workHeightLogical = workHeightPx / scale;
        double surfaceLogicalW = Math.Max(
            OverlayMetrics.BaseHeight,
            Math.Min(OverlayMetrics.MaxWidth, workWidthLogical));
        double surfaceLogicalH = Math.Max(
            OverlayMetrics.BaseHeight,
            Math.Min(OverlayMetrics.MaxHeight, workHeightLogical - OverlayMetrics.BottomGap - 4));
        int widthPx = Math.Max(1, (int)Math.Ceiling(surfaceLogicalW * scale));
        int heightPx = Math.Max(1, (int)Math.Ceiling(surfaceLogicalH * scale));
        double exactSurfaceW = widthPx / scale;
        double exactSurfaceH = heightPx / scale;
        int left = info.rcWork.Left + (int)Math.Round((workWidthPx - widthPx) / 2.0);
        int top = info.rcWork.Bottom - heightPx - (int)Math.Round(OverlayMetrics.BottomGap * scale);

        bool changed = !_surfaceReady
            || widthPx != _surfaceWidthPx
            || heightPx != _surfaceHeightPx
            || Math.Abs(scale - _scale) > 1e-6
            || left != _surfaceLeft
            || top != _surfaceTop;
        if (!changed) return false;

        if (!_surface.Resize(widthPx, heightPx)) throw new InvalidOperationException("Could not create the layered surface.");
        if (!_capture.Resize(widthPx, heightPx)) throw new InvalidOperationException("Could not create the backdrop capture surface.");
        _renderer.SetSurface(exactSurfaceW, exactSurfaceH, scale, workWidthLogical, workHeightLogical, widthPx, heightPx);

        _surfaceWidthPx = widthPx;
        _surfaceHeightPx = heightPx;
        _scale = scale;
        _surfaceLeft = left;
        _surfaceTop = top;
        _surfaceReady = true;
        NativeMethods.SetWindowPos(
            _hwnd,
            NativeMethods.HWND_TOPMOST,
            left, top, widthPx, heightPx,
            NativeMethods.SWP_NOACTIVATE);
        return true;
    }

    private void CaptureBackdrop(double now)
    {
        if (!_surfaceReady) return;
        byte[]? pixels = _capture.Capture(_surfaceLeft, _surfaceTop);
        if (pixels is null)
        {
            _renderer.SetBackdrop(null, 0, 0);
        }
        else
        {
            _renderer.SetBackdrop(pixels, _surfaceWidthPx, _surfaceHeightPx);
        }
        _lastCaptureTime = now;
    }

    private void PresentFrame(OverlayFrame frame)
    {
        if (frame.Pixels.Length == 0 || !_surfaceReady) return;
        _surface.Present(_hwnd, _surfaceLeft, _surfaceTop, frame.Pixels);
    }

    private void EnsureFrames()
    {
        if (_disposed) return;
        _frameWanted = true;
        _frameSignal.Set();
    }

    private void FrameLoop()
    {
        while (!_disposed)
        {
            if (!_frameWanted)
            {
                _frameSignal.WaitOne(200);
                continue;
            }
            int hr = NativeMethods.DwmFlush();
            if (hr != 0) Thread.Sleep(16);
            if (_disposed || !_frameWanted) continue;
            if (Interlocked.CompareExchange(ref _framePending, 1, 0) != 0) continue;
            if (!_dispatcher.TryEnqueue(DispatcherQueuePriority.High, OnFrame))
            {
                Interlocked.Exchange(ref _framePending, 0);
                continue;
            }
            _frameDone.WaitOne(120);
        }
    }

    private void OnFrame()
    {
        try
        {
            if (_disposed || !_windowShown) return;
            double now = OverlayMotion.Now();
            double dt = Math.Clamp(now - _lastFrameTime, 0.001, 0.05);
            _lastFrameTime = now;

            if (_positionDirty)
            {
                _positionDirty = false;
                try
                {
                    if (EnsureGeometry()) CaptureBackdrop(now);
                    ApplyModelState(now);
                }
                catch (Exception ex)
                {
                    OverlayMark("overlay:geometry-error: " + ex);
                }
            }

            if (!_hiding && now - _lastCaptureTime >= BackdropRefreshSeconds)
            {
                CaptureBackdrop(now);
            }

            _renderer.SetAudioLevel(_model.OverlayMode == OverlayMode.Listening ? _model.AudioLevel : 0);
            OverlayFrame frame = _renderer.Render(now, dt, advance: true);
            if (frame.HideComplete)
            {
                CompleteHide();
            }
            else
            {
                PresentFrame(frame);
            }
        }
        catch (Exception ex)
        {
            OverlayMark("overlay:frame-error: " + ex);
        }
        finally
        {
            Interlocked.Exchange(ref _framePending, 0);
            try
            {
                _frameDone.Set();
            }
            catch (ObjectDisposedException)
            {
            }
        }
    }

    private void CompleteHide()
    {
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);
        _windowShown = false;
        _hiding = false;
        _renderer.ResetForHidden();
        _frameWanted = false;
    }

    public void RunSelfTest()
    {
        double now = OverlayMotion.Now();
        const double scale = 1.25;
        int widthPx = (int)Math.Ceiling(OverlayMetrics.MaxWidth * scale);
        int heightPx = (int)Math.Ceiling(OverlayMetrics.MaxHeight * scale);
        _renderer.SetFonts(Ui.UiFont.Source, Ui.UiTextFont.Source, Ui.PersianFontFamilyName);
        try
        {
            var families = Microsoft.Graphics.Canvas.Text.CanvasTextFormat.GetSystemFontFamilies();
            bool hasYekan = families.Any(f => f.Contains("Yekan", StringComparison.OrdinalIgnoreCase));
            OverlayMark($"overlay:fontfamilies:yekan={hasYekan}:count={families.Count()}");
        }
        catch (Exception ex)
        {
            OverlayMark("overlay:fontfamilies-error: " + ex.GetType().Name + ": " + ex.Message);
        }
        _renderer.SetSurface(widthPx / scale, heightPx / scale, scale, 1920, 1080, widthPx, heightPx);
        _renderer.SetBackdrop(null, 0, 0);

        RenderSelfTestFrame("listening-idle", OverlayMode.Listening, "", null, false, now, true);
        RenderSelfTestFrame("processing", OverlayMode.Processing, "", null, false, now, true);
        RenderSelfTestFrame("copied", OverlayMode.Copied, "", null, false, now, false);
        RenderSelfTestFrame(
            "multiline",
            OverlayMode.Listening,
            "This is a longer live transcript that wraps across several lines so the renderer exercises the multi-line layout.",
            null,
            false,
            now,
            false);
        RenderSelfTestFrame(
            "rtl",
            OverlayMode.Listening,
            "سلام این یک متن آزمایشی فارسی است که باید در چند خط نمایش داده شود",
            null,
            true,
            now,
            false);
        RenderSelfTestFrame("notice", OverlayMode.Hidden, "", "No speech detected", false, now, false);
        OverlayMark("overlay:rtlfont:" + _renderer.RtlFontSelection);
        OverlayMark("overlay:rtlfont-attempts:" + _renderer.RtlFontAttempts);
        _renderer.ResetForHidden();
        OverlayMark("overlay:selftest:ok");
    }

    private void RenderSelfTestFrame(
        string label,
        OverlayMode mode,
        string text,
        string? notice,
        bool rtl,
        double now,
        bool requireCenterInk)
    {
        try
        {
            OverlayMark($"overlay:selftest:{label}:begin");
            RenderSelfTestFrameCore(label, mode, text, notice, rtl, now, requireCenterInk);
        }
        catch (Exception ex)
        {
            OverlayMark($"overlay:selftest:{label}:error: {ex}");
            throw;
        }
    }

    private void RenderSelfTestFrameCore(
        string label,
        OverlayMode mode,
        string text,
        string? notice,
        bool rtl,
        double now,
        bool requireCenterInk)
    {
        _renderer.BeginShow();
        _renderer.UpdateState(mode, text, notice, rtl, now);
        _renderer.SettleForSelfTest();
        OverlayFrame frame = _renderer.Render(now + 0.5, 0.016, advance: false);
        if (frame.Width <= 0 || frame.Height <= 0 || frame.Pixels.Length != frame.Width * frame.Height * 4)
        {
            throw new InvalidOperationException("Overlay self-test rendered an invalid frame for " + label);
        }
        int nonTransparent = 0;
        for (int i = 3; i < frame.Pixels.Length; i += 4)
        {
            if (frame.Pixels[i] > 0) nonTransparent++;
        }
        int centerInk = 0;
        if (requireCenterInk)
        {
            const double scale = 1.25;
            int centerX = (int)Math.Round(frame.Width / 2.0);
            int centerY = (int)Math.Round(frame.Height - OverlayMetrics.BaseHeight * scale / 2.0);
            int radius = (int)Math.Round(OverlayMetrics.BaseHeight * scale * 0.35);
            for (int y = Math.Max(0, centerY - radius); y < Math.Min(frame.Height, centerY + radius); y++)
            {
                for (int x = Math.Max(0, centerX - radius); x < Math.Min(frame.Width, centerX + radius); x++)
                {
                    int offset = (y * frame.Width + x) * 4;
                    byte b = frame.Pixels[offset];
                    byte g = frame.Pixels[offset + 1];
                    byte r = frame.Pixels[offset + 2];
                    byte a = frame.Pixels[offset + 3];
                    if (a > 200 && r < 90 && g < 90 && b < 90) centerInk++;
                }
            }
        }
        if (nonTransparent == 0 || (requireCenterInk && centerInk == 0))
        {
            throw new InvalidOperationException(
                $"Overlay self-test frame '{label}' was blank (transparent={nonTransparent}, centerInk={centerInk}).");
        }
        OverlayMark($"overlay:selftest:{label}:{nonTransparent}:{centerInk}");
    }

    public void Dispose()
    {
        if (_disposed) return;
        _disposed = true;
        _frameWanted = false;
        _model.StateChanged -= OnModelChanged;
        _frameSignal.Set();
        try
        {
            _frameThread?.Join(500);
        }
        catch
        {
        }
        if (_hwnd != IntPtr.Zero)
        {
            NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);
            NativeMethods.DestroyWindow(_hwnd);
        }
        _surface.Dispose();
        _capture.Dispose();
        _renderer.Dispose();
        _frameSignal.Dispose();
        _frameDone.Dispose();
    }
}
