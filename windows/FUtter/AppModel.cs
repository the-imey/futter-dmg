using System.Collections.ObjectModel;
using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using Microsoft.Win32;
using Windows.ApplicationModel.DataTransfer;

namespace FUtter;

public enum OverlayMode
{
    Hidden,
    Listening,
    Processing,
    Copied
}

public sealed class HistoryEntry
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Text { get; set; } = "";
    public string LanguageCode { get; set; } = "fa";
    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.Now;
    public double DurationSeconds { get; set; }
}

public sealed class AppSettings
{
    public string LanguageCode { get; set; } = "fa";
    public string ShortcutId { get; set; } = "ctrl";
    public bool StartAtLogin { get; set; } = true;
    public bool OnboardingDone { get; set; }
    public string MicrophoneId { get; set; } = "";
}

public sealed class DisplayWord
{
    public string Id { get; init; } = "";
    public string Text { get; init; } = "";
    public bool Join { get; init; }
}

public sealed class PermissionState
{
    public bool Microphone { get; set; }
    public bool AllGranted => Microphone;
}

public sealed class AppModel
{
    private readonly DispatcherQueue _dispatcher;
    private readonly string _root;
    private readonly SpeechEngine _speech = new();
    private readonly AudioCapture _audio = new();
    private readonly GlobalKeyboardHook _hook = new();
    private readonly HttpClient _client;
    private readonly object _downloadLock = new();

    private AppSettings _settings = new();
    private readonly List<CoreWord> _committed = new();
    private readonly List<CoreWord> _partial = new();
    private string _engineToken = Guid.NewGuid().ToString("N");
    private IntPtr _targetWindow;
    private DateTimeOffset _recordingStarted;
    private CancellationTokenSource? _hideCts;
    private CancellationTokenSource? _downloadCts;
    private DateTime _lastProgressNotify = DateTime.MinValue;

    public IntPtr TargetWindow => _targetWindow;
    public string LanguageDisplayName => SelectedLanguage?.Name ?? _settings.LanguageCode;
    public string TrayStatus => SelectedLanguageReady
        ? "Model ready offline"
        : (ActiveDownloadPack is not null ? "Downloading model…" : "Model not downloaded");

    public event Action? StateChanged;
    public event Action? OnboardingCompleted;

    public Catalog? Catalog { get; private set; }
    public string ModelsDirectory => Path.Combine(_root, "Models");
    public ObservableCollection<HistoryEntry> History { get; } = new();

    public string LanguageCode => _settings.LanguageCode;
    public bool OnboardingDone => _settings.OnboardingDone;
    public bool StartAtLogin => _settings.StartAtLogin;
    public WindowsShortcut Shortcut => WindowsShortcut.FromId(_settings.ShortcutId);
    public string? MicrophoneId => string.IsNullOrWhiteSpace(_settings.MicrophoneId) ? null : _settings.MicrophoneId;
    public List<MicrophoneDevice> Microphones { get; private set; } = new();

    public CatalogLanguage? SelectedLanguage => Catalog?.Language(_settings.LanguageCode);
    public ModelPack? SelectedPack => SelectedLanguage is null ? null : Catalog?.Pack(SelectedLanguage.Pack);
    public bool SelectedPackInstalled => SelectedPack is not null && InstalledPacks.Contains(SelectedPack.Id);
    public bool SelectedLanguageReady => SelectedPackInstalled && AssetsInstalled && EngineReady;

    public HashSet<string> InstalledPacks { get; } = new();
    public bool AssetsInstalled { get; private set; }
    public string? ActiveDownloadPack { get; private set; }
    public double ActiveDownloadProgress { get; private set; }
    public string? DownloadError { get; private set; }
    public string? DownloadErrorPack { get; private set; }
    public string? ActiveDownloadStage { get; private set; }

    public bool EngineReady { get; private set; }
    public string? EngineError { get; private set; }
    public bool IsRecording { get; private set; }
    public List<DisplayWord> LiveWords { get; private set; } = new();
    public double AudioLevel { get; private set; }
    public string? FinalText { get; private set; }
    public OverlayMode OverlayMode { get; private set; } = OverlayMode.Hidden;
    public string? OverlayNotice { get; private set; }
    public Guid? CopiedHistoryId { get; private set; }
    public PermissionState Permissions { get; private set; } = new();
    public string? SettingsError { get; private set; }

    public bool IsRtl => _settings.LanguageCode is "fa" or "ar" or "ur" or "he";

    public AppModel(DispatcherQueue dispatcher)
    {
        _dispatcher = dispatcher;
        _root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "FUtter");
        Directory.CreateDirectory(_root);
        Directory.CreateDirectory(ModelsDirectory);
        _client = new HttpClient { Timeout = TimeSpan.FromMinutes(45) };
        _client.DefaultRequestHeaders.UserAgent.ParseAdd("FUtter/0.1");
    }

    public void Bootstrap()
    {
        Catalog = Catalog.Bundled();
        LoadSettings();
        LoadHistory();
        RegisterBundledFont();
        RefreshInstalled();

        _speech.EventReceived += json => PostToUi(() => Consume(json));
        _audio.SamplesAvailable += samples => _speech.Feed(samples);
        _audio.LevelChanged += level => PostToUi(() =>
        {
            AudioLevel = level;
            Notify();
        });
        _hook.Pressed += () =>
        {
            var target = NativeMethods.GetForegroundWindow();
            _dispatcher.TryEnqueue(() => HotkeyPressed(target));
        };
        _hook.Released += () => _dispatcher.TryEnqueue(HotkeyReleased);
        _hook.SetShortcut(Shortcut);
        _hook.Install();
        RefreshMicrophones();
        RefreshPermissions();

        if (_settings.OnboardingDone)
        {
            ApplyStartAtLogin();
        }
        PrepareEngine();
        Notify();
    }

    public void RefreshMicrophones()
    {
        Microphones = AudioCapture.AvailableDevices();
        if (!string.IsNullOrEmpty(_settings.MicrophoneId)
            && !Microphones.Any(device => device.Id == _settings.MicrophoneId))
        {
            _settings.MicrophoneId = "";
            SaveSettings();
        }
    }

    public void SetMicrophone(string? deviceId)
    {
        _settings.MicrophoneId = deviceId ?? "";
        SaveSettings();
        Notify();
    }

    public void RefreshPermissions()
    {
        Permissions = new PermissionState
        {
            Microphone = _audio.IsSupported
        };
        Notify();
    }

    public void OpenMicrophoneSettings()
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:privacy-microphone") { UseShellExecute = true });
        }
        catch
        {
            // Windows Settings may be unavailable on stripped-down systems.
        }
    }

    // MARK: settings and history

    private string SettingsPath => Path.Combine(_root, "settings.json");
    private string HistoryPath => Path.Combine(_root, "history.json");

    private void LoadSettings()
    {
        try
        {
            if (File.Exists(SettingsPath))
            {
                _settings = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(SettingsPath)) ?? new AppSettings();
            }
        }
        catch
        {
            _settings = new AppSettings();
        }
    }

    private void SaveSettings()
    {
        try
        {
            File.WriteAllText(SettingsPath, JsonSerializer.Serialize(_settings, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (Exception ex)
        {
            SettingsError = ex.Message;
        }
    }

    private void LoadHistory()
    {
        History.Clear();
        try
        {
            if (File.Exists(HistoryPath))
            {
                var entries = JsonSerializer.Deserialize<List<HistoryEntry>>(File.ReadAllText(HistoryPath)) ?? new();
                foreach (var entry in entries.OrderByDescending(e => e.CreatedAt))
                {
                    History.Add(entry);
                }
            }
        }
        catch
        {
            // A corrupt history file should not block dictation.
        }
    }

    private void SaveHistory()
    {
        try
        {
            File.WriteAllText(HistoryPath, JsonSerializer.Serialize(History.ToList(), new JsonSerializerOptions { WriteIndented = true }));
        }
        catch
        {
            // Keep the in-memory history even if the disk is temporarily unavailable.
        }
    }

    public void SelectLanguage(string code)
    {
        var language = Catalog?.Language(code);
        if (language is null || _settings.LanguageCode == language.Code) return;
        _settings.LanguageCode = language.Code;
        SaveSettings();
        FinalText = null;
        LiveWords = new();
        if (InstalledPacks.Contains(language.Pack) && AssetsInstalled)
        {
            PrepareEngine();
        }
        else
        {
            _engineToken = Guid.NewGuid().ToString("N");
            EngineReady = false;
            EngineError = null;
            _speech.Destroy();
            Notify();
        }
    }

    public void SetShortcut(WindowsShortcut shortcut)
    {
        _settings.ShortcutId = shortcut.Id;
        SaveSettings();
        _hook.SetShortcut(shortcut);
        Notify();
    }

    public void SetStartAtLogin(bool enabled)
    {
        _settings.StartAtLogin = enabled;
        SaveSettings();
        ApplyStartAtLogin();
        Notify();
    }

    public void ApplyStartAtLogin()
    {
        SettingsError = null;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Run", true);
            if (key is null) return;
            if (_settings.StartAtLogin)
            {
                var exe = Environment.ProcessPath;
                if (!string.IsNullOrEmpty(exe))
                {
                    key.SetValue("FUtter", $"\"{exe}\" --background");
                }
            }
            else
            {
                key.DeleteValue("FUtter", false);
            }
        }
        catch (Exception ex)
        {
            SettingsError = ex.Message;
        }
    }

    public void CompleteOnboarding()
    {
        _settings.OnboardingDone = true;
        SaveSettings();
        ApplyStartAtLogin();
        PrepareEngine();
        Notify();
        OnboardingCompleted?.Invoke();
    }

    public void RefreshInstalled()
    {
        InstalledPacks.Clear();
        if (Catalog is not null)
        {
            foreach (var pack in Catalog.Packs)
            {
                if (File.Exists(ModelPath(pack.Id))) InstalledPacks.Add(pack.Id);
            }
        }
        AssetsInstalled = File.Exists(AssetPath("vad")) && File.Exists(AssetPath("para"));
        Notify();
    }

    public string ModelPath(string packId) => Path.Combine(ModelsDirectory, packId + ".tzf");

    public string AssetPath(string id)
    {
        var output = Catalog?.Asset(id)?.Output ?? (id == "vad" ? "silero_vad.onnx" : "tinypar.tpar");
        return Path.Combine(ModelsDirectory, output);
    }

    private void RegisterBundledFont()
    {
        try
        {
            var font = Path.Combine(AppContext.BaseDirectory, "Assets", "Fonts", "YekanBakhFaNum-VF.ttf");
            if (File.Exists(font))
            {
                NativeMethods.AddFontResourceExW(font, 0x10, IntPtr.Zero);
            }
        }
        catch
        {
            // Fall back to Segoe UI if the licensed font is not present.
        }
    }

    // MARK: downloads

    public async Task DownloadSelectedAsync()
    {
        if (SelectedPack is { } pack)
        {
            await DownloadAsync(pack.Id);
        }
    }

    public async Task RetryDownloadAsync()
    {
        if (DownloadErrorPack is { } packId)
        {
            DownloadError = null;
            DownloadErrorPack = null;
            await DownloadAsync(packId);
        }
    }

    public void DismissDownloadError()
    {
        DownloadError = null;
        DownloadErrorPack = null;
        Notify();
    }

    private async Task DownloadAsync(string packId)
    {
        if (Catalog?.Pack(packId) is null) return;
        if (InstalledPacks.Contains(packId) && AssetsInstalled) return;

        lock (_downloadLock)
        {
            if (ActiveDownloadPack is not null)
            {
                DownloadError = "Another model is downloading. Wait for it to finish first.";
                DownloadErrorPack = null;
                Notify();
                return;
            }
            ActiveDownloadPack = packId;
        }

        DownloadError = null;
        DownloadErrorPack = null;
        ActiveDownloadProgress = 0;
        _downloadCts = new CancellationTokenSource();
        var token = _downloadCts.Token;

        try
        {
            ActiveDownloadStage = "Preparing download";
            Notify();

            await EnsureAssetAsync("vad", 0.0, 0.025, token);
            await EnsureAssetAsync("para", 0.025, 0.05, token);

            var pack = Catalog!.Pack(packId)!;
            ActiveDownloadStage = "Downloading " + packId;
            await DownloadFileAsync(pack.File, pack.Sha256, ModelPath(packId), 0.05, 0.97, token);
            InstalledPacks.Add(packId);
            RefreshInstalled();
            ActiveDownloadProgress = 1;
            ActiveDownloadPack = null;
            ActiveDownloadStage = null;
            Notify();
            if (SelectedPack?.Id == packId)
            {
                PrepareEngine();
            }
        }
        catch (OperationCanceledException)
        {
            DownloadError = "Download cancelled.";
            DownloadErrorPack = packId;
            ActiveDownloadPack = null;
            ActiveDownloadStage = null;
            Notify();
        }
        catch (Exception ex)
        {
            DownloadError = ex.Message;
            DownloadErrorPack = packId;
            ActiveDownloadPack = null;
            ActiveDownloadStage = null;
            Notify();
        }
    }

    private async Task EnsureAssetAsync(string id, double from, double to, CancellationToken token)
    {
        if (Catalog?.Asset(id) is not { } asset) return;
        if (File.Exists(AssetPath(id))) return;
        ActiveDownloadStage = "Downloading " + (id == "vad" ? "voice activity model" : "paragraph model");
        Notify();
        await DownloadFileAsync(asset.File, asset.Sha256, AssetPath(id), from, to, token);
    }

    private async Task DownloadFileAsync(string file, string sha256, string outputPath, double from, double to, CancellationToken token)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(outputPath)!);
        var candidates = DownloadSources.Candidates(
            Catalog?.GithubBase,
            Catalog?.HuggingFaceBase,
            file,
            sha256);

        string? lastError = null;
        foreach (var source in candidates)
        {
            token.ThrowIfCancellationRequested();
            // Keep a separate partial file per host: GitHub and Hugging Face
            // gzip bytes differ, so resuming one with the other's byte range
            // would corrupt the archive.
            var hostSuffix = source.Name == "GitHub" ? "github" : "hf";
            var archive = outputPath + "." + hostSuffix + ".part";
            try
            {
                ActiveDownloadStage = $"Downloading {file}";
                Notify();
                await DownloadWithResumeAsync(source.Url, archive, fraction =>
                {
                    ActiveDownloadProgress = from + (to - from) * Math.Clamp(fraction, 0, 1);
                    NotifyThrottled();
                }, token);

                ActiveDownloadStage = $"Verifying {file}";
                ActiveDownloadProgress = Math.Max(ActiveDownloadProgress, to);
                Notify();

                string expectedSha = source.Sha256;
                var result = await Task.Run(() => FutterCore.PrepareAsset(archive, outputPath, expectedSha), token);
                if (!result.Ok)
                {
                    if (File.Exists(archive)) File.Delete(archive);
                    throw new InvalidOperationException(result.Error);
                }
                if (File.Exists(archive)) File.Delete(archive);
                return;
            }
            catch (OperationCanceledException)
            {
                throw;
            }
            catch (Exception ex)
            {
                lastError = ex.Message;
            }
        }
        throw new InvalidOperationException(lastError ?? "Download failed. Check your connection and try again.");
    }

    private async Task DownloadWithResumeAsync(string url, string archive, Action<double> progress, CancellationToken token)
    {
        long existing = File.Exists(archive) ? new FileInfo(archive).Length : 0;
        using var request = new HttpRequestMessage(HttpMethod.Get, url);
        if (existing > 0)
        {
            request.Headers.Range = new RangeHeaderValue(existing, null);
        }
        using var response = await _client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
        if (response.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable)
        {
            if (File.Exists(archive)) File.Delete(archive);
            await DownloadWithResumeAsync(url, archive, progress, token);
            return;
        }
        response.EnsureSuccessStatusCode();
        bool append = existing > 0 && response.StatusCode == HttpStatusCode.PartialContent;
        long total = (response.Content.Headers.ContentLength ?? 0) + (append ? existing : 0);
        await using var input = await response.Content.ReadAsStreamAsync(token);
        await using var output = new FileStream(
            archive,
            append ? FileMode.Append : FileMode.Create,
            FileAccess.Write,
            FileShare.None,
            64 * 1024,
            useAsync: true);
        long received = append ? existing : 0;
        byte[] buffer = new byte[64 * 1024];
        int read;
        while ((read = await input.ReadAsync(buffer.AsMemory(0, buffer.Length), token)) > 0)
        {
            await output.WriteAsync(buffer.AsMemory(0, read), token);
            received += read;
            if (total > 0) progress((double)received / total);
        }
    }

    private void NotifyThrottled()
    {
        var now = DateTime.UtcNow;
        if ((now - _lastProgressNotify).TotalMilliseconds < 100) return;
        _lastProgressNotify = now;
        Notify();
    }

    // MARK: speech engine

    public void PrepareEngine()
    {
        if (SelectedLanguage is not { } language || SelectedPack is not { } pack ||
            !InstalledPacks.Contains(pack.Id) || !AssetsInstalled)
        {
            _engineToken = Guid.NewGuid().ToString("N");
            EngineReady = false;
            EngineError = null;
            Notify();
            return;
        }

        string token = Guid.NewGuid().ToString("N");
        _engineToken = token;
        EngineReady = false;
        EngineError = null;
        Notify();

        _speech.Prepare(
            ModelPath(pack.Id),
            AssetPath("vad"),
            AssetPath("para"),
            language.Code,
            error => PostToUi(() =>
            {
                if (token != _engineToken) return;
                if (error is null)
                {
                    EngineReady = true;
                    EngineError = null;
                }
                else
                {
                    EngineReady = false;
                    EngineError = error;
                }
                Notify();
            }));
    }

    private void Consume(string json)
    {
        try
        {
            using var document = JsonDocument.Parse(json);
            var root = document.RootElement;
            if (!root.TryGetProperty("type", out var typeElement)) return;
            string type = typeElement.GetString() ?? "";
            switch (type)
            {
                case "commit":
                    _committed.AddRange(ParseWords(root, "words"));
                    _partial.Clear();
                    break;
                case "replace":
                    _committed.Clear();
                    _committed.AddRange(ParseWords(root, "words"));
                    _partial.Clear();
                    break;
                case "partial":
                    _partial.Clear();
                    _partial.AddRange(ParseWords(root, "open"));
                    _partial.AddRange(ParseWords(root, "tail"));
                    break;
            }
            LiveWords = BuildDisplayWords();
            Notify();
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"FUtter event: {ex}");
        }
    }

    private static List<CoreWord> ParseWords(JsonElement root, string property)
    {
        var words = new List<CoreWord>();
        if (!root.TryGetProperty(property, out var array) || array.ValueKind != JsonValueKind.Array) return words;
        foreach (var item in array.EnumerateArray())
        {
            words.Add(new CoreWord
            {
                Text = item.TryGetProperty("text", out var t) ? t.GetString() ?? "" : "",
                Join = item.TryGetProperty("join", out var j) && j.ValueKind == JsonValueKind.True,
                Start = item.TryGetProperty("start", out var s) && s.TryGetDouble(out var sv) ? sv : 0,
                End = item.TryGetProperty("end", out var e) && e.TryGetDouble(out var ev) ? ev : 0
            });
        }
        return words;
    }

    private List<DisplayWord> BuildDisplayWords()
    {
        var all = _committed.Concat(_partial).ToList();
        var result = new List<DisplayWord>(all.Count);
        for (int i = 0; i < all.Count; i++)
        {
            result.Add(new DisplayWord { Id = $"{i}-{all[i].Text}", Text = all[i].Text, Join = all[i].Join });
        }
        return result;
    }

    public string JoinedLiveText => Join(_committed.Concat(_partial).ToList());

    private static string Join(List<CoreWord> words)
    {
        var result = "";
        for (int i = 0; i < words.Count; i++)
        {
            if (i == 0) result = words[i].Text;
            else if (words[i].Join) result += words[i].Text;
            else result += " " + words[i].Text;
        }
        return result;
    }

    // MARK: recording

    private void HotkeyPressed(IntPtr target)
    {
        if (IsRecording || OverlayMode == OverlayMode.Processing) return;
        if (IsOwnWindow(target))
        {
            return;
        }
        if (SelectedLanguage is not { } language || SelectedPack is not { } pack ||
            !InstalledPacks.Contains(pack.Id) || !AssetsInstalled)
        {
            ShowNotice("Download a language model in Settings");
            return;
        }
        if (!EngineReady)
        {
            ShowNotice(EngineError ?? "Preparing the model…");
            return;
        }

        _hideCts?.Cancel();
        _committed.Clear();
        _partial.Clear();
        LiveWords = new();
        FinalText = null;
        OverlayNotice = null;
        _targetWindow = target;
        _recordingStarted = DateTimeOffset.Now;
        IsRecording = true;
        OverlayMode = OverlayMode.Listening;
        AudioLevel = 0;
        Notify();
        _speech.Start();
        try
        {
            _audio.Start(MicrophoneId);
            if (!Permissions.Microphone)
            {
                Permissions.Microphone = true;
                Notify();
            }
        }
        catch (Exception)
        {
            IsRecording = false;
            Permissions.Microphone = false;
            OverlayMode = OverlayMode.Hidden;
            OverlayNotice = "Microphone unavailable. Check Windows Privacy › Microphone.";
            Notify();
            ScheduleHide(2.8);
        }
    }

    private void HotkeyReleased()
    {
        if (!IsRecording) return;
        IsRecording = false;
        _audio.Stop();
        AudioLevel = 0;
        OverlayMode = OverlayMode.Processing;
        OverlayNotice = null;
        LiveWords = new();
        Notify();
        _speech.Finish(() => PostToUi(FinalizeUtterance));
    }

    private void FinalizeUtterance()
    {
        string text = JoinedLiveText.Trim();
        double duration = (DateTimeOffset.Now - _recordingStarted).TotalSeconds;
        if (string.IsNullOrWhiteSpace(text))
        {
            OverlayMode = OverlayMode.Hidden;
            OverlayNotice = "No speech detected";
            LiveWords = new();
            Notify();
            ScheduleHide(1.2);
            return;
        }

        FinalText = text;
        var entry = new HistoryEntry
        {
            Text = text,
            LanguageCode = _settings.LanguageCode,
            CreatedAt = DateTimeOffset.Now,
            DurationSeconds = duration
        };
        History.Insert(0, entry);
        while (History.Count > 1000) History.RemoveAt(History.Count - 1);
        SaveHistory();

        SetClipboardText(text);
        var target = _targetWindow;
        if (target != IntPtr.Zero
            && string.Equals(NativeMethods.GetForegroundWindow(), target)
            && NativeMethods.HasKeyboardFocusInSameProcess(target))
        {
            _ = Task.Run(async () =>
            {
                await Task.Delay(100);
                if (NativeMethods.GetForegroundWindow() == target
                    && NativeMethods.HasKeyboardFocusInSameProcess(target))
                {
                    PostToUi(PasteFromClipboard);
                }
            });
        }

        OverlayMode = OverlayMode.Copied;
        OverlayNotice = null;
        Notify();
        ScheduleHide(1.5);
    }

    private void ScheduleHide(double seconds)
    {
        _hideCts?.Cancel();
        var cts = new CancellationTokenSource();
        _hideCts = cts;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(seconds), cts.Token);
                PostToUi(() =>
                {
                    if (IsRecording) return;
                    OverlayMode = OverlayMode.Hidden;
                    OverlayNotice = null;
                    LiveWords = new();
                    Notify();
                });
            }
            catch (OperationCanceledException)
            {
                // A new utterance or notice replaced this hide timer.
            }
        });
    }

    private void ShowNotice(string notice)
    {
        OverlayNotice = notice;
        OverlayMode = OverlayMode.Hidden;
        LiveWords = new();
        Notify();
        ScheduleHide(1.8);
    }

    private void SetClipboardText(string text)
    {
        try
        {
            var package = new DataPackage();
            package.SetText(text);
            Clipboard.SetContent(package);
            Clipboard.Flush();
        }
        catch
        {
            // The transcript remains in History if the clipboard is busy.
        }
    }

    private void PasteFromClipboard()
    {
        try
        {
            keybd_event(0x11, 0, 0, UIntPtr.Zero); // Ctrl down
            keybd_event(0x56, 0, 0, UIntPtr.Zero); // V down
            keybd_event(0x56, 0, 2, UIntPtr.Zero); // V up
            keybd_event(0x11, 0, 2, UIntPtr.Zero); // Ctrl up
        }
        catch
        {
            // The text is already copied; manual pasting is always available.
        }
    }

    private static void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra)
    {
        NativeMethods.keybd_event(vk, scan, flags, extra);
    }

    private bool IsOwnWindow(IntPtr hwnd)
    {
        if (hwnd == IntPtr.Zero) return false;
        NativeMethods.GetWindowThreadProcessId(hwnd, out uint pid);
        return pid == (uint)Environment.ProcessId;
    }

    public void CopyHistory(HistoryEntry entry)
    {
        SetClipboardText(entry.Text);
        CopiedHistoryId = entry.Id;
        Notify();
        _ = Task.Run(async () =>
        {
            await Task.Delay(1400);
            PostToUi(() =>
            {
                if (CopiedHistoryId == entry.Id)
                {
                    CopiedHistoryId = null;
                    Notify();
                }
            });
        });
    }

    public void DeleteHistory(HistoryEntry entry)
    {
        History.Remove(entry);
        SaveHistory();
        Notify();
    }

    public void ClearHistory()
    {
        History.Clear();
        SaveHistory();
        Notify();
    }

    public void RevealModelsFolder()
    {
        try
        {
            System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo
            {
                FileName = ModelsDirectory,
                UseShellExecute = true
            });
        }
        catch
        {
            // Explorer may be unavailable in a restricted session.
        }
    }

    private void Notify()
    {
        if (_dispatcher.HasThreadAccess)
        {
            StateChanged?.Invoke();
        }
        else
        {
            _dispatcher.TryEnqueue(() => StateChanged?.Invoke());
        }
    }

    private void PostToUi(Action action)
    {
        if (_dispatcher.HasThreadAccess)
        {
            action();
        }
        else
        {
            _dispatcher.TryEnqueue(() => action());
        }
    }

    private sealed class CoreWord
    {
        public string Text { get; set; } = "";
        public bool Join { get; set; }
        public double Start { get; set; }
        public double End { get; set; }
    }
}
