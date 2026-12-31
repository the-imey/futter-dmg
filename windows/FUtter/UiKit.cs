using System.Buffers.Binary;
using System.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.UI;
using Windows.UI.Text;

namespace FUtter;

public static class FontHelper
{
    public static string ReadFamilyName(string path)
    {
        try
        {
            using var stream = File.OpenRead(path);
            using var reader = new BinaryReader(stream);
            stream.Position = 4;
            int numTables = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
            stream.Position = 12;
            int nameOffset = -1;
            for (int i = 0; i < numTables; i++)
            {
                byte[] tag = reader.ReadBytes(4);
                stream.Position += 4;
                uint offset = BinaryPrimitives.ReadUInt32BigEndian(reader.ReadBytes(4));
                uint length = BinaryPrimitives.ReadUInt32BigEndian(reader.ReadBytes(4));
                if (Encoding.ASCII.GetString(tag) == "name")
                {
                    nameOffset = checked((int)offset);
                    break;
                }
            }
            if (nameOffset < 0) return "Segoe UI";
            stream.Position = nameOffset;
            stream.Position += 2; // format
            int count = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
            int stringOffset = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
            long stringsBase = nameOffset + stringOffset;
            string? fallback = null;
            for (int i = 0; i < count; i++)
            {
                int platform = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                stream.Position += 2; // encoding
                int language = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                int nameId = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                int length = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                int offset = BinaryPrimitives.ReadUInt16BigEndian(reader.ReadBytes(2));
                if (nameId != 1 && nameId != 16) continue;
                long end = stream.Position;
                stream.Position = stringsBase + offset;
                byte[] data = reader.ReadBytes(length);
                stream.Position = end;
                string? value = platform == 3 ? Encoding.BigEndianUnicode.GetString(data) : Encoding.ASCII.GetString(data);
                if (string.IsNullOrWhiteSpace(value)) continue;
                if (platform == 3 && (language == 0x0409 || language == 0x0409)) return value;
                fallback ??= value;
            }
            return fallback ?? "Segoe UI";
        }
        catch
        {
            return "Segoe UI";
        }
    }
}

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

    public static void RegisterFonts()
    {
        try
        {
            string path = Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", "YekanBakhFaNum-VF.ttf");
            if (File.Exists(path))
            {
                NativeMethods.AddFontResourceExW(path, 0x10, IntPtr.Zero);
                string family = FontHelper.ReadFamilyName(path);
                if (!string.IsNullOrWhiteSpace(family))
                {
                    PersianFont = new FontFamily(family);
                }
            }
        }
        catch
        {
            PersianFont = new FontFamily("Segoe UI");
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
        var button = new Button
        {
            Content = text,
            Background = new SolidColorBrush(Color.FromArgb(255, 24, 24, 24)),
            Foreground = White,
            BorderBrush = new SolidColorBrush(Color.FromArgb(255, 24, 24, 24)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(20),
            Padding = new Thickness(compact ? 14 : 20, compact ? 7 : 10, compact ? 14 : 20, compact ? 7 : 10),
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
        var button = new Button
        {
            Content = text,
            Background = new SolidColorBrush(Color.FromArgb(255, 237, 237, 233)),
            Foreground = Ink,
            BorderBrush = new SolidColorBrush(Color.FromArgb(60, 0, 0, 0)),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(20),
            Padding = new Thickness(compact ? 12 : 18, compact ? 7 : 10, compact ? 12 : 18, compact ? 7 : 10),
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
            CornerRadius = new CornerRadius(20),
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
