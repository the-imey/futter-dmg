using Microsoft.UI;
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
    private readonly StackPanel _copiedPanel;
    private readonly DispatcherTimer _timer;

    private bool _shown;
    private string _lastText = "";
    private string _lastNotice = "";
    private OverlayMode _lastMode = OverlayMode.Hidden;

    private double _currentWidth = 120;
    private double _currentHeight = 120;
    private double _fromWidth = 120;
    private double _fromHeight = 120;
    private double _targetWidth = 120;
    private double _targetHeight = 120;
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
                    new GradientStop { Color = Color.FromArgb(226, 255, 255, 255), Offset = 0 },
                    new GradientStop { Color = Color.FromArgb(184, 255, 255, 255), Offset = 0.55 },
                    new GradientStop { Color = Color.FromArgb(214, 255, 255, 255), Offset = 1 }
                }
            },
            BorderBrush = new LinearGradientBrush
            {
                StartPoint = new Point(0, 0),
                EndPoint = new Point(1, 1),
                GradientStops = new GradientStopCollection
                {
                    new GradientStop { Color = Color.FromArgb(246, 255, 255, 255), Offset = 0 },
                    new GradientStop { Color = Color.FromArgb(70, 255, 255, 255), Offset = 0.55 },
                    new GradientStop { Color = Color.FromArgb(30, 0, 0, 0), Offset = 1 }
                }
            },
            BorderThickness = new Thickness(1.2),
            CornerRadius = new CornerRadius(60)
        };

        _contentGrid = new Grid
        {
            HorizontalAlignment = HorizontalAlignment.Stretch,
            VerticalAlignment = VerticalAlignment.Stretch
        };
        _capsule.Padding = new Thickness(20, 10, 20, 10);

        _waveLarge = CreateWaveform(58);
        _waveSmall = CreateWaveform(30);
        _waveLarge.HorizontalAlignment = HorizontalAlignment.Center;
        _waveLarge.VerticalAlignment = VerticalAlignment.Center;

        _textBlock = new TextBlock
        {
            FontFamily = Ui.UiFont,
            FontSize = 27,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 600 },
            Foreground = Ui.Ink,
            TextWrapping = TextWrapping.Wrap,
            VerticalAlignment = VerticalAlignment.Center,
            MaxWidth = 772
        };

        _listeningRow = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = 12,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        _listeningRow.Children.Add(_waveSmall);
        _listeningRow.Children.Add(_textBlock);

        _noticeText = new TextBlock
        {
            FontFamily = Ui.UiTextFont,
            FontSize = 17,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 500 },
            Foreground = Ui.InkSoft,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Center,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };

        _copiedPanel = new StackPanel
        {
            Orientation = Orientation.Vertical,
            Spacing = 2,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        _copiedPanel.Children.Add(new TextBlock
        {
            Text = "✓",
            FontFamily = Ui.UiFont,
            FontSize = 36,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 700 },
            Foreground = Ui.Ink,
            HorizontalAlignment = HorizontalAlignment.Center
        });
        _copiedPanel.Children.Add(new TextBlock
        {
            Text = "Copied",
            FontFamily = Ui.UiTextFont,
            FontSize = 11,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 600 },
            Foreground = Ui.InkSoft,
            HorizontalAlignment = HorizontalAlignment.Center
        });

        _contentGrid.Children.Add(_waveLarge);
        _contentGrid.Children.Add(_listeningRow);
        _contentGrid.Children.Add(_noticeText);
        _contentGrid.Children.Add(_copiedPanel);
        _capsule.Child = _contentGrid;
        _root.Children.Add(_capsule);
        Content = _root;

        _hwnd = WindowNative.GetWindowHandle(this);
        ConfigureWindow();

        _timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(16) };
        _timer.Tick += OnTimerTick;

        _model.StateChanged += OnModelChanged;
        // Create the HWND and load the XAML content once, then keep the overlay hidden
        // until a dictation starts. WS_EX_NOACTIVATE is already set.
        Activate();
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
        AppWindow.MoveAndResize(new RectInt32(0, 0, 120, 120));
        NativeMethods.ShowWindow(_hwnd, NativeMethods.SW_HIDE);
    }

    private static StackPanel CreateWaveform(double size)
    {
        var panel = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            Spacing = size * 0.10,
            VerticalAlignment = VerticalAlignment.Center
        };
        for (int i = 0; i < 5; i++)
        {
            panel.Children.Add(new Border
            {
                Width = Math.Max(3.5, size * 0.108),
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
        bool shouldShow = _model.OverlayMode != OverlayMode.Hidden || !string.IsNullOrEmpty(_model.OverlayNotice);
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
        string text = _model.OverlayMode == OverlayMode.Listening ? _model.JoinedLiveText : "";
        string notice = _model.OverlayMode == OverlayMode.Hidden ? (_model.OverlayNotice ?? "") : "";
        if (_lastMode == _model.OverlayMode && _lastText == text && _lastNotice == notice) return;

        bool textChanged = _lastText != text;
        _lastMode = _model.OverlayMode;
        _lastText = text;
        _lastNotice = notice;

        double targetWidth;
        double targetHeight;

        if (_model.OverlayMode == OverlayMode.Listening)
        {
            _copiedPanel.Visibility = Visibility.Collapsed;
            _noticeText.Visibility = Visibility.Collapsed;
            if (string.IsNullOrEmpty(text))
            {
                _listeningRow.Visibility = Visibility.Collapsed;
                _waveLarge.Visibility = Visibility.Visible;
                targetWidth = 120;
                targetHeight = 120;
            }
            else
            {
                _waveLarge.Visibility = Visibility.Collapsed;
                _listeningRow.Visibility = Visibility.Visible;
                _textBlock.Text = text;
                _textBlock.FontFamily = _model.IsRtl ? Ui.PersianFont : Ui.UiFont;
                _textBlock.TextAlignment = _model.IsRtl ? TextAlignment.Right : TextAlignment.Left;
                _listeningRow.FlowDirection = _model.IsRtl ? FlowDirection.RightToLeft : FlowDirection.LeftToRight;
                (targetWidth, targetHeight) = MeasureListening(text);
                if (textChanged)
                {
                    AnimateTextFlip();
                }
            }
        }
        else if (_model.OverlayMode == OverlayMode.Copied)
        {
            _waveLarge.Visibility = Visibility.Collapsed;
            _listeningRow.Visibility = Visibility.Collapsed;
            _noticeText.Visibility = Visibility.Collapsed;
            _copiedPanel.Visibility = Visibility.Visible;
            targetWidth = 120;
            targetHeight = 120;
        }
        else
        {
            _waveLarge.Visibility = Visibility.Collapsed;
            _listeningRow.Visibility = Visibility.Collapsed;
            _copiedPanel.Visibility = Visibility.Collapsed;
            _noticeText.Visibility = Visibility.Visible;
            _noticeText.Text = notice;
            (targetWidth, targetHeight) = MeasureNotice(notice);
        }

        AnimateTo(targetWidth, targetHeight, animate: _shown);
    }

    private (double Width, double Height) MeasureListening(string text)
    {
        var probe = new TextBlock
        {
            Text = text,
            FontFamily = _model.IsRtl ? Ui.PersianFont : Ui.UiFont,
            FontSize = 27,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 600 },
            TextWrapping = TextWrapping.NoWrap
        };
        probe.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        double single = probe.DesiredSize.Width;
        if (single <= 0 || double.IsNaN(single)) single = text.Length * 27 * 0.58;
        const double maxTextWidth = 900 - 128;
        if (single <= maxTextWidth)
        {
            return (Math.Max(120, Math.Ceiling(single) + 128), 120);
        }
        probe.TextWrapping = TextWrapping.Wrap;
        probe.MaxWidth = maxTextWidth;
        probe.Measure(new Windows.Foundation.Size(maxTextWidth, double.PositiveInfinity));
        double height = probe.DesiredSize.Height;
        if (height <= 0 || double.IsNaN(height)) height = Math.Ceiling(single / maxTextWidth) * 34;
        return (900, Math.Min(480, Math.Max(120, Math.Ceiling(height) + 64)));
    }

    private (double Width, double Height) MeasureNotice(string text)
    {
        if (string.IsNullOrEmpty(text)) return (120, 120);
        var probe = new TextBlock
        {
            Text = text,
            FontFamily = Ui.UiTextFont,
            FontSize = 17,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = 500 },
            TextWrapping = TextWrapping.NoWrap
        };
        probe.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        double single = probe.DesiredSize.Width;
        if (single <= 0 || double.IsNaN(single)) single = text.Length * 17 * 0.55;
        if (single <= 900 - 80)
        {
            return (Math.Max(120, Math.Ceiling(single) + 80), 120);
        }
        probe.TextWrapping = TextWrapping.Wrap;
        probe.MaxWidth = 820;
        probe.Measure(new Windows.Foundation.Size(820, double.PositiveInfinity));
        double height = probe.DesiredSize.Height;
        if (height <= 0 || double.IsNaN(height)) height = 64;
        return (900, Math.Min(480, Math.Max(120, Math.Ceiling(height) + 44)));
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
                Duration = new Duration(TimeSpan.FromMilliseconds(210)),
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

    private void OnTimerTick(object? sender, object e)
    {
        if (_animating)
        {
            double t = Math.Clamp((DateTime.UtcNow - _animationStarted).TotalMilliseconds / 300.0, 0, 1);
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

        if (_shown && _model.OverlayMode == OverlayMode.Listening)
        {
            double time = (DateTime.UtcNow - DateTime.UnixEpoch).TotalSeconds;
            UpdateWaveform(_waveLarge, 58, true, time);
            UpdateWaveform(_waveSmall, 30, true, time);
        }

        if (!_animating && (!_shown || _model.OverlayMode != OverlayMode.Listening))
        {
            _timer.Stop();
        }
    }

    private static readonly double[] WaveBases = { 0.56, 0.80, 1.0, 0.74, 0.48 };

    private void UpdateWaveform(StackPanel panel, double size, bool active, double time)
    {
        if (panel.Visibility != Visibility.Visible) return;
        double level = Math.Clamp(_model.AudioLevel, 0, 1);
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
        var display = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary);
        RectInt32 work = display.WorkArea;
        double dpi = NativeMethods.GetDpiForWindow(_hwnd);
        double scale = dpi > 0 ? dpi / 96.0 : 1.0;
        int logicalW = Math.Max(120, (int)Math.Round(width));
        int logicalH = Math.Max(120, (int)Math.Round(height));
        int w = Math.Max(1, (int)Math.Round(logicalW * scale));
        int h = Math.Max(1, (int)Math.Round(logicalH * scale));
        int x = work.X + (work.Width - w) / 2;
        int y = work.Y + work.Height - h - (int)Math.Round(18 * scale);
        AppWindow.MoveAndResize(new RectInt32(x, y, w, h));

        int logicalRadius = logicalH <= 140 ? logicalH / 2 : 44;
        int radius = Math.Max(1, (int)Math.Round(logicalRadius * scale));
        _capsule.CornerRadius = new CornerRadius(logicalRadius);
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
