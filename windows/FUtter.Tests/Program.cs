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
Check(Math.Abs(OverlayMetrics.SmallWaveSize - 13.65) < 0.001, "small waveform must be 30% larger again");
Check(Math.Abs(OverlayMetrics.LargeWaveSize - 26.39) < 0.001, "large waveform must be 30% larger again");
Check(Math.Abs(OverlayMetrics.CopiedIconSize - 18.2) < 0.001, "copied icon must be 40% larger");
Check(Math.Abs(OverlayMetrics.ClampWidth(900, 1920) - 270) < 0.001, "width must cap at 270");
Check(Math.Abs(OverlayMetrics.ClampWidth(400, 250) - 200) < 0.001, "width must respect 80% of the work area");
Check(Math.Abs(OverlayMetrics.ClampHeight(900, 600) - 144) < 0.001, "height must cap at 144");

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
