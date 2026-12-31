using System.Diagnostics;

namespace FUtter;

public readonly record struct WordToken(string Text, double BornAt);

public readonly record struct PlacedWord(
    int SourceIndex,
    string Text,
    double BornAt,
    int Line,
    double OffsetFromStart,
    double Width);

public sealed class WordArrangement
{
    public static readonly WordArrangement Empty = new(Array.Empty<PlacedWord>(), 0, 0, 0, true, 0);

    public WordArrangement(
        IReadOnlyList<PlacedWord> words,
        int lineCount,
        double width,
        double height,
        bool singleLine,
        int firstWordIndex)
    {
        Words = words;
        LineCount = lineCount;
        Width = width;
        Height = height;
        SingleLine = singleLine;
        FirstWordIndex = firstWordIndex;
    }

    public IReadOnlyList<PlacedWord> Words { get; }
    public int LineCount { get; }
    public double Width { get; }
    public double Height { get; }
    public bool SingleLine { get; }
    public int FirstWordIndex { get; }
}

/// Pure timing, word-morph and layout rules shared by the overlay renderer and
/// its tests. Nothing here depends on Win2D or a window handle.
public static class OverlayMotion
{
    public const double WordMorphDuration = 0.21;
    public const double WordStagger = 0.018;
    public const double MaxWordStagger = 0.12;
    public const double WordRise = 2.4;
    public const double WordStartScale = 0.965;
    public const double SizeSpringOmega = 21.0;
    public const double ShowDuration = 0.18;
    public const double HideDuration = 0.14;

    public static double Now() => Stopwatch.GetTimestamp() / (double)Stopwatch.Frequency;

    public static double Clamp01(double value) => value < 0 ? 0 : value > 1 ? 1 : value;

    public static double EaseOutCubic(double value)
    {
        double t = Clamp01(value);
        double inverse = 1.0 - t;
        return 1.0 - inverse * inverse * inverse;
    }

    public static (double Opacity, double OffsetY, double Scale) WordAppearance(double now, double bornAt)
    {
        double t = Clamp01((now - bornAt) / WordMorphDuration);
        if (t <= 0) return (0, WordRise, WordStartScale);
        double eased = EaseOutCubic(t);
        return (
            eased,
            (1.0 - eased) * WordRise,
            WordStartScale + (1.0 - WordStartScale) * eased);
    }

    public static List<WordToken> ReconcileWords(
        IReadOnlyList<WordToken> existing,
        IReadOnlyList<string> incoming,
        double now)
    {
        int prefix = 0;
        while (prefix < existing.Count
            && prefix < incoming.Count
            && string.Equals(existing[prefix].Text, incoming[prefix].Text, StringComparison.Ordinal))
        {
            prefix++;
        }

        var result = new List<WordToken>(incoming.Count);
        for (int i = 0; i < prefix; i++)
        {
            result.Add(existing[i]);
        }

        int added = incoming.Count - prefix;
        double step = added > 1 ? Math.Min(WordStagger, MaxWordStagger / (added - 1)) : 0;
        for (int i = prefix; i < incoming.Count; i++)
        {
            double delay = (i - prefix) * step;
            result.Add(new WordToken(incoming[i], now + delay));
        }
        return result;
    }

    /// Critically damped spring step. The analytic step stays stable even if a
    /// frame arrives late and keeps velocity continuous when the target changes.
    public static (double Position, double Velocity) SpringStep(
        double position,
        double velocity,
        double target,
        double dt,
        double omega = SizeSpringOmega)
    {
        dt = Math.Clamp(dt, 0, 0.05);
        if (dt <= 0 || omega <= 0) return (position, velocity);

        double delta = position - target;
        double decay = Math.Exp(-omega * dt);
        double temp = (velocity + omega * delta) * dt;
        double newVelocity = (velocity - omega * temp) * decay;
        double newPosition = target + (delta + temp) * decay;
        if (Math.Abs(newPosition - target) < 0.01 && Math.Abs(newVelocity) < 0.05)
        {
            return (target, 0);
        }
        return (newPosition, newVelocity);
    }

    /// Places words in reading order (the renderer mirrors offsets for RTL).
    /// When the text would exceed the height ceiling, the oldest words are
    /// dropped first so the newest speech stays visible.
    public static WordArrangement ArrangeWords(
        IReadOnlyList<WordToken> words,
        IReadOnlyList<double> widths,
        double spaceWidth,
        double maxTextWidth,
        double lineHeight,
        double rowSpacing,
        double maxContentHeight)
    {
        if (words.Count == 0 || widths.Count != words.Count) return WordArrangement.Empty;
        maxTextWidth = Math.Max(1, maxTextWidth);
        lineHeight = Math.Max(1, lineHeight);
        spaceWidth = Math.Max(0, spaceWidth);

        for (int start = 0; start < words.Count; start++)
        {
            double natural = 0;
            for (int i = start; i < words.Count; i++)
            {
                natural += Math.Max(0, widths[i]);
                if (i > start) natural += spaceWidth;
            }
            bool fitsSingleLine = start == 0 && natural <= maxTextWidth + 1e-6;

            var placed = new List<PlacedWord>(words.Count - start);
            int line = 0;
            double cursor = 0;
            double maxLineWidth = 0;
            for (int i = start; i < words.Count; i++)
            {
                double wordWidth = Math.Max(0, widths[i]);
                double space = cursor > 0 ? spaceWidth : 0;
                if (cursor > 0 && cursor + space + wordWidth > maxTextWidth + 1e-6)
                {
                    line++;
                    cursor = 0;
                    space = 0;
                }
                cursor += space;
                placed.Add(new PlacedWord(i, words[i].Text, words[i].BornAt, line, cursor, wordWidth));
                cursor += wordWidth;
                maxLineWidth = Math.Max(maxLineWidth, cursor);
            }

            int lineCount = line + 1;
            double height = lineCount * lineHeight + (lineCount - 1) * rowSpacing;
            if (height <= maxContentHeight + 1e-6 || start == words.Count - 1)
            {
                bool singleLine = fitsSingleLine && lineCount == 1;
                return new WordArrangement(placed, lineCount, maxLineWidth, height, singleLine, start);
            }
        }
        return WordArrangement.Empty;
    }
}
