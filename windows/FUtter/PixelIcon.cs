using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Foundation;

namespace FUtter;

/// Pixelarticons (https://icons.d2studio.dev/icons?set=pixelarticons) loaded
/// from their 24x24 path data and shared with the macOS implementation.
public static class PixelIcon
{
    private static readonly Dictionary<string, string> Paths = new()
    {
        ["audio-waveform"] = "M3 7h2v5H3zm4 0h2v13H7zm4-3h2v16h-2zm4 0h2v13h-2zM5 5h2v2H5zm4 15h2v2H9zm4-18h2v2h-2zm4 15h2v2h-2zm2-5h2v5h-2zm2-2h2v2h-2zM1 12h2v2H1z",
        ["check"] = "M10 18H8v-2h2zm-2-2H6v-2h2zm4-2v2h-2v-2zm-6 0H4v-2h2zm8 0h-2v-2h2zm2-2h-2v-2h2zm2-2h-2V8h2zm2-2h-2V6h2z",
        ["chevron-down"] = "M13 16h-2v-2h2zm-2-2H9v-2h2zm4 0h-2v-2h2zm-6-2H7v-2h2zm8 0h-2v-2h2zM7 10H5V8h2zm12 0h-2V8h2z",
        ["circle-info"] = "M18 22H6v-2h12zM6 20H4v-2h2zm14 0h-2v-2h2zM4 18H2V6h2zm18 0h-2V6h2zm-9-1h-2v-6h2zm0-8h-2V7h2zM6 6H4V4h2zm14 0h-2V4h2zm-2-2H6V2h12z",
        ["clock"] = "M6 2h12v2H6zM2 6h2v12H2zm18 0h2v12h-2zm-2-2h2v2h-2zM4 4h2v2H4zm2 18h12v-2H6zm12-2h2v-2h-2zM4 20h2v-2H4zm7-14h2v7h-2zm2 7h2v2h-2zm2 2h2v2h-2z",
        ["close"] = "M7 19H5v-2h2zm12 0h-2v-2h2zM9 15v2H7v-2zm8 2h-2v-2h2zm-6-2H9v-2h2zm4 0h-2v-2h2zm-2-2h-2v-2h2zm-2-2H9V9h2zm4 0h-2V9h2zM9 9H7V7h2zm8 0h-2V7h2zM7 7H5V5h2zm12 0h-2V5h2z",
        ["copy"] = "M8 6h12v2H8zM4 2h12v2H4zm2 6h2v12H6zM2 4h2v12H2zm6 16h12v2H8zM20 8h2v12h-2zm-4-4h2v2h-2zM4 16h2v2H4z",
        ["download"] = "M21 15v4h-2v-4zm-2 4v2H5v-2zM5 15v4H3v-4zm8-12v14h-2V3zM7 11v2h10v-2zm2 2v2h2v-2zm4 0v2h2v-2zM15 11v2h2v-2z",
        ["external-link"] = "M11 5H5v2h6zM5 7H3v12h2zm12 12H5v2h12zm2-6h-2v6h2zm-8 0H9v2h2zm2-2h-2v2h2zm2-2h-2v2h2zm2-2h-2v2h2zm2-2h-2v2h2zm2-2h-2v8h2zM21 3h-8v2h8z",
        ["flag"] = "M4 2h2v20H4zM4 4h16v2H4zm12 2h2v2h-2zm-2 2h2v2h-2zm2 2h2v2h-2zM4 12h16v2H4z",
        ["folder"] = "M4 4h6v2H4zm0 14h16v2H4zM20 8h2v10h-2zM2 6h2v12H2zm8 0h10v2H10z",
        ["globe"] = "M6 2h12v2H6zm0 18h12v2H6zM4 4h2v2H4zm5 0h2v2H9zm0 14h2v2H9zm4 0h2v2h-2zM7 6h2v12H7zm8 0h2v12h-2zm-2-2h2v2h-2zm7 0h-2v2h2zM2 6h2v12H2zm20 0h-2v12h2zM4 18h2v2H4zm16 0h-2v2h2zM3 11h18v2H3z",
        ["keyboard"] = "M21 21H3v-2h18zM3 19H1V5h2zm20 0h-2V5h2zm-5-2H6v-2h12zm-9-4H7v-2h2zm4 0h-2v-2h2zm4 0h-2v-2h2zM7 9H5V7h2zm4 0H9V7h2zm4 0h-2V7h2zm4 0h-2V7h2zm2-4H3V3h18z",
        ["languages"] = "M7 2h4v2H7zM2 5h14v2H2zm9 2h2v2h-2zM9 9h2v2H9zm-2 2h2v2H7zM5 9h2v2H5zm4 4h2v2H9zm-4 0h2v2H5zm8 2h2v7h-2zm2-2h5v2h-5zm5 2h2v7h-2zm-5 2h5v2h-5z",
        ["list-box"] = "M4 2h16v2H4zm2 5h2v2H6zm4 0h8v2h-8zm-4 4h2v2H6zm4 0h8v2h-8zm-4 4h2v2H6zm4 0h8v2h-8zm-6 5h16v2H4zM2 4h2v16H2zm18 0h2v16h-2z",
        ["lock"] = "M5 8h14v2H5zm0 12h14v2H5zM3 10h2v10H3zm16 0h2v10h-2zM7 4h2v4H7zm2-2h6v2H9zm6 2h2v4h-2z",
        ["mic"] = "M10 2h4v2h-4zM8 4h2v10H8zm2 10h4v2h-4zm4-10h2v10h-2zM4 10h2v6H4zm2 6h2v2H6zm2 2h8v2H8zm8-2h2v2h-2zm2-6h2v6h-2zm-7 10h2v2h-2z",
        ["refresh"] = "M13 20H9v-2h4zm6-4h2v2h-2v2h-2v-2h-2v-2h2V8h2zM9 18H7v-2h2zM7 6h2v2H7v8H5V8H3V6h2V4h2zm8 10h-2v-2h2zm8 0h-2v-2h2zM3 10H1V8h2zm8 0H9V8h2zm6-2h-2V6h2zm-2-2h-4V4h4z",
        ["shield"] = "M4 2h16v2H4zM2 4h2v10H2zm18 0h2v10h-2zM4 14h2v2H4zm2 2h2v2H6zm4 4h4v2h-4zm10-6h-2v2h2zm-2 2h-2v2h2zm-2 2h-2v2h2zm-6 0H8v2h2z",
        ["sliders-horizontal"] = "M17 18h5v2h-5v2h-2v-6h2zm-4 2H2v-2h11zm-4-5H7v-2H2v-2h5V9h2zm13-2H11v-2h11zm-7-9h7v2h-7v2h-2V2h2zm-4 2H2V4h9z",
        ["spinner"] = "M13 22h-2v-7h2zm-8-1H3v-2h2zm16-2v2h-2v-2zM7 19H5v-2h2zm12 0h-2v-2h2zM9 17H7v-2h2zm8 0h-2v-2h2zm-8-4H2v-2h7zm13 0h-7v-2h7zM9 9H7V7h2zm4 0h-2V2h2zm4 0h-2V7h2zM7 7H5V5h2zm12 0h-2V5h2zM5 5H3V3h2zm16 0h-2V3h2z",
        ["text-cursor"] = "M5 2h4v2H5zm0 20h4v-2H5zM9 4h2v2H9zm0 16h2v-2H9zm4-16h2v2h-2zm0 16h2v-2h-2zm2-18h4v2h-4zm0 20h4v-2h-4zM11 6h2v12h-2z",
        ["trash"] = "M18 22H6v-2h12zM9 6h6V4h2v2h5v2h-2v12h-2V8H6v12H4V8H2V6h5V4h2zm6-2H9V2h6z"
    };

    internal static bool TryGetPathData(string name, out string data)
    {
        if (Paths.TryGetValue(name, out string? found))
        {
            data = found;
            return true;
        }
        data = "";
        return false;
    }

    public static Microsoft.UI.Xaml.Shapes.Path Create(string name, double size, Brush? brush = null)
    {
        try
        {
            return new Microsoft.UI.Xaml.Shapes.Path
            {
                Data = Parse(name, size),
                Fill = brush ?? Ui.Ink,
                Width = size,
                Height = size,
                Stretch = Stretch.None,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                RenderTransformOrigin = new Point(0.5, 0.5),
                RenderTransform = new ScaleTransform { ScaleX = 1, ScaleY = 1 }
            };
        }
        catch (Exception ex)
        {
            if (Environment.GetCommandLineArgs().Contains("--ui-selftest", StringComparer.OrdinalIgnoreCase))
            {
                try
                {
                    File.AppendAllText(
                        System.IO.Path.Combine(System.IO.Path.GetTempPath(), "futter-selftest.log"),
                        $"pixelicon {name} failed: {ex}\n");
                }
                catch
                {
                }
            }
            throw;
        }
    }

    private static PathGeometry Parse(string name, double size)
    {
        var geometry = new PathGeometry
        {
            FillRule = FillRule.Nonzero,
            Figures = new PathFigureCollection()
        };
        if (!Paths.TryGetValue(name, out string? data)) return geometry;
        double scale = size / 24.0;
        var tokens = Tokenize(data);
        int index = 0;
        char command = 'M';
        double cx = 0, cy = 0, startX = 0, startY = 0;
        PathFigure? figure = null;

        Point Map(double x, double y) => new(x * scale, y * scale);
        void LineTo(double x, double y)
        {
            if (figure is null)
            {
                figure = new PathFigure
                {
                    StartPoint = Map(x, y),
                    IsClosed = false,
                    IsFilled = true,
                    Segments = new PathSegmentCollection()
                };
                geometry.Figures.Add(figure);
                startX = x;
                startY = y;
            }
            else
            {
                figure.Segments.Add(new LineSegment { Point = Map(x, y) });
            }
            cx = x;
            cy = y;
        }

        while (index < tokens.Count)
        {
            if (char.IsLetter(tokens[index][0]))
            {
                command = tokens[index][0];
                index++;
                if (command is 'z' or 'Z')
                {
                    if (figure is not null) figure.IsClosed = true;
                    figure = null;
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
                    if (index + 1 >= tokens.Count) return geometry;
                    double x = double.Parse(tokens[index++], System.Globalization.CultureInfo.InvariantCulture);
                    double y = double.Parse(tokens[index++], System.Globalization.CultureInfo.InvariantCulture);
                    cx = x + (relative ? cx : 0);
                    cy = y + (relative ? cy : 0);
                    figure = new PathFigure
                    {
                        StartPoint = Map(cx, cy),
                        IsClosed = false,
                        IsFilled = true,
                        Segments = new PathSegmentCollection()
                    };
                    geometry.Figures.Add(figure);
                    startX = cx;
                    startY = cy;
                    command = relative ? 'l' : 'L';
                    break;
                }
                case 'L':
                {
                    if (index + 1 >= tokens.Count) return geometry;
                    double x = double.Parse(tokens[index++], System.Globalization.CultureInfo.InvariantCulture);
                    double y = double.Parse(tokens[index++], System.Globalization.CultureInfo.InvariantCulture);
                    LineTo(x + (relative ? cx : 0), y + (relative ? cy : 0));
                    break;
                }
                case 'H':
                {
                    if (index >= tokens.Count) return geometry;
                    double x = double.Parse(tokens[index++], System.Globalization.CultureInfo.InvariantCulture);
                    LineTo(x + (relative ? cx : 0), cy);
                    break;
                }
                case 'V':
                {
                    if (index >= tokens.Count) return geometry;
                    double y = double.Parse(tokens[index++], System.Globalization.CultureInfo.InvariantCulture);
                    LineTo(cx, y + (relative ? cy : 0));
                    break;
                }
                default:
                    index++;
                    break;
            }
        }
        return geometry;
    }

    internal static List<string> Tokenize(string data)
    {
        var tokens = new List<string>();
        var current = new System.Text.StringBuilder();
        foreach (char ch in data)
        {
            if (char.IsLetter(ch))
            {
                if (current.Length > 0)
                {
                    tokens.Add(current.ToString());
                    current.Clear();
                }
                tokens.Add(ch.ToString());
            }
            else if (ch is ' ' or ',')
            {
                if (current.Length > 0)
                {
                    tokens.Add(current.ToString());
                    current.Clear();
                }
            }
            else if ((ch is '-' or '+') && current.Length > 0)
            {
                tokens.Add(current.ToString());
                current.Clear();
                current.Append(ch);
            }
            else
            {
                current.Append(ch);
            }
        }
        if (current.Length > 0) tokens.Add(current.ToString());
        return tokens;
    }
}
