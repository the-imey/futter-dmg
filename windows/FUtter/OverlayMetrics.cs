namespace FUtter;

public static class OverlayMetrics
{
    public const double Scale = 0.25;
    public const double BaseHeight = 120 * Scale;
    public const double MaxWidth = 900 * Scale;
    public const double MaxHeight = 480 * Scale;
    public const double FontSize = 7.5;
    public const double NoticeFontSize = 7.5;
    public const double SmallWaveSize = 30 * Scale;
    public const double LargeWaveSize = 58 * Scale;
    public const double HorizontalPadding = 128 * Scale;
    public const double NoticeHorizontalPadding = 80 * Scale;
    public const double VerticalPadding = 64 * Scale;
    public const double ContentSpacing = 14 * Scale;
    public const double RowSpacing = 2 * Scale;
    public const double CopiedIconSize = 13;
    public const double BottomGap = 18 * Scale;

    public static double ClampWidth(double width, double workAreaWidth)
    {
        return Math.Max(BaseHeight, Math.Min(Math.Min(MaxWidth, workAreaWidth * 0.8), width));
    }

    public static double ClampHeight(double height, double workAreaHeight)
    {
        double ceiling = Math.Max(BaseHeight, Math.Min(MaxHeight, workAreaHeight - BottomGap - 4));
        return Math.Max(BaseHeight, Math.Min(ceiling, height));
    }

    public static bool IsRtl(string? languageCode)
    {
        return languageCode is "fa" or "ar" or "ur" or "he";
    }
}
