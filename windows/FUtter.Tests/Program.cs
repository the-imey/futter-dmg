using FUtter;

static void Check(bool condition, string message)
{
    if (!condition)
    {
        Console.Error.WriteLine("FUtter test failed: " + message);
        Environment.Exit(1);
    }
}

Check(Math.Abs(OverlayMetrics.BaseHeight - 36) < 0.001, "base height must be 36");
Check(Math.Abs(OverlayMetrics.MaxWidth - 270) < 0.001, "max width must be 270");
Check(Math.Abs(OverlayMetrics.MaxHeight - 144) < 0.001, "max height must be 144");
Check(Math.Abs(OverlayMetrics.FontSize - 12.6) < 0.001, "overlay font must be 40% larger");
Check(Math.Abs(OverlayMetrics.NoticeFontSize - 12.6) < 0.001, "notice font must be 40% larger");
Check(Math.Abs(OverlayMetrics.SmallWaveSize - 19.11) < 0.001, "small waveform must be 40% larger again");
Check(Math.Abs(OverlayMetrics.LargeWaveSize - 36.946) < 0.001, "large waveform must be 40% larger again");
Check(Math.Abs(OverlayMetrics.CopiedIconSize - 25.48) < 0.001, "copied icon must be 40% larger again");
Check(Math.Abs(OverlayMetrics.ClampWidth(900, 1920) - 270) < 0.001, "width must cap at 270");
Check(Math.Abs(OverlayMetrics.ClampWidth(400, 250) - 200) < 0.001, "width must respect 80% of the work area");
Check(Math.Abs(OverlayMetrics.ClampHeight(900, 600) - 144) < 0.001, "height must cap at 144");

// Capsule spring: continuous, stable and settles on the new target.
double springPos = 36;
double springVelocity = 0;
double previousPos = springPos;
for (int i = 0; i < 120; i++)
{
    (springPos, springVelocity) = OverlayMotion.SpringStep(springPos, springVelocity, 200, 1.0 / 60.0);
    Check(springPos >= previousPos - 0.05 && springPos <= 200.01, "capsule spring must move continuously toward its target");
    previousPos = springPos;
}
Check(Math.Abs(springPos - 200) < 0.05, "capsule spring must settle on its target");
Check(Math.Abs(springVelocity) < 0.5, "capsule spring velocity must settle to zero");
var retarget = OverlayMotion.SpringStep(400, springVelocity, 36, 1.0 / 60.0);
Check(retarget.Position < 400 && retarget.Position > 36, "capsule spring must not jump when the target changes");

// Word morph timing: hidden before born, fully settled after the morph window.
var before = OverlayMotion.WordAppearance(10.0, 10.05);
Check(before.Opacity == 0 && before.OffsetY > 0 && before.Scale < 1, "new word must start invisible, lowered and slightly small");
var early = OverlayMotion.WordAppearance(10.06, 10.05);
var later = OverlayMotion.WordAppearance(10.12, 10.05);
Check(early.Opacity > 0 && later.Opacity > early.Opacity, "new word opacity must rise smoothly");
Check(later.OffsetY < early.OffsetY && later.Scale > early.Scale, "new word must rise and grow smoothly");
var done = OverlayMotion.WordAppearance(11.0, 10.05);
Check(Math.Abs(done.Opacity - 1) < 1e-9 && done.OffsetY == 0 && Math.Abs(done.Scale - 1) < 1e-9, "word must settle fully after morph");

// Word reconciliation keeps existing words stable and staggers only new ones.
var existing = new List<WordToken> { new("hello", 1.0), new("world", 2.0) };
var reconciled = OverlayMotion.ReconcileWords(existing, new[] { "hello", "world", "again", "now" }, 5.0);
Check(reconciled.Count == 4, "reconciled words must follow the incoming transcript");
Check(reconciled[0].BornAt == 1.0 && reconciled[1].BornAt == 2.0, "existing words must keep their birth time");
Check(reconciled[2].BornAt >= 5.0 && reconciled[3].BornAt >= reconciled[2].BornAt, "new words must appear in order");
Check(reconciled[3].BornAt - reconciled[2].BornAt <= OverlayMotion.MaxWordStagger + 1e-9, "new word stagger must be bounded");
var shortened = OverlayMotion.ReconcileWords(reconciled, new[] { "hello", "world" }, 6.0);
Check(shortened.Count == 2 && shortened[0].BornAt == 1.0, "shorter transcript must keep its matching prefix");

// Word arrangement wraps whole words, keeps the newest suffix and never loses words when it fits.
var words = new List<WordToken>
{
    new("one", 1), new("two", 1), new("three", 1), new("four", 1), new("five", 1)
};
var widths = new double[] { 20, 20, 35, 25, 25 };
var single = OverlayMotion.ArrangeWords(words, widths, 4, 500, 18, 1, 1000);
Check(single.Words.Count == 5 && single.SingleLine, "short text must stay on one line");
Check(Math.Abs(single.Width - (20 + 4 + 20 + 4 + 35 + 4 + 25 + 4 + 25)) < 1e-6, "single line width must include word spaces");
var wrapped = OverlayMotion.ArrangeWords(words, widths, 4, 70, 18, 1, 1000);
Check(wrapped.LineCount > 1 && wrapped.Words.Count == 5, "long text must wrap without losing words");
Check(wrapped.Words.All(w => w.Line >= 0) && wrapped.Height <= 1000, "wrapped text must stay inside the height bound");
var trimmed = OverlayMotion.ArrangeWords(words, widths, 4, 70, 18, 1, 37);
Check(trimmed.FirstWordIndex > 0 && trimmed.Words.Count > 0, "vertical overflow must drop the oldest words first");
Check(trimmed.Words[^1].SourceIndex == 4, "newest word must stay visible at the height ceiling");
Check(trimmed.Height <= 37 + 1e-6, "trimmed arrangement must fit the available height");
Check(OverlayMotion.ArrangeWords(Array.Empty<WordToken>(), Array.Empty<double>(), 4, 70, 18, 1, 100).Words.Count == 0, "empty words must produce an empty arrangement");

string fontPath = Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", "YekanBakhFaNum-VF.ttf");
Check(File.Exists(fontPath), "Yekan Bakh font must be copied next to the tests");
string family = FontHelper.ReadFamilyName(fontPath);
Check(!string.IsNullOrWhiteSpace(family) && family != "Segoe UI", "Yekan Bakh family name must be readable");
Check(family.Contains("Yekan", StringComparison.OrdinalIgnoreCase), "font family name must identify Yekan Bakh");
Console.WriteLine("Yekan font family: " + family);

Check(WindowsShortcut.FromId("alt") == WindowsShortcut.Control, "old Alt preset must fall back to Ctrl");
Check(WindowsShortcut.FromId("missing") == WindowsShortcut.Control, "unknown shortcut must fall back to Ctrl");
Check(WindowsShortcut.FromId("f9") == WindowsShortcut.F9, "F9 preset must load");
Check(WindowsShortcut.All.All(s => !WindowsShortcut.IsReserved(s)), "presets must not contain reserved shortcuts");
Check(WindowsShortcut.IsReserved(new WindowsShortcut("alt_space", "Alt+Space", ShortcutModifiers.Alt, 0x20)), "Alt+Space must be reserved");
Check(WindowsShortcut.IsReserved(new WindowsShortcut("win", "Win", ShortcutModifiers.Win, null)), "Win-only must be reserved");

string sha = new('a', 64);
var sources = DownloadSources.Candidates("https://raw.example/", "https://hf.example/", "fa.tzf.gz", sha);
Check(sources.Count == 2, "expected GitHub and Hugging Face sources");
Check(sources[0].Name == "GitHub" && sources[0].Sha256 == "", "GitHub must skip the compressed SHA");
Check(sources[1].Name == "Hugging Face" && sources[1].Sha256 == sha, "Hugging Face must use the catalog SHA");

Console.WriteLine("FUtter tests passed: overlay metrics, shortcut migration and download sources.");
