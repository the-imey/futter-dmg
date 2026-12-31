using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Media3D;
using Windows.Foundation;
using Windows.Graphics;
using Windows.UI;
using WinRT.Interop;

namespace FUtter;

public sealed class OverlayWindow : Window
{
    private readonly AppModel _model;
    private readonly IntPtr _hwnd;
    private readonly Border _capsule;
    private readonly Grid _root;
    private readonly Grid _contentGrid;
    private readonly StackPanel _waveLarge;
    private readonly StackPanel _waveSmall;
    private readonly StackPanel _listeningRow;
    private readonly TextBlock _textBlock;
    private readonly TextBlock _noticeText;
    private readonly TextBlock _copiedIcon;
    private readonly DispatcherTimer _timer;

    private bool _shown;
    private string _lastText = "";
    private string _lastNotice = "";
    private OverlayMode _lastMode = OverlayMode.Hidden;

    private double _currentWidth = OverlayMetrics.BaseHeight;
    private double _currentHeight = OverlayMetrics.BaseHeight;
    private double _fromWidth = OverlayMetrics.BaseHeight;
    private double _fromHeight = OverlayMetrics.BaseHeight;
    private double _targetWidth = OverlayMetrics.BaseHeight;
    private double _targetHeight = OverlayMetrics.BaseHeight;
    private DateTime _animationStarted;
    private bool _animating;

    public IntPtr Hwnd => _hwnd;

    public OverlayWindow(AppModel model)
    {
        _model = model;
        Title = "FUtter Overlay";
        ExtendsContentIntoTitleBar = true;
        SystemBackdrop = new DesktopAcrylicBackdrop();

        _root = new Grid
        {
            RequestedTheme = ElementTheme.Light,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent)
        };

        _capsule = new Border
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch,
            Background = new LinearGradientBrush
            {
                StartPoint = new Point(0, 0),
                EndPoint = new Point(1, 1),
                GradientStops = new GradientStopCollection
                {
                    new GradientStop { Color = Color.FromArgb(238, 255, 255, 255), Offset = 0 },
                    new GradientStop { Color = Color.FromArgb(214, 255, 255, 255), Offset = 0.55 },
                    new GradientStop { Color = Color.FromArgb(230, 255, 255, 255), Offset = 1 }
                }
            },
            BorderBrush = new LinearGradientBrush
            {
                StartPoint = new Point(0, 0),
                EndPoint = new Point(1, 1),
                GradientStops = new GradientStopCollection
                {
                    new GradientStop { Color = Color.FromArgb(246, 255, 255, 255), Offset = 0 },
                    new GradientStop { Color = Color.FromArgb(100, 255, 255, 255), Offset = 0.55 },
                    new GradientStop { Color = Color.FromArgb(22, 0, 0, 0), Offset = 1 }
                }
            },
            BorderThickness = new Thickness(0.6),
            CornerRadius = new CornerRadius(OverlayMetrics.BaseHeight / 2),
            Padding = new Thickness(
                OverlayMetrics.HorizontalPadding / 2,
                OverlayMetrics.VerticalPadding / 4,
                OverlayMetrics.HorizontalPadding / 2,
                OverlayMetrics.VerticalPadding / 4)
        };

        _contentGrid = new Grid
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };

        _waveLarge = CreateWaveform(OverlayMetrics.LargeWaveSize);
        _waveSmall = CreateWaveform(OverlayMetrics.SmallWaveSize);
        _waveLarge.HorizontalAlignment = HorizontalAlignment.Center;
        _waveLarge.VerticalAlignment = VerticalAlignment.Center;

        _textBlock = new TextBlock
        {
            FontFamily = Ui.UiFont,
            FontSize = OverlayMetrics.FontSize,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 600 },
            Foreground = Ui.Ink,
            TextWrapping = TextWrapping.Wrap,
            VerticalAlignment = VerticalAlignment.Center,
            MaxWidth = OverlayMetrics.MaxWidth
                - OverlayMetrics.HorizontalPadding
                - OverlayMetrics.SmallWaveSize
                - OverlayMetrics.ContentSpacing
        };

        _listeningRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = OverlayMetrics.ContentSpacing,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        _listeningRow.Children.Add(_waveSmall);
        _listeningRow.Children.Add(_textBlock);

        _noticeText = new TextBlock
        {
            FontFamily = Ui.UiTextFont,
            FontSize = OverlayMetrics.NoticeFontSize,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 500 },
            Foreground = Ui.InkSoft,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };

        _copiedIcon = new TextBlock
        {
            Text = "✓",
            FontFamily = Ui.UiFont,
            FontSize = OverlayMetrics.CopiedIconSize,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 700 },
            Foreground = Ui.Success,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };

        _contentGrid.Children.Add(_waveLarge);
        _contentGrid.Children.Add(_listeningRow);
        _contentGrid.Children.Add(_noticeText);
        _contentGrid.Children.Add(_copiedIcon);
        _capsule.Child = _contentGrid;
        _root.Children.Add(_capsule);
        Content = _root;

        _hwnd = WindowNative.GetWindowHandle(this);
        ConfigureWindow();

        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _timer.Tick += OnTimerTick;

        _model.StateChanged += OnModelChanged;
        // Do not call Activate(): the overlay must never steal focus at launch.
        SetVisibleContent(false);
    }

    private void ConfigureWindow()
    {
        AppWindow.IsShownInSwitchers = false;
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.SetBorderAndTitleBar(false, false);
            presenter.IsAlwaysOnTop = true;
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
        }

        long style = (long)NativeMethods.GetWindowLongPtrW(_hwnd, NativeMethods.GWL_EXSTYLE);
        style |= NativeMethods.WS_EX_TOOLWINDOW | NativeMethods.WS_EX_NOACTIVATE | NativeMethods.WS_EX_TRANSPARENT;
        style &= ~NativeMethods.WS_EX_APPWINDOW;
        NativeMethods.SetWindowLongPtrW(_hwnd, NativeMethods.GWL_EXSTYLE, (IntPtr)style);
        NativeMethods.SetWindowPos(
            _hwnd,
            NativeMethods.HWND_TOPMOST,
            0, 0, 0, 0,
            NativeMethods.SWP_NOMOVE | NativeMethods.SWP_NOSIZE | NativeMethods.SWP_NOACTIVATE | NativeMethods.SWP_FRAMECHANGED);
        AppWindow.MoveAndResize(new RectInt32(
            0, 0,
            Math.Max(1, (int)Math.Round(OverlayMetrics.BaseHeight)),
            Math.Max(1, (int)Math.Round(OverlayMetrics.BaseHeight))));
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);
    }

    private static StackPanel CreateWaveform(double size)
    {
        var panel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = Math.Max(0.7, size * 0.105),
            VerticalAlignment = VerticalAlignment.Center
        };
        for (int i = 0; i < 5; i++)
        {
            panel.Children.Add(new Border
            {
                Width = Math.Max(1.0, size * 0.108),
                Height = size * 0.55,
                CornerRadius = new CornerRadius(size),
                Background = Ui.Ink,
                VerticalAlignment = VerticalAlignment.Center
            });
        }
        return panel;
    }

    private void OnModelChanged()
    {
        bool listening = _model.OverlayMode == OverlayMode.Listening;
        bool noticeVisible = _model.OverlayMode == OverlayMode.Hidden
            && !string.IsNullOrEmpty(_model.OverlayNotice);
        bool shouldShow = _model.OverlayMode != OverlayMode.Hidden || noticeVisible;
        if (!shouldShow)
        {
            if (_shown) HideOverlay();
            return;
        }
        UpdateContentIfNeeded();
        if (!_shown)
        {
            ShowOverlayNoActivate();
        }
        EnsureTimer();
    }

    private void UpdateContentIfNeeded()
    {
        bool listening = _model.OverlayMode == OverlayMode.Listening;
        string text = listening ? _model.JoinedLiveText : "";
        string notice = _model.OverlayMode == OverlayMode.Hidden ? (_model.OverlayNotice ?? "") : "";
        if (_lastMode == _model.OverlayMode && _lastText == text && _lastNotice == notice)
        {
            if (UseAnimatedWaveform()) EnsureTimer();
            return;
        }

        bool textChanged = _lastText != text;
        _lastMode = _model.OverlayMode;
        _lastText = text;
        _lastNotice = notice;

        double targetWidth;
        double targetHeight;
        _waveLarge.Visibility = Visibility.Collapsed;
        _waveSmall.Visibility = Visibility.Collapsed;
        _listeningRow.Visibility = Visibility.Collapsed;
        _noticeText.Visibility = Visibility.Collapsed;
        _copiedIcon.Visibility = Visibility.Collapsed;

        if (_model.OverlayMode == OverlayMode.Listening)
        {
            if (string.IsNullOrEmpty(text))
            {
                _waveLarge.Visibility = Visibility.Visible;
                targetWidth = OverlayMetrics.BaseHeight;
                targetHeight = OverlayMetrics.BaseHeight;
            }
            else
            {
                _listeningRow.Visibility = Visibility.Visible;
                _waveSmall.Visibility = Visibility.Visible;
                _textBlock.FontFamily = _model.IsRtl ? Ui.PersianFont : Ui.UiFont;
                _textBlock.TextAlignment = _model.IsRtl ? TextAlignment.Right : TextAlignment.Left;
                _listeningRow.FlowDirection = _model.IsRtl ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
                var measured = MeasureListening(text);
                _textBlock.Text = measured.Text;
                targetWidth = measured.Width;
                targetHeight = measured.Height;
                if (textChanged)
                {
                    AnimateTextFlip();
                }
            }
        }
        else if (_model.OverlayMode == OverlayMode.Processing)
        {
            _waveLarge.Visibility = Visibility.Visible;
            targetWidth = OverlayMetrics.BaseHeight;
            targetHeight = OverlayMetrics.BaseHeight;
        }
        else if (_model.OverlayMode == OverlayMode.Copied)
        {
            _copiedIcon.Visibility = Visibility.Visible;
            targetWidth = OverlayMetrics.BaseHeight;
            targetHeight = OverlayMetrics.BaseHeight;
        }
        else
        {
            _noticeText.Visibility = Visibility.Visible;
            _noticeText.Text = notice;
            (targetWidth, targetHeight) = MeasureNotice(notice);
        }

        AnimateTo(targetWidth, targetHeight, animate: _shown);
    }

    private static double MaxTextWidth() =>
        OverlayMetrics.MaxWidth
        - OverlayMetrics.HorizontalPadding
        - OverlayMetrics.SmallWaveSize
        - OverlayMetrics.ContentSpacing;

    private (double Width, double Height, string Text) MeasureListening(string text)
    {
        var probe = new TextBlock
        {
            Text = text,
            FontFamily = _model.IsRtl ? Ui.PersianFont : Ui.UiFont,
            FontSize = OverlayMetrics.FontSize,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 600 },
            TextWrapping = TextWrapping.NoWrap
        };
        probe.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        double single = probe.DesiredSize.Width;
        if (single <= 0 || double.IsNaN(single)) single = text.Length * OverlayMetrics.FontSize * 0.58;
        double maxTextWidth = MaxTextWidth();
        if (single <= maxTextWidth)
        {
            double nonText = OverlayMetrics.HorizontalPadding
                + OverlayMetrics.SmallWaveSize
                + OverlayMetrics.ContentSpacing;
            return (
                Math.Max(OverlayMetrics.BaseHeight, Math.Min(OverlayMetrics.MaxWidth, Math.Ceiling(single) + nonText)),
                OverlayMetrics.BaseHeight,
                text);
        }
        probe.TextWrapping = TextWrapping.Wrap;
        probe.MaxWidth = maxTextWidth;
        probe.Measure(new Windows.Foundation.Size(maxTextWidth, double.PositiveInfinity));
        double height = probe.DesiredSize.Height;
        if (height <= 0 || double.IsNaN(height)) height = Math.Ceiling(single / maxTextWidth) * (OverlayMetrics.FontSize + 2);
        string display = text;
        double maxContentHeight = OverlayMetrics.MaxHeight - OverlayMetrics.VerticalPadding;
        if (height > maxContentHeight)
        {
            // Keep the newest words visible when a very long utterance fills
            // the maximum height instead of clipping the end of the text.
            var words = text.Split(' ', StringSplitOptions.RemoveEmptyEntries);
            if (words.Length > 1)
            {
                for (int start = 1; start < words.Length; start++)
                {
                    probe.Text = string.Join(" ", words[start..]);
                    probe.Measure(new Windows.Foundation.Size(maxTextWidth, double.PositiveInfinity));
                    double candidate = probe.DesiredSize.Height;
                    if (candidate <= maxContentHeight || start == words.Length - 1)
                    {
                        display = probe.Text;
                        height = candidate;
                        break;
                    }
                }
            }
        }
        return (
            OverlayMetrics.MaxWidth,
            Math.Min(OverlayMetrics.MaxHeight, Math.Max(OverlayMetrics.BaseHeight, Math.Ceiling(height) + OverlayMetrics.VerticalPadding)),
            display);
    }

    private (double Width, double Height) MeasureNotice(string text)
    {
        if (string.IsNullOrEmpty(text)) return (OverlayMetrics.BaseHeight, OverlayMetrics.BaseHeight);
        var probe = new TextBlock
        {
            Text = text,
            FontFamily = Ui.UiTextFont,
            FontSize = OverlayMetrics.NoticeFontSize,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 500 },
            TextWrapping = TextWrapping.NoWrap
        };
        probe.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        double single = probe.DesiredSize.Width;
        if (single <= 0 || double.IsNaN(single)) single = text.Length * OverlayMetrics.NoticeFontSize * 0.55;
        double maxTextWidth = OverlayMetrics.MaxWidth - OverlayMetrics.NoticeHorizontalPadding;
        if (single <= maxTextWidth)
        {
            return (
                Math.Max(OverlayMetrics.BaseHeight, Math.Ceiling(single) + OverlayMetrics.NoticeHorizontalPadding),
                OverlayMetrics.BaseHeight);
        }
        probe.TextWrapping = TextWrapping.Wrap;
        probe.MaxWidth = maxTextWidth;
        probe.Measure(new Windows.Foundation.Size(maxTextWidth, double.PositiveInfinity));
        double height = probe.DesiredSize.Height;
        if (height <= 0 || double.IsNaN(height)) height = OverlayMetrics.BaseHeight;
        return (
            OverlayMetrics.MaxWidth,
            Math.Min(OverlayMetrics.MaxHeight, Math.Max(OverlayMetrics.BaseHeight, Math.Ceiling(height) + OverlayMetrics.VerticalPadding)));
    }

    private void AnimateTextFlip()
    {
        try
        {
            var projection = new PlaneProjection
            {
                CenterOfRotationX = 0.5,
                CenterOfRotationY = 0.5,
                RotationY = -72
            };
            _textBlock.Projection = projection;
            var animation = new DoubleAnimation
            {
                To = 0,
                Duration = new Duration(TimeSpan.FromMilliseconds(240)),
                EasingFunction = new CubicEase { EasingMode = EasingMode.EaseOut }
            };
            Storyboard.SetTarget(animation, projection);
            Storyboard.SetTargetProperty(animation, "RotationY");
            var storyboard = new Storyboard();
            storyboard.Children.Add(animation);
            storyboard.Begin();
        }
        catch
        {
            if (_textBlock.Projection is PlaneProjection projection)
            {
                projection.RotationY = 0;
            }
        }
    }

    private void AnimateTo(double width, double height, bool animate)
    {
        _targetWidth = width;
        _targetHeight = height;
        if (!animate)
        {
            _currentWidth = width;
            _currentHeight = height;
            _animating = false;
            ApplyBounds(width, height);
            return;
        }
        if (Math.Abs(_currentWidth - width) < 0.5 && Math.Abs(_currentHeight - height) < 0.5)
        {
            return;
        }
        _fromWidth = _currentWidth;
        _fromHeight = _currentHeight;
        _animationStarted = DateTime.UtcNow;
        _animating = true;
        EnsureTimer();
    }

    private bool UseAnimatedWaveform() =>
        _model.OverlayMode == OverlayMode.Listening || _model.OverlayMode == OverlayMode.Processing;

    private void OnTimerTick(object? sender, object e)
    {
        if (_animating)
        {
            double t = Math.Clamp((DateTime.UtcNow - _animationStarted).TotalMilliseconds / 260.0, 0, 1);
            double eased = 1 - Math.Pow(1 - t, 3);
            _currentWidth = _fromWidth + (_targetWidth - _fromWidth) * eased;
            _currentHeight = _fromHeight + (_targetHeight - _fromHeight) * eased;
            ApplyBounds(_currentWidth, _currentHeight);
            if (t >= 1)
            {
                _currentWidth = _targetWidth;
                _currentHeight = _targetHeight;
                _animating = false;
            }
        }

        if (_shown && UseAnimatedWaveform())
        {
            double time = (DateTime.UtcNow - DateTime.UnixEpoch).TotalSeconds;
            double level = _model.OverlayMode == OverlayMode.Processing ? 0.35 : _model.AudioLevel;
            UpdateWaveform(_waveLarge, OverlayMetrics.LargeWaveSize, true, time, level);
            UpdateWaveform(_waveSmall, OverlayMetrics.SmallWaveSize, true, time, level);
        }

        if (!_animating && (!_shown || !UseAnimatedWaveform()))
        {
            _timer.Stop();
        }
    }

    private static readonly double[] WaveBases = { 0.56, 0.80, 1.0, 0.74, 0.48 };

    private static void UpdateWaveform(StackPanel panel, double size, bool active, double time, double levelValue)
    {
        if (panel.Visibility != Visibility.Visible) return;
        double level = Math.Clamp(levelValue, 0, 1);
        for (int i = 0; i < panel.Children.Count && i < WaveBases.Length; i++)
        {
            if (panel.Children[i] is not Border bar) continue;
            double modulation;
            if (active)
            {
                double wobble = 0.68 + 0.32 * Math.Abs(Math.Sin(time * 7.5 + i * 1.37));
                modulation = WaveBases[i] * (0.62 + 0.52 * level * wobble);
            }
            else
            {
                modulation = WaveBases[i];
            }
            bar.Height = Math.Max(size * 0.16, size * Math.Min(1, modulation));
        }
    }

    private void EnsureTimer()
    {
        if (!_timer.IsEnabled) _timer.Start();
    }

    private void ApplyBounds(double width, double height)
    {
        IntPtr target = _model.TargetWindow;
        IntPtr monitor = NativeMethods.MonitorFromWindow(
            target != IntPtr.Zero ? target : NativeMethods.GetForegroundWindow(),
            NativeMethods.MONITOR_DEFAULTTONEAREST);
        var info = new NativeMethods.MONITORINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<NativeMethods.MONITORINFO>() };
        if (!NativeMethods.GetMonitorInfoW(monitor, ref info))
        {
            return;
        }
        RectInt32 work = new(info.rcWork.Left, info.rcWork.Top, info.rcWork.Right - info.rcWork.Left, info.rcWork.Bottom - info.rcWork.Top);
        uint dpi = target != IntPtr.Zero ? NativeMethods.GetDpiForWindow(target) : NativeMethods.GetDpiForWindow(_hwnd);
        double scale = dpi > 0 ? dpi / 96.0 : 1.0;
        double workWidth = work.Width / scale;
        double workHeight = work.Height / scale;
        double logicalW = OverlayMetrics.ClampWidth(width, workWidth);
        double logicalH = OverlayMetrics.ClampHeight(height, workHeight);
        int w = Math.Max(1, (int)Math.Round(logicalW * scale));
        int h = Math.Max(1, (int)Math.Round(logicalH * scale));
        int x = work.X + (work.Width - w) / 2;
        int y = work.Y + work.Height - h - (int)Math.Round(OverlayMetrics.BottomGap * scale);
        AppWindow.MoveAndResize(new RectInt32(x, y, w, h));

        double logicalRadius = logicalH <= OverlayMetrics.BaseHeight * 1.16 ? logicalH / 2 : Math.Min(48 * OverlayMetrics.Scale, logicalH / 2);
        _capsule.CornerRadius = new CornerRadius(logicalRadius);
        int radius = Math.Max(1, (int)Math.Round(logicalRadius * scale));
        IntPtr region = NativeMethods.CreateRoundRectRgn(0, 0, w + 1, h + 1, radius * 2, radius * 2);
        if (region != IntPtr.Zero)
        {
            if (NativeMethods.SetWindowRgn(_hwnd, region, true) == 0)
            {
                NativeMethods.DeleteObject(region);
            }
        }
    }

    private void ShowOverlayNoActivate()
    {
        if (_shown) return;
        _shown = true;
        ApplyBounds(_currentWidth, _currentHeight);
        NativeMethods.SetWindowPos(
            _hwnd,
            NativeMethods.HWND_TOPMOST,
            0, 0, 0, 0,
            NativeMethods.SWP_NOMOVE | NativeMethods.SWP_NOSIZE | NativeMethods.SWP_NOACTIVATE | NativeMethods.SWP_SHOWWINDOW);
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_SHOWNOACTIVATE);
        EnsureTimer();
    }

    private void HideOverlay()
    {
        _shown = false;
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);
        if (!_animating) _timer.Stop();
    }

    private void SetVisibleContent(bool visible)
    {
        if (!visible)
        {
            HideOverlay();
        }
    }

    public void Dispose()
    {
        _model.StateChanged -= OnModelChanged;
        _timer.Stop();
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);
    }
}
