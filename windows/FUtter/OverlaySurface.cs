using System.Runtime.InteropServices;

namespace FUtter;

/// Offscreen 32-bit premultiplied surface pushed to a WS_EX_LAYERED window with
/// UpdateLayeredWindow. Unlike SetWindowRgn this keeps antialiased alpha edges.
internal sealed class LayeredSurface : IDisposable
{
    private IntPtr _memDc;
    private IntPtr _dib;
    private IntPtr _oldBitmap;
    private IntPtr _bits;

    public int Width { get; private set; }
    public int Height { get; private set; }
    public bool IsReady => _memDc != IntPtr.Zero && _bits != IntPtr.Zero;

    public bool Resize(int width, int height)
    {
        if (width <= 0 || height <= 0) return false;
        if (IsReady && Width == width && Height == height) return true;
        DisposeBuffers();

        IntPtr screenDc = NativeMethods.GetDC(IntPtr.Zero);
        if (screenDc == IntPtr.Zero) return false;
        try
        {
            _memDc = NativeMethods.CreateCompatibleDC(screenDc);
        }
        finally
        {
            NativeMethods.ReleaseDC(IntPtr.Zero, screenDc);
        }
        if (_memDc == IntPtr.Zero) return false;

        var info = new NativeMethods.BITMAPINFO();
        info.bmiHeader.biSize = Marshal.SizeOf<NativeMethods.BITMAPINFOHEADER>();
        info.bmiHeader.biWidth = width;
        info.bmiHeader.biHeight = -height;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = 0; // BI_RGB
        _dib = NativeMethods.CreateDIBSection(
            _memDc, ref info, NativeMethods.DIB_RGB_COLORS, out _bits, IntPtr.Zero, 0);
        if (_dib == IntPtr.Zero || _bits == IntPtr.Zero)
        {
            DisposeBuffers();
            return false;
        }
        _oldBitmap = NativeMethods.SelectObject(_memDc, _dib);
        Width = width;
        Height = height;
        return true;
    }

    public bool Present(IntPtr hwnd, int x, int y, byte[] pixels)
    {
        if (!IsReady || pixels.Length < Width * Height * 4) return false;
        Marshal.Copy(pixels, 0, _bits, Width * Height * 4);
        IntPtr screenDc = NativeMethods.GetDC(IntPtr.Zero);
        if (screenDc == IntPtr.Zero) return false;
        try
        {
            var destination = new NativeMethods.POINT { X = x, Y = y };
            var source = new NativeMethods.POINT { X = 0, Y = 0 };
            var size = new NativeMethods.SIZE { cx = Width, cy = Height };
            var blend = new NativeMethods.BLENDFUNCTION
            {
                BlendOp = NativeMethods.AC_SRC_OVER,
                BlendFlags = 0,
                SourceConstantAlpha = 255,
                AlphaFormat = NativeMethods.AC_SRC_ALPHA
            };
            return NativeMethods.UpdateLayeredWindow(
                hwnd,
                screenDc,
                ref destination,
                ref size,
                _memDc,
                ref source,
                0,
                ref blend,
                NativeMethods.ULW_ALPHA);
        }
        finally
        {
            NativeMethods.ReleaseDC(IntPtr.Zero, screenDc);
        }
    }

    private void DisposeBuffers()
    {
        if (_memDc != IntPtr.Zero)
        {
            if (_oldBitmap != IntPtr.Zero)
            {
                NativeMethods.SelectObject(_memDc, _oldBitmap);
                _oldBitmap = IntPtr.Zero;
            }
            if (_dib != IntPtr.Zero)
            {
                NativeMethods.DeleteObject(_dib);
                _dib = IntPtr.Zero;
            }
            NativeMethods.DeleteDC(_memDc);
            _memDc = IntPtr.Zero;
        }
        _bits = IntPtr.Zero;
        Width = 0;
        Height = 0;
    }

    public void Dispose() => DisposeBuffers();
}

/// Captures the screen behind the fixed overlay footprint without CAPTUREBLT so
/// the layered overlay itself is left out of the blurred backdrop.
internal sealed class BackdropCapture : IDisposable
{
    private IntPtr _memDc;
    private IntPtr _dib;
    private IntPtr _oldBitmap;
    private IntPtr _bits;
    private byte[] _buffer = Array.Empty<byte>();

    public int Width { get; private set; }
    public int Height { get; private set; }
    private bool IsReady => _memDc != IntPtr.Zero && _bits != IntPtr.Zero;

    public bool Resize(int width, int height)
    {
        if (width <= 0 || height <= 0) return false;
        if (IsReady && Width == width && Height == height) return true;
        DisposeBuffers();

        IntPtr screenDc = NativeMethods.GetDC(IntPtr.Zero);
        if (screenDc == IntPtr.Zero) return false;
        try
        {
            _memDc = NativeMethods.CreateCompatibleDC(screenDc);
        }
        finally
        {
            NativeMethods.ReleaseDC(IntPtr.Zero, screenDc);
        }
        if (_memDc == IntPtr.Zero) return false;

        var info = new NativeMethods.BITMAPINFO();
        info.bmiHeader.biSize = Marshal.SizeOf<NativeMethods.BITMAPINFOHEADER>();
        info.bmiHeader.biWidth = width;
        info.bmiHeader.biHeight = -height;
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = 0; // BI_RGB
        _dib = NativeMethods.CreateDIBSection(
            _memDc, ref info, NativeMethods.DIB_RGB_COLORS, out _bits, IntPtr.Zero, 0);
        if (_dib == IntPtr.Zero || _bits == IntPtr.Zero)
        {
            DisposeBuffers();
            return false;
        }
        _oldBitmap = NativeMethods.SelectObject(_memDc, _dib);
        Width = width;
        Height = height;
        _buffer = new byte[width * height * 4];
        return true;
    }

    public byte[]? Capture(int screenX, int screenY)
    {
        if (!IsReady) return null;
        IntPtr screenDc = NativeMethods.GetDC(IntPtr.Zero);
        if (screenDc == IntPtr.Zero) return null;
        try
        {
            if (!NativeMethods.BitBlt(
                _memDc, 0, 0, Width, Height, screenDc, screenX, screenY, NativeMethods.SRCCOPY))
            {
                return null;
            }
        }
        finally
        {
            NativeMethods.ReleaseDC(IntPtr.Zero, screenDc);
        }
        Marshal.Copy(_bits, _buffer, 0, _buffer.Length);
        for (int i = 3; i < _buffer.Length; i += 4) _buffer[i] = 255;
        return _buffer;
    }

    private void DisposeBuffers()
    {
        if (_memDc != IntPtr.Zero)
        {
            if (_oldBitmap != IntPtr.Zero)
            {
                NativeMethods.SelectObject(_memDc, _oldBitmap);
                _oldBitmap = IntPtr.Zero;
            }
            if (_dib != IntPtr.Zero)
            {
                NativeMethods.DeleteObject(_dib);
                _dib = IntPtr.Zero;
            }
            NativeMethods.DeleteDC(_memDc);
            _memDc = IntPtr.Zero;
        }
        _bits = IntPtr.Zero;
        Width = 0;
        Height = 0;
        _buffer = Array.Empty<byte>();
    }

    public void Dispose() => DisposeBuffers();
}
