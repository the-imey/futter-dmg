using System.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.UI;
using Windows.UI.Text;

namespace FUtter;

public static class Ui
{
    public static readonly Color InkColor = Color.FromArgb(235, 0, 0, 0);
    public static readonly SolidColorBrush Ink = new(InkColor);
    public static readonly SolidColorBrush InkSoft = new(Color.FromArgb(150, 0, 0, 0));
    public static readonly SolidColorBrush InkFaint = new(Color.FromArgb(96, 0, 0, 0));
    public static readonly SolidColorBrush White = new(Color.FromArgb(255, 255, 255, 255));
    public static readonly SolidColorBrush CardFill = new(Color.FromArgb(185, 255, 255, 255));
    public static readonly SolidColorBrush CardStroke = new(Color.FromArgb(24, 0, 0, 0));
    public static readonly SolidColorBrush PillFill = new(Color.FromArgb(22, 0, 0, 0));
    public static readonly SolidColorBrush Success = new(Color.FromArgb(255, 102, 156, 125));
    public static readonly SolidColorBrush Error = new(Color.FromArgb(235, 166, 55, 55));
    public static readonly SolidColorBrush Warning = new(Color.FromArgb(235, 166, 112, 35));

    public static void PrepareLightRoot(FrameworkElement root)
    {
        root.RequestedTheme = ElementTheme.Light;
        if (root is Panel panel)
        {
            panel.Background = new LinearGradientBrush
            {
                StartPoint = new Windows.Foundation.Point(0, 0),
                EndPoint = new Windows.Foundation.Point(1, 1),
                GradientStops = new GradientStopCollection
                {
                    new GradientStop { Color = Color.FromArgb(255, 250, 250, 248), Offset = 0 },
                    new GradientStop { Color = Color.FromArgb(255, 242, 242, 239), Offset = 0.55 },
                    new GradientStop { Color = Color.FromArgb(255, 247, 247, 245), Offset = 1 }
                }
            };
        }
    }

    public static void ApplyLightTitleBar(Window window)
    {
        try
        {
            if (!AppWindowTitleBar.IsCustomizationSupported()) return;
            var bar = window.AppWindow.TitleBar;
            Color background = Color.FromArgb(255, 246, 246, 244);
            Color foreground = Color.FromArgb(255, 24, 24, 24);
            Color hover = Color.FromArgb(255, 232, 232, 229);
            Color pressed = Color.FromArgb(255, 218, 218, 214);
            bar.BackgroundColor = background;
            bar.ForegroundColor = foreground;
            bar.InactiveBackgroundColor = background;
            bar.InactiveForegroundColor = Color.FromArgb(255, 105, 105, 102);
            bar.ButtonBackgroundColor = background;
            bar.ButtonForegroundColor = foreground;
            bar.ButtonHoverBackgroundColor = hover;
            bar.ButtonHoverForegroundColor = foreground;
            bar.ButtonPressedBackgroundColor = pressed;
            bar.ButtonPressedForegroundColor = foreground;
            bar.ButtonInactiveBackgroundColor = background;
            bar.ButtonInactiveForegroundColor = Color.FromArgb(255, 105, 105, 102);
        }
        catch
        {
            // Title bar colouring is cosmetic; the light content root still works.
        }
    }

    private static Style? _buttonStyle;
    public static Style? ButtonStyle
    {
        get
        {
            if (_buttonStyle is null)
            {
                try
                {
                    _buttonStyle = Application.Current?.Resources["FutterButtonStyle"] as Style;
                }
                catch
                {
                    _buttonStyle = null;
                }
            }
            return _buttonStyle;
        }
    }

    public static FontFamily UiFont { get; } = new("Segoe UI Variable Display");
    public static FontFamily UiTextFont { get; } = new("Segoe UI Variable Text");
    public static FontFamily PersianFont { get; private set; } = new("Segoe UI");
    public static string PersianFontFamilyName { get; private set; } = "Segoe UI";

    public static bool PersianFontLoaded { get; private set; }
    private static string? _registeredFontPath;

    public static void RegisterFonts()
    {
        try
        {
            string path = Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", "YekanBakhFaNum-VF.ttf");
            if (File.Exists(path))
            {
                // A session font added with flags 0 is visible to DirectWrite in
                // unpackaged WinUI apps, where ms-appx font URIs are not.
                int added = NativeMethods.AddFontResourceExW(path, 0, IntPtr.Zero);
                if (added > 0)
                {
                    _registeredFontPath = path;
                    BroadcastFontChange();
                }
                string family = FontHelper.ReadFamilyName(path);
                if (string.IsNullOrWhiteSpace(family) || family == "Segoe UI")
                {
                    family = "Yekan Bakh FaNum";
                }
                try
                {
                    var families = Microsoft.Graphics.Canvas.Text.CanvasTextFormat.GetSystemFontFamilies().ToList();
                    var yekanFamilies = families
                        .Where(f => f.Contains("Yekan", StringComparison.OrdinalIgnoreCase))
                        .ToList();
                    string? detected = yekanFamilies.FirstOrDefault(
                            f => string.Equals(f, family, StringComparison.OrdinalIgnoreCase))
                        ?? yekanFamilies.FirstOrDefault(
                            f => !f.Contains("Expanded", StringComparison.OrdinalIgnoreCase)
                                && !f.Contains("Condensed", StringComparison.OrdinalIgnoreCase))
                        ?? yekanFamilies.FirstOrDefault();
                    if (!string.IsNullOrWhiteSpace(detected)) family = detected;
                }
                catch
                {
                    // Keep the name-table family name when Win2D cannot enumerate fonts here.
                }
                PersianFont = new FontFamily(family);
                PersianFontFamilyName = family;
                PersianFontLoaded = true;
            }
            else
            {
                PersianFont = new FontFamily("Segoe UI");
                PersianFontFamilyName = "Segoe UI";
            }
        }
        catch
        {
            PersianFont = new FontFamily("Segoe UI");
            PersianFontFamilyName = "Segoe UI";
            PersianFontLoaded = false;
        }
    }

    public static void UnregisterFonts()
    {
        if (_registeredFontPath is null) return;
        NativeMethods.RemoveFontResourceExW(_registeredFontPath, 0, IntPtr.Zero);
        _registeredFontPath = null;
        BroadcastFontChange();
    }

    private static void BroadcastFontChange()
    {
        try
        {
            NativeMethods.SendMessageTimeoutW(
                NativeMethods.HWND_BROADCAST,
                NativeMethods.WM_FONTCHANGE,
                IntPtr.Zero,
                IntPtr.Zero,
                NativeMethods.SMTO_ABORTIFHUNG,
                1000,
                out _);
        }
        catch
        {
            // Broadcasting is best effort; the local font table is already updated.
        }
    }

    public static TextBlock Text(
        string text,
        double size = 14,
        double weight = 500,
        Brush? brush = null,
        bool wrap = false,
        FontFamily? family = null)
    {
        return new TextBlock
        {
            Text = text,
            FontFamily = family ?? UiTextFont,
            FontSize = size,
            FontWeight = new FontWeight { Weight = (ushort)Math.Clamp(weight, 100, 900) },
            Foreground = brush ?? Ink,
            TextWrapping = wrap ? TextWrapping.Wrap : TextWrapping.NoWrap,
            VerticalAlignment = VerticalAlignment.Center
        };
    }

    public static Border Card(UIElement child, double padding = 16, double radius = 18, Brush? fill = null)
    {
        return new Border
        {
            Child = child,
            Padding = new Thickness(padding),
            CornerRadius = new CornerRadius(radius),
            Background = fill ?? CardFill,
            BorderBrush = CardStroke,
            BorderThickness = new Thickness(1)
        };
    }

    public static Button PrimaryButton(string text, RoutedEventHandler click, bool compact = false)
    {
        double height = compact ? 32 : 38;
        var button = new Button
        {
            Content = text,
            Height = height,
            MinHeight = 0,
            MinWidth = 0,
            VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(255, 24, 24, 24)),
            Foreground = White,
            BorderBrush = new SolidColorBrush(Color.FromArgb(255, 24, 24, 24)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(height / 2),
            Padding = new Thickness(compact ? 14 : 20, 0, compact ? 14 : 20, 0),
            FontFamily = UiTextFont,
            FontSize = compact ? 12.5 : 14,
            FontWeight = new FontWeight { Weight = 600 },
            HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center
        };
        var style = ButtonStyle;
        if (style is not null) button.Style = style;
        button.Click += click;
        return button;
    }

    public static Button SecondaryButton(string text, RoutedEventHandler click, bool compact = false)
    {
        double height = compact ? 32 : 38;
        var button = new Button
        {
            Content = text,
            Height = height,
            MinHeight = 0,
            MinWidth = 0,
            VerticalAlignment = VerticalAlignment.Center,
            Background = new SolidColorBrush(Color.FromArgb(255, 237, 237, 233)),
            Foreground = Ink,
            BorderBrush = new SolidColorBrush(Color.FromArgb(60, 0, 0, 0)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(height / 2),
            Padding = new Thickness(compact ? 12 : 18, 0, compact ? 12 : 18, 0),
            FontFamily = UiTextFont,
            FontSize = compact ? 12.5 : 14,
            FontWeight = new FontWeight { Weight = 600 },
            HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center
        };
        var style = ButtonStyle;
        if (style is not null) button.Style = style;
        button.Click += click;
        return button;
    }

    public static Border Pill(string text, bool dark = false)
    {
        return new Border
        {
            Child = Text(text, 11, 600, dark ? White : InkSoft),
            Background = dark ? Ink : PillFill,
            CornerRadius = new CornerRadius(8),
            Padding = new Thickness(9, 4, 9, 4),
            VerticalAlignment = VerticalAlignment.Center
        };
    }

    public static StackPanel Row(double spacing = 10)
    {
        return new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing, VerticalAlignment = VerticalAlignment.Center };
    }

    public static StackPanel Column(double spacing = 10)
    {
        return new StackPanel { Orientation = Orientation.Vertical, Spacing = spacing };
    }

    public static ProgressBar Bar(double value)
    {
        return new ProgressBar
        {
            Value = Math.Clamp(value * 100, 0, 100),
            Minimum = 0,
            Maximum = 100,
            Height = 6,
            Foreground = Ink,
            Background = new SolidColorBrush(Color.FromArgb(22, 0, 0, 0))
        };
    }

}
