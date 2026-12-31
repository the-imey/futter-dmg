using System.Globalization;
using System.Numerics;
using Microsoft.Graphics.Canvas;
using Microsoft.Graphics.Canvas.Effects;
using Microsoft.Graphics.Canvas.Geometry;
using Microsoft.Graphics.Canvas.Text;
using Windows.Graphics.DirectX;
using Windows.Storage.Streams;
using Windows.UI;

namespace FUtter;

internal readonly record struct OverlayFrame(byte[] Pixels, int Width, int Height, bool HideComplete);

/// Draws the whole floating overlay as one antialiased capsule into a
/// premultiplied BGRA surface. Nothing here uses window regions or XAML.
internal sealed class OverlayRenderer : IDisposable
{
    private const int InkAlpha = 235;
    private const int NoticeInkAlpha = 150;
    private const int CapsuleFillAlpha = 168;
    private const int CapsuleStrokeAlpha = 40;
    private const double CornerRadiusLogical = 18.0;
    private const float BackdropBlurLogical = 12f;

    private static readonly Color InkColor = Color.FromArgb(InkAlpha, 0, 0, 0);
    private static readonly Color SuccessColor = Color.FromArgb(255, 102, 156, 125);
    private static readonly Color WhiteColor = Color.FromArgb(CapsuleFillAlpha, 255, 255, 255);
    private static readonly Color StrokeColor = Color.FromArgb(CapsuleStrokeAlpha, 0, 0, 0);

    private CanvasDevice? _device;
    private bool _ownsDevice;
    private CanvasRenderTarget? _target;
    private CanvasBitmap? _backdrop;
    private IBuffer? _pixelBuffer;
    private byte[] _pixels = Array.Empty<byte>();

    private string _displayFont = "Segoe UI Variable Display";
    private string _textFont = "Segoe UI Variable Text";
    private string _persianFamily = "Segoe UI";
    private string _rtlFontSelection = "";
    private readonly List<string> _rtlFontAttempts = new();

    public string RtlFontSelection => _rtlFontSelection;
    public string RtlFontAttempts => string.Join(" | ", _rtlFontAttempts);

    private int _widthPx;
    private int _heightPx;
    private double _surfaceW;
    private double _surfaceH;
    private double _scale = 1.0;
    private double _workW = 1920;
    private double _workH = 1080;
    private double _effectiveMaxW = OverlayMetrics.MaxWidth;
    private double _effectiveMaxH = OverlayMetrics.MaxHeight;
    private bool _surfaceReady;

    private OverlayMode _mode = OverlayMode.Hidden;
    private bool _isRtl;
    private string _notice = "";
    private double _audioLevel;
    private double _showT;
    private bool _showUp;
    private bool _hideRequested;
    private double _currentW = OverlayMetrics.BaseHeight;
    private double _currentH = OverlayMetrics.BaseHeight;
    private double _velW;
    private double _velH;
    private double _targetW = OverlayMetrics.BaseHeight;
    private double _targetH = OverlayMetrics.BaseHeight;
    private double _noticeBornAt;

    private readonly List<WordToken> _words = new();
    private WordArrangement _arrangement = WordArrangement.Empty;
    private double _lineHeightLogical = 16;
    private bool _layoutDirty;

    private readonly Dictionary<string, WordEntry> _wordCache = new(StringComparer.Ordinal);
    private readonly Dictionary<string, CanvasGeometry> _iconCache = new(StringComparer.Ordinal);
    private CanvasTextFormat? _wordFormat;
    private CanvasTextFormat? _noticeNoWrapFormat;
    private CanvasTextFormat? _noticeWrapFormat;
    private CanvasTextLayout? _noticeLayout;
    private bool _noticeWrapped;
    private double _noticeWidthLogical;
    private double _noticeHeightLogical;
    private double _noticeOffsetXLogical;

    private sealed record WordEntry(
        CanvasTextLayout Layout,
        double Width,
        double LineHeight,
        double OffsetX,
        double OffsetY);

    public bool IsShowing => _showUp;

    public void SetFonts(string displayFont, string textFont, string persianFamily)
    {
        _displayFont = string.IsNullOrWhiteSpace(displayFont) ? "Segoe UI Variable Display" : displayFont;
        _textFont = string.IsNullOrWhiteSpace(textFont) ? "Segoe UI Variable Text" : textFont;
        _persianFamily = string.IsNullOrWhiteSpace(persianFamily) ? "Segoe UI" : persianFamily;
        DisposeTextResources();
        _layoutDirty = true;
    }

    public void SetSurface(
        double surfaceWidth,
        double surfaceHeight,
        double scale,
        double workWidth,
        double workHeight,
        int pixelWidth,
        int pixelHeight)
    {
        if (pixelWidth <= 0 || pixelHeight <= 0 || scale <= 0)
        {
            throw new ArgumentOutOfRangeException(nameof(pixelWidth), "Surface dimensions must be positive.");
        }
        bool same = _surfaceReady
            && _widthPx == pixelWidth
            && _heightPx == pixelHeight
            && Math.Abs(_scale - scale) < 1e-9
            && Math.Abs(_workW - workWidth) < 1e-6
            && Math.Abs(_workH - workHeight) < 1e-6;
        if (same) return;

        _surfaceW = surfaceWidth;
        _surfaceH = surfaceHeight;
        _scale = scale;
        _workW = workWidth;
        _workH = workHeight;
        _widthPx = pixelWidth;
        _heightPx = pixelHeight;
        _effectiveMaxW = Math.Min(
            surfaceWidth,
            Math.Max(OverlayMetrics.BaseHeight, OverlayMetrics.ClampWidth(OverlayMetrics.MaxWidth, workWidth)));
        _effectiveMaxH = Math.Min(
            surfaceHeight,
            Math.Max(OverlayMetrics.BaseHeight, OverlayMetrics.ClampHeight(OverlayMetrics.MaxHeight, workHeight)));
        _surfaceReady = true;

        DisposeTextResources();
        DisposeIcons();
        DisposeBackdrop();
        _target?.Dispose();
        _target = null;
        _pixelBuffer = null;
        _pixels = new byte[pixelWidth * pixelHeight * 4];

        if (!EnsureDevice()) throw new InvalidOperationException("Win2D device is unavailable.");
        _target = new CanvasRenderTarget(_device!, pixelWidth, pixelHeight, 96f);

        _currentW = Math.Clamp(_currentW, OverlayMetrics.BaseHeight, _effectiveMaxW);
        _currentH = Math.Clamp(_currentH, OverlayMetrics.BaseHeight, _effectiveMaxH);
        _targetW = Math.Clamp(_targetW, OverlayMetrics.BaseHeight, _effectiveMaxW);
        _targetH = Math.Clamp(_targetH, OverlayMetrics.BaseHeight, _effectiveMaxH);
        _layoutDirty = true;
    }

    public void SetBackdrop(byte[]? pixels, int width, int height)
    {
        DisposeBackdrop();
        if (pixels is null || _device is null || width <= 0 || height <= 0 || pixels.Length < width * height * 4) return;
        try
        {
            _backdrop = CanvasBitmap.CreateFromBytes(
                _device,
                pixels,
                width,
                height,
                DirectXPixelFormat.B8G8R8A8UIntNormalized,
                96f,
                CanvasAlphaMode.Premultiplied);
        }
        catch
        {
            _backdrop = null;
        }
    }

    public void SetAudioLevel(double level)
    {
        _audioLevel = OverlayMotion.Clamp01(level);
    }

    public void BeginShow()
    {
        _showUp = true;
        _hideRequested = false;
    }

    public void BeginHide()
    {
        _showUp = false;
        _hideRequested = true;
    }

    public void ResetForHidden()
    {
        _showT = 0;
        _showUp = false;
        _hideRequested = false;
        _currentW = OverlayMetrics.BaseHeight;
        _currentH = OverlayMetrics.BaseHeight;
        _velW = 0;
        _velH = 0;
        _targetW = OverlayMetrics.BaseHeight;
        _targetH = OverlayMetrics.BaseHeight;
        _words.Clear();
        _arrangement = WordArrangement.Empty;
        _mode = OverlayMode.Hidden;
        _notice = "";
        DisposeNoticeLayout();
        _layoutDirty = false;
    }

    public void UpdateState(OverlayMode mode, string? liveText, string? notice, bool rtl, double now)
    {
        bool modeChanged = _mode != mode;
        bool rtlChanged = _isRtl != rtl;
        if (rtlChanged)
        {
            DisposeTextResources();
            _layoutDirty = true;
        }
        _mode = mode;
        _isRtl = rtl;
        if (modeChanged) _layoutDirty = true;

        if (mode == OverlayMode.Listening)
        {
            if (_notice.Length > 0)
            {
                _notice = "";
                DisposeNoticeLayout();
                _layoutDirty = true;
            }
            var incoming = SplitWords(liveText);
            if (!WordsEqual(_words, incoming))
            {
                var reconciled = OverlayMotion.ReconcileWords(_words, incoming, now);
                _words.Clear();
                _words.AddRange(reconciled);
                _layoutDirty = true;
            }
        }
        else
        {
            if (_words.Count > 0)
            {
                _words.Clear();
                _layoutDirty = true;
            }
            string nextNotice = mode == OverlayMode.Hidden ? (notice ?? "").Trim() : "";
            if (!string.Equals(_notice, nextNotice, StringComparison.Ordinal))
            {
                _notice = nextNotice;
                _noticeBornAt = now;
                DisposeNoticeLayout();
                _layoutDirty = true;
            }
        }

        if (_layoutDirty) RebuildLayout();
    }

    public void SettleForSelfTest()
    {
        _showT = 1;
        _showUp = true;
        _hideRequested = false;
        _currentW = _targetW;
        _currentH = _targetH;
        _velW = 0;
        _velH = 0;
    }

    public OverlayFrame Render(double now, double dt, bool advance)
    {
        if (!_surfaceReady || _target is null)
        {
            return new OverlayFrame(Array.Empty<byte>(), _widthPx, _heightPx, false);
        }
        if (_layoutDirty) RebuildLayout();

        if (advance)
        {
            if (_showUp) _showT = Math.Min(1.0, _showT + dt / OverlayMotion.ShowDuration);
            else _showT = Math.Max(0.0, _showT - dt / OverlayMotion.HideDuration);

            var width = OverlayMotion.SpringStep(_currentW, _velW, _targetW, dt);
            var height = OverlayMotion.SpringStep(_currentH, _velH, _targetH, dt);
            _currentW = Math.Clamp(width.Position, OverlayMetrics.BaseHeight, Math.Max(OverlayMetrics.BaseHeight, _effectiveMaxW));
            _currentH = Math.Clamp(height.Position, OverlayMetrics.BaseHeight, Math.Max(OverlayMetrics.BaseHeight, _effectiveMaxH));
            _velW = width.Velocity;
            _velH = height.Velocity;
        }

        using (var drawing = _target.CreateDrawingSession())
        {
            drawing.Clear(Color.FromArgb(0, 0, 0, 0));
            if (_showT > 0.0005) DrawScene(drawing, now);
        }

        byte[] pixels = ReadPixels();
        bool hideComplete = _hideRequested && !_showUp && _showT <= 0.0005;
        if (hideComplete) _hideRequested = false;
        return new OverlayFrame(pixels, _widthPx, _heightPx, hideComplete);
    }

    private bool EnsureDevice()
    {
        if (_device is not null) return true;
        try
        {
            _device = CanvasDevice.GetSharedDevice();
            _ownsDevice = false;
            return true;
        }
        catch
        {
            try
            {
                _device = new CanvasDevice(true);
                _ownsDevice = true;
                return true;
            }
            catch
            {
                _device = null;
                return false;
            }
        }
    }

    private byte[] ReadPixels()
    {
        if (_target is null) return Array.Empty<byte>();
        int size = _widthPx * _heightPx * 4;
        if (_pixels.Length != size) _pixels = new byte[size];
        try
        {
            if (_pixelBuffer is null || _pixelBuffer.Capacity < size)
            {
                _pixelBuffer = new Windows.Storage.Streams.Buffer((uint)size) { Length = (uint)size };
            }
            _target.GetPixelBytes(_pixelBuffer);
            using var reader = DataReader.FromBuffer(_pixelBuffer);
            reader.ReadBytes(_pixels);
            return _pixels;
        }
        catch
        {
            _pixelBuffer = null;
            return _target.GetPixelBytes();
        }
    }

    private void RebuildLayout()
    {
        _layoutDirty = false;
        _arrangement = WordArrangement.Empty;
        if (!_surfaceReady || _device is null)
        {
            _targetW = OverlayMetrics.BaseHeight;
            _targetH = OverlayMetrics.BaseHeight;
            return;
        }

        if (_mode == OverlayMode.Listening)
        {
            DisposeNoticeLayout();
            if (_words.Count == 0)
            {
                _targetW = OverlayMetrics.BaseHeight;
                _targetH = OverlayMetrics.BaseHeight;
                return;
            }

            var widths = new double[_words.Count];
            double lineHeight = 0;
            for (int i = 0; i < _words.Count; i++)
            {
                var entry = GetWordEntry(_words[i].Text);
                widths[i] = entry.Width;
                lineHeight = Math.Max(lineHeight, entry.LineHeight);
            }
            double fontSize = OverlayMetrics.FontSize * (_isRtl ? 1.3 : 1.0);
            if (lineHeight <= 0) lineHeight = fontSize * 1.45;
            _lineHeightLogical = lineHeight;

            double nonText = OverlayMetrics.HorizontalPadding
                + OverlayMetrics.SmallWaveSize
                + OverlayMetrics.ContentSpacing;
            double maxTextWidth = Math.Max(1.0, _effectiveMaxW - nonText);
            double maxContentHeight = Math.Max(lineHeight, _effectiveMaxH - OverlayMetrics.VerticalPadding);
            double spaceWidth = fontSize * 0.28;
            _arrangement = OverlayMotion.ArrangeWords(
                _words,
                widths,
                spaceWidth,
                maxTextWidth,
                lineHeight,
                OverlayMetrics.RowSpacing,
                maxContentHeight);

            if (_arrangement.Words.Count == 0)
            {
                _targetW = OverlayMetrics.BaseHeight;
                _targetH = OverlayMetrics.BaseHeight;
                return;
            }
            if (_arrangement.SingleLine)
            {
                _targetW = Math.Min(
                    _effectiveMaxW,
                    Math.Max(OverlayMetrics.BaseHeight, _arrangement.Width + nonText));
                _targetH = OverlayMetrics.BaseHeight;
            }
            else
            {
                _targetW = _effectiveMaxW;
                _targetH = Math.Min(
                    _effectiveMaxH,
                    Math.Max(OverlayMetrics.BaseHeight, _arrangement.Height + OverlayMetrics.VerticalPadding));
            }
            return;
        }

        if (_mode == OverlayMode.Hidden && !string.IsNullOrEmpty(_notice))
        {
            BuildNoticeLayout();
            return;
        }

        DisposeNoticeLayout();
        _targetW = OverlayMetrics.BaseHeight;
        _targetH = OverlayMetrics.BaseHeight;
    }

    private void BuildNoticeLayout()
    {
        DisposeNoticeLayout();
        if (_device is null || string.IsNullOrEmpty(_notice))
        {
            _targetW = OverlayMetrics.BaseHeight;
            _targetH = OverlayMetrics.BaseHeight;
            return;
        }

        var measureFormat = EnsureNoticeNoWrapFormat();
        var measure = new CanvasTextLayout(_device, _notice, measureFormat, 8192f, 1024f);
        float widthPx = (float)measure.LayoutBounds.Width;
        if (widthPx <= 0) widthPx = (float)measure.LayoutBoundsIncludingTrailingWhitespace.Width;
        if (widthPx <= 0) widthPx = (float)(OverlayMetrics.NoticeFontSize * _scale * Math.Max(1, _notice.Length) * 0.55);
        double naturalWidth = widthPx / _scale;
        double lineHeight = MeasureLineHeight(measure) / _scale;
        double maxTextWidth = Math.Max(1.0, _effectiveMaxW - OverlayMetrics.NoticeHorizontalPadding);

        if (naturalWidth <= maxTextWidth)
        {
            _noticeLayout = measure;
            _noticeWrapped = false;
            _noticeWidthLogical = naturalWidth;
            _noticeHeightLogical = lineHeight;
            _noticeOffsetXLogical = measure.LayoutBounds.X / _scale;
            _targetW = Math.Min(
                _effectiveMaxW,
                Math.Max(OverlayMetrics.BaseHeight, naturalWidth + OverlayMetrics.NoticeHorizontalPadding));
            _targetH = OverlayMetrics.BaseHeight;
            return;
        }

        measure.Dispose();
        var wrapFormat = EnsureNoticeWrapFormat();
        _noticeLayout = new CanvasTextLayout(
            _device,
            _notice,
            wrapFormat,
            (float)(maxTextWidth * _scale),
            8192f);
        _noticeWrapped = true;
        _noticeWidthLogical = maxTextWidth;
        _noticeHeightLogical = MeasureLineHeight(_noticeLayout) / _scale;
        _noticeOffsetXLogical = 0;
        _targetW = _effectiveMaxW;
        _targetH = Math.Min(
            _effectiveMaxH,
            Math.Max(OverlayMetrics.BaseHeight, _noticeHeightLogical + OverlayMetrics.VerticalPadding));
    }

    private CanvasTextFormat EnsureWordFormat()
    {
        if (_wordFormat is not null) return _wordFormat;
        if (!_isRtl)
        {
            _wordFormat = CreateWordFormat(_displayFont);
            return _wordFormat;
        }

        var candidates = new List<string>();
        try
        {
            var families = CanvasTextFormat.GetSystemFontFamilies();
            string? detected = families.FirstOrDefault(
                    f => string.Equals(f, _persianFamily, StringComparison.OrdinalIgnoreCase))
                ?? families.FirstOrDefault(f => f.Contains("Yekan", StringComparison.OrdinalIgnoreCase));
            if (!string.IsNullOrWhiteSpace(detected)) candidates.Add(detected);
        }
        catch
        {
            // Fall through to the font-file URI candidates below.
        }
        candidates.Add($"ms-appx:///Assets/Fonts/YekanBakhFaNum-VF.ttf#{_persianFamily}");
        candidates.Add($"Assets/Fonts/YekanBakhFaNum-VF.ttf#{_persianFamily}");
        candidates.Add(_persianFamily);
        candidates.Add("Segoe UI");
        Exception? lastError = null;
        _rtlFontAttempts.Clear();
        foreach (string candidate in candidates)
        {
            CanvasTextFormat? format = null;
            try
            {
                format = CreateWordFormat(candidate);
                using var probe = new CanvasTextLayout(_device!, "ا", format, 512f, 128f);
                _rtlFontSelection = candidate;
                _rtlFontAttempts.Add(candidate + "=ok");
                _wordFormat = format;
                return _wordFormat;
            }
            catch (Exception ex)
            {
                lastError = ex;
                _rtlFontAttempts.Add(candidate + "=" + ex.GetType().Name + ": " + ex.Message);
                format?.Dispose();
            }
        }
        throw new InvalidOperationException("Could not select a RTL font for the overlay.", lastError);
    }

    private CanvasTextFormat CreateWordFormat(string family)
    {
        double fontSize = OverlayMetrics.FontSize * (_isRtl ? 1.3 : 1.0) * _scale;
        return new CanvasTextFormat
        {
            FontFamily = family,
            FontSize = (float)Math.Max(1.0, fontSize),
            FontWeight = new Windows.UI.Text.FontWeight { Weight = _isRtl ? (ushort)500 : (ushort)600 },
            Direction = _isRtl
                ? CanvasTextDirection.RightToLeftThenTopToBottom
                : CanvasTextDirection.LeftToRightThenTopToBottom,
            WordWrapping = CanvasWordWrapping.NoWrap,
            HorizontalAlignment = CanvasHorizontalAlignment.Left
        };
    }

    private CanvasTextFormat EnsureNoticeNoWrapFormat()
    {
        if (_noticeNoWrapFormat is not null) return _noticeNoWrapFormat;
        _noticeNoWrapFormat = new CanvasTextFormat
        {
            FontFamily = _textFont,
            FontSize = (float)Math.Max(1.0, OverlayMetrics.NoticeFontSize * _scale),
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 500 },
            Direction = CanvasTextDirection.LeftToRightThenTopToBottom,
            WordWrapping = CanvasWordWrapping.NoWrap,
            HorizontalAlignment = CanvasHorizontalAlignment.Left
        };
        return _noticeNoWrapFormat;
    }

    private CanvasTextFormat EnsureNoticeWrapFormat()
    {
        if (_noticeWrapFormat is not null) return _noticeWrapFormat;
        _noticeWrapFormat = new CanvasTextFormat
        {
            FontFamily = _textFont,
            FontSize = (float)Math.Max(1.0, OverlayMetrics.NoticeFontSize * _scale),
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 500 },
            Direction = CanvasTextDirection.LeftToRightThenTopToBottom,
            WordWrapping = CanvasWordWrapping.Wrap,
            HorizontalAlignment = CanvasHorizontalAlignment.Center
        };
        return _noticeWrapFormat;
    }

    private WordEntry GetWordEntry(string text)
    {
        if (_wordCache.TryGetValue(text, out var cached)) return cached;
        if (_device is null) throw new InvalidOperationException("No Win2D device.");
        var format = EnsureWordFormat();
        var layout = new CanvasTextLayout(_device, text, format, 4096f, 512f);
        float widthPx = (float)layout.LayoutBounds.Width;
        if (widthPx <= 0) widthPx = (float)layout.LayoutBoundsIncludingTrailingWhitespace.Width;
        double fontSize = OverlayMetrics.FontSize * (_isRtl ? 1.3 : 1.0) * _scale;
        if (widthPx <= 0) widthPx = (float)(fontSize * Math.Max(1, text.Length) * 0.55);
        float linePx = MeasureLineHeight(layout);
        if (linePx <= 0) linePx = (float)(fontSize * 1.45);
        var entry = new WordEntry(
            layout,
            widthPx / _scale,
            linePx / _scale,
            layout.LayoutBounds.X / _scale,
            layout.LayoutBounds.Y / _scale);
        _wordCache[text] = entry;
        return entry;
    }

    private static float MeasureLineHeight(CanvasTextLayout layout)
    {
        var metrics = layout.LineMetrics;
        if (metrics is not null && metrics.Length > 0 && metrics[0].Height > 0)
        {
            float total = 0;
            foreach (var line in metrics) total += line.Height;
            return total;
        }
        return layout.LayoutBounds.Height > 0 ? (float)layout.LayoutBounds.Height : 0f;
    }

    private void DrawScene(CanvasDrawingSession drawing, double now)
    {
        double t = OverlayMotion.EaseOutCubic(OverlayMotion.Clamp01(_showT));
        if (t <= 0.001) return;

        double width = Math.Clamp(_currentW, OverlayMetrics.BaseHeight, Math.Max(OverlayMetrics.BaseHeight, _effectiveMaxW));
        double height = Math.Clamp(_currentH, OverlayMetrics.BaseHeight, Math.Max(OverlayMetrics.BaseHeight, _effectiveMaxH));
        double showScale = 0.82 + 0.18 * t;
        double baseX = (_surfaceW - width) / 2.0;
        double baseY = _surfaceH - height;
        double centerX = baseX + width / 2.0;
        double centerY = baseY + height / 2.0;
        double drawnWidth = width * showScale;
        double drawnHeight = height * showScale;
        double rectX = centerX - drawnWidth / 2.0;
        double rectY = centerY - drawnHeight / 2.0;

        double s = _scale;
        float px = (float)(rectX * s);
        float py = (float)(rectY * s);
        float pw = (float)(drawnWidth * s);
        float ph = (float)(drawnHeight * s);
        if (pw <= 1f || ph <= 1f) return;

        float radius = (float)(Math.Min(CornerRadiusLogical, Math.Min(drawnWidth, drawnHeight) / 2.0) * s);
        radius = Math.Min(radius, Math.Min(pw, ph) / 2f);
        float stroke = Math.Max(1f, (float)s);

        using var geometry = CanvasGeometry.CreateRoundedRectangle(_device!, px, py, pw, ph, radius, radius);
        using var outer = drawing.CreateLayer((float)t);

        if (_backdrop is not null)
        {
            using var backdropLayer = drawing.CreateLayer(1f, geometry);
            using var blur = new GaussianBlurEffect
            {
                Source = _backdrop,
                BlurAmount = BackdropBlurLogical * (float)s,
                BorderMode = EffectBorderMode.Hard
            };
            drawing.DrawImage(blur, new Vector2(0, 0));
        }

        drawing.FillGeometry(geometry, WhiteColor);

        using (var contentLayer = drawing.CreateLayer(1f, geometry))
        {
            DrawContent(drawing, now, rectX, rectY, drawnWidth, drawnHeight);
        }

        if (pw > stroke * 2f && ph > stroke * 2f)
        {
            float inset = stroke / 2f;
            float innerRadius = Math.Max(0f, radius - inset);
            using var strokeGeometry = CanvasGeometry.CreateRoundedRectangle(
                _device!, px + inset, py + inset, pw - stroke, ph - stroke, innerRadius, innerRadius);
            drawing.DrawGeometry(strokeGeometry, StrokeColor, stroke);
        }
    }

    private void DrawContent(CanvasDrawingSession drawing, double now, double x, double y, double width, double height)
    {
        double centerX = x + width / 2.0;
        double centerY = y + height / 2.0;

        switch (_mode)
        {
            case OverlayMode.Listening:
                if (_words.Count == 0 || _arrangement.Words.Count == 0)
                {
                    double pulse = 1.0 + 0.04 * _audioLevel;
                    DrawIconCentered(drawing, "audio-waveform", centerX, centerY, OverlayMetrics.LargeWaveSize, pulse, InkColor);
                }
                else
                {
                    DrawListeningText(drawing, now, x, y, width, height);
                }
                break;
            case OverlayMode.Processing:
                double processingPulse = 0.97 + 0.03 * Math.Sin(now * 3.2);
                DrawIconCentered(drawing, "audio-waveform", centerX, centerY, OverlayMetrics.LargeWaveSize, processingPulse, InkColor);
                break;
            case OverlayMode.Copied:
                DrawIconCentered(drawing, "check", centerX, centerY, OverlayMetrics.CopiedIconSize, 1.0, SuccessColor);
                break;
            case OverlayMode.Hidden:
                DrawNotice(drawing, now, centerX, centerY);
                break;
        }
    }

    private void DrawListeningText(CanvasDrawingSession drawing, double now, double x, double y, double width, double height)
    {
        double s = _scale;
        double centerX = x + width / 2.0;
        double centerY = y + height / 2.0;
        double waveSize = OverlayMetrics.SmallWaveSize;
        double spacing = OverlayMetrics.ContentSpacing;
        double blockWidth = _arrangement.Width;
        double blockHeight = _arrangement.Height;
        double rowWidth = waveSize + spacing + blockWidth;

        double innerWidth = Math.Max(1.0, width - OverlayMetrics.HorizontalPadding);
        double rowX;
        if (rowWidth <= innerWidth + 0.01)
        {
            rowX = centerX - rowWidth / 2.0;
        }
        else
        {
            rowX = _isRtl
                ? x + width - OverlayMetrics.HorizontalPadding / 2.0 - rowWidth
                : x + OverlayMetrics.HorizontalPadding / 2.0;
        }

        double waveCenterX = _isRtl
            ? rowX + rowWidth - waveSize / 2.0
            : rowX + waveSize / 2.0;
        double textLeft = _isRtl ? rowX : rowX + waveSize + spacing;
        double textTopFromCenter = centerY - blockHeight / 2.0;
        double textTop = _arrangement.LineCount <= 1
            ? textTopFromCenter
            : Math.Max(textTopFromCenter, y + OverlayMetrics.VerticalPadding / 2.0);

        double waveScale = 1.0 + 0.10 * _audioLevel;
        DrawIconCentered(drawing, "audio-waveform", waveCenterX, centerY, waveSize, waveScale, InkColor);

        double lineStep = _lineHeightLogical + OverlayMetrics.RowSpacing;
        var baseTransform = drawing.Transform;
        foreach (var placed in _arrangement.Words)
        {
            if (placed.SourceIndex < 0 || placed.SourceIndex >= _words.Count) continue;
            string text = _words[placed.SourceIndex].Text;
            if (!_wordCache.TryGetValue(text, out var entry)) continue;
            var appearance = OverlayMotion.WordAppearance(now, placed.BornAt);
            if (appearance.Opacity <= 0.002) continue;

            double wordX = _isRtl
                ? textLeft + blockWidth - placed.OffsetFromStart - placed.Width
                : textLeft + placed.OffsetFromStart;
            double wordY = textTop + placed.Line * lineStep;
            float drawXPx = (float)((wordX - entry.OffsetX) * s);
            float drawYPx = (float)((wordY - entry.OffsetY) * s);
            float centerWordX = (float)((wordX + placed.Width / 2.0) * s);
            float centerWordY = (float)((wordY + _lineHeightLogical / 2.0) * s);
            float wordScale = (float)appearance.Scale;
            float rise = (float)(appearance.OffsetY * s);

            drawing.Transform =
                Matrix3x2.CreateTranslation(-centerWordX, -centerWordY)
                * Matrix3x2.CreateScale(wordScale)
                * Matrix3x2.CreateTranslation(centerWordX, centerWordY + rise);
            byte alpha = (byte)Math.Clamp((int)Math.Round(InkAlpha * appearance.Opacity), 0, 255);
            drawing.DrawTextLayout(entry.Layout, drawXPx, drawYPx, Color.FromArgb(alpha, 0, 0, 0));
        }
        drawing.Transform = baseTransform;
    }

    private void DrawNotice(CanvasDrawingSession drawing, double now, double centerX, double centerY)
    {
        if (_noticeLayout is null) return;
        double appear = OverlayMotion.EaseOutCubic(OverlayMotion.Clamp01((now - _noticeBornAt) / 0.18));
        byte alpha = (byte)Math.Clamp((int)Math.Round(NoticeInkAlpha * appear), 0, 255);
        if (alpha == 0) return;
        double x = centerX - _noticeWidthLogical / 2.0;
        double y = centerY - _noticeHeightLogical / 2.0;
        double drawX = _noticeWrapped ? x : x - _noticeOffsetXLogical;
        drawing.DrawTextLayout(
            _noticeLayout,
            (float)(drawX * _scale),
            (float)(y * _scale),
            Color.FromArgb(alpha, 0, 0, 0));
    }

    private void DrawIconCentered(
        CanvasDrawingSession drawing,
        string name,
        double centerXLogical,
        double centerYLogical,
        double sizeLogical,
        double scale,
        Color color)
    {
        if (_device is null) return;
        double sizePx = sizeLogical * _scale;
        if (sizePx <= 0) return;
        string key = name + "|" + sizePx.ToString("F2", CultureInfo.InvariantCulture);
        if (!_iconCache.TryGetValue(key, out var geometry))
        {
            geometry = BuildIconGeometry(name, (float)sizePx);
            if (geometry is null) return;
            _iconCache[key] = geometry;
        }
        float centerX = (float)(centerXLogical * _scale);
        float centerY = (float)(centerYLogical * _scale);
        float half = (float)(sizePx / 2.0);
        var previous = drawing.Transform;
        drawing.Transform =
            Matrix3x2.CreateTranslation(-half, -half)
            * Matrix3x2.CreateScale((float)scale)
            * Matrix3x2.CreateTranslation(centerX, centerY);
        drawing.FillGeometry(geometry, color);
        drawing.Transform = previous;
    }

    private CanvasGeometry? BuildIconGeometry(string name, float sizePx)
    {
        if (_device is null || !PixelIcon.TryGetPathData(name, out string data)) return null;
        float scale = sizePx / 24f;
        var tokens = PixelIcon.Tokenize(data);
        var builder = new CanvasPathBuilder(_device);
        builder.SetFilledRegionDetermination(CanvasFilledRegionDetermination.Winding);
        try
        {
            int index = 0;
            char command = 'M';
            double cx = 0, cy = 0, startX = 0, startY = 0;
            bool figureOpen = false;

            void CloseFigure()
            {
                if (!figureOpen) return;
                builder.EndFigure(CanvasFigureLoop.Closed);
                figureOpen = false;
            }

            void BeginAt(double px, double py)
            {
                CloseFigure();
                builder.BeginFigure((float)(px * scale), (float)(py * scale));
                figureOpen = true;
                cx = px;
                cy = py;
                startX = px;
                startY = py;
            }

            void LineTo(double px, double py)
            {
                if (!figureOpen)
                {
                    builder.BeginFigure((float)(cx * scale), (float)(cy * scale));
                    figureOpen = true;
                }
                builder.AddLine((float)(px * scale), (float)(py * scale));
                cx = px;
                cy = py;
            }

            while (index < tokens.Count)
            {
                if (char.IsLetter(tokens[index][0]))
                {
                    command = tokens[index][0];
                    index++;
                    if (command is 'z' or 'Z')
                    {
                        CloseFigure();
                        cx = startX;
                        cy = startY;
                        continue;
                    }
                }
                bool relative = char.IsLower(command);
                switch (char.ToUpperInvariant(command))
                {
                    case 'M':
                    {
                        if (index + 1 >= tokens.Count) { index = tokens.Count; break; }
                        double px = ParseNumber(tokens[index++]);
                        double py = ParseNumber(tokens[index++]);
                        BeginAt(px + (relative ? cx : 0), py + (relative ? cy : 0));
                        command = relative ? 'l' : 'L';
                        break;
                    }
                    case 'L':
                    {
                        if (index + 1 >= tokens.Count) { index = tokens.Count; break; }
                        double px = ParseNumber(tokens[index++]);
                        double py = ParseNumber(tokens[index++]);
                        LineTo(px + (relative ? cx : 0), py + (relative ? cy : 0));
                        break;
                    }
                    case 'H':
                    {
                        if (index >= tokens.Count) { index = tokens.Count; break; }
                        double px = ParseNumber(tokens[index++]);
                        LineTo(px + (relative ? cx : 0), cy);
                        break;
                    }
                    case 'V':
                    {
                        if (index >= tokens.Count) { index = tokens.Count; break; }
                        double py = ParseNumber(tokens[index++]);
                        LineTo(cx, py + (relative ? cy : 0));
                        break;
                    }
                    default:
                        index++;
                        break;
                }
            }
            CloseFigure();
            return CanvasGeometry.CreatePath(builder);
        }
        finally
        {
            builder.Dispose();
        }
    }

    private static double ParseNumber(string token)
    {
        return double.Parse(token, CultureInfo.InvariantCulture);
    }

    private static List<string> SplitWords(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return new List<string>();
        return text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).ToList();
    }

    private static bool WordsEqual(List<WordToken> existing, List<string> incoming)
    {
        if (existing.Count != incoming.Count) return false;
        for (int i = 0; i < existing.Count; i++)
        {
            if (!string.Equals(existing[i].Text, incoming[i], StringComparison.Ordinal)) return false;
        }
        return true;
    }

    private void DisposeTextResources()
    {
        DisposeNoticeLayout();
        foreach (var entry in _wordCache.Values)
        {
            entry.Layout.Dispose();
        }
        _wordCache.Clear();
        _arrangement = WordArrangement.Empty;
        _wordFormat?.Dispose();
        _wordFormat = null;
        _noticeNoWrapFormat?.Dispose();
        _noticeNoWrapFormat = null;
        _noticeWrapFormat?.Dispose();
        _noticeWrapFormat = null;
    }

    private void DisposeNoticeLayout()
    {
        _noticeLayout?.Dispose();
        _noticeLayout = null;
        _noticeWrapped = false;
    }

    private void DisposeBackdrop()
    {
        _backdrop?.Dispose();
        _backdrop = null;
    }

    private void DisposeIcons()
    {
        foreach (var geometry in _iconCache.Values) geometry.Dispose();
        _iconCache.Clear();
    }

    public void Dispose()
    {
        DisposeTextResources();
        DisposeIcons();
        DisposeBackdrop();
        _target?.Dispose();
        _target = null;
        if (_ownsDevice) _device?.Dispose();
        _device = null;
    }
}
