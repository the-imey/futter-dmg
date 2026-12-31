using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace FUtter;

public partial class App : Application
{
    public static App? Instance { get; private set; }
    public AppModel Model { get; private set; } = null!;

    private OverlayWindow? _overlay;
    private TrayIcon? _tray;
    private MainWindow? _main;
    private OnboardingWindow? _onboarding;
    private Mutex? _instanceMutex;
    private EventWaitHandle? _showEvent;
    private CancellationTokenSource? _listenerCts;
    private string _lastTip = "";

    public App()
    {
        InitializeComponent();
        Instance = this;
    }

    private static void SelfTestMark(string message)
    {
        try
        {
            File.AppendAllText(Path.Combine(Path.GetTempPath(), "futter-selftest.log"), message + "\n");
        }
        catch
        {
            // Logging is only a CI diagnostic aid.
        }
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var dispatcher = DispatcherQueue.GetForCurrentThread();
        var arguments = Environment.GetCommandLineArgs();
        bool uiSelfTest = arguments.Contains("--ui-selftest", StringComparer.OrdinalIgnoreCase);
        if (uiSelfTest)
        {
            try { File.Delete(Path.Combine(Path.GetTempPath(), "futter-selftest.log")); } catch { }
            SelfTestMark("start");
        }
        if (!ClaimSingleInstance(dispatcher))
        {
            Environment.Exit(0);
            return;
        }
        if (uiSelfTest) SelfTestMark("instance");

        Ui.RegisterFonts();
        if (uiSelfTest) SelfTestMark("fonts" + (Ui.PersianFontLoaded ? ":ok" : ":missing"));
        Model = new AppModel(dispatcher);
        if (uiSelfTest) SelfTestMark("model");
        Model.Bootstrap();
        if (uiSelfTest) SelfTestMark("bootstrap");

        _overlay = new OverlayWindow(Model);
        if (uiSelfTest) SelfTestMark("overlay");
        if (uiSelfTest)
        {
            _overlay.RunSelfTest();
            SelfTestMark("overlay-renderer");
        }
        _lastTip = TipText();
        _tray = new TrayIcon(
            _overlay.Hwnd,
            _lastTip,
            ShowMain,
            ShowOnboarding,
            Quit,
            () => "Language: " + Model.LanguageDisplayName,
            () => Model.TrayStatus);
        if (uiSelfTest) SelfTestMark("tray");
        Model.StateChanged += () =>
        {
            string tip = TipText();
            if (tip != _lastTip)
            {
                _lastTip = tip;
                _tray?.UpdateTip(tip);
            }
        };
        Model.OnboardingCompleted += () =>
        {
            _onboarding?.Close();
            _onboarding = null;
            ShowMain();
        };

        if (uiSelfTest && !Ui.PersianFontLoaded)
        {
            throw new InvalidOperationException("Yekan Bakh font was not registered.");
        }
        if (uiSelfTest)
        {
            // CI opens both window types so broken constructors or XAML fail
            // the launch check instead of only checking that a process exists.
            SelfTestMark("main:start");
            ShowMain();
            SelfTestMark("main:done");
            SelfTestMark("onboarding:start");
            ShowOnboarding();
            SelfTestMark("onboarding:done");
            var timer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
            timer.Tick += (_, _) =>
            {
                timer.Stop();
                SelfTestMark("quit");
                Quit();
            };
            timer.Start();
            return;
        }

        bool background = arguments.Contains("--background", StringComparer.OrdinalIgnoreCase);
        if (!Model.OnboardingDone)
        {
            ShowOnboarding();
        }
        else if (!background)
        {
            ShowMain();
        }
    }

    private string TipText() => $"FUtter — hold {Model.Shortcut.DisplayName} to dictate";

    private bool ClaimSingleInstance(DispatcherQueue dispatcher)
    {
        bool created;
        _instanceMutex = new Mutex(true, @"Local\FUtterSingleInstance", out created);
        if (!created)
        {
            using var existing = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\FUtterShowWindow");
            existing.Set();
            _instanceMutex.Dispose();
            _instanceMutex = null;
            return false;
        }

        var showEvent = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\FUtterShowWindow");
        _showEvent = showEvent;
        _listenerCts = new CancellationTokenSource();
        var tokenHandle = _listenerCts.Token.WaitHandle;
        var thread = new Thread(() =>
        {
            while (true)
            {
                int index = WaitHandle.WaitAny(new WaitHandle[] { showEvent, tokenHandle });
                if (index == 0)
                {
                    dispatcher.TryEnqueue(ShowMain);
                }
                else
                {
                    break;
                }
            }
        })
        {
            IsBackground = true,
            Name = "FUtter single-instance listener"
        };
        thread.Start();
        return true;
    }

    public void ShowMain()
    {
        if (_main is not null)
        {
            _main.Activate();
            return;
        }
        _main = new MainWindow(Model);
        _main.Closed += (_, _) =>
        {
            _main?.Dispose();
            _main = null;
        };
        _main.Activate();
    }

    public void ShowOnboarding()
    {
        if (_onboarding is not null)
        {
            _onboarding.Activate();
            return;
        }
        _onboarding = new OnboardingWindow(Model);
        _onboarding.Closed += (_, _) =>
        {
            _onboarding?.Dispose();
            _onboarding = null;
        };
        _onboarding.Activate();
    }

    public void Quit()
    {
        _listenerCts?.Cancel();
        _showEvent?.Dispose();
        _showEvent = null;
        _listenerCts?.Dispose();
        _listenerCts = null;
        try { _instanceMutex?.ReleaseMutex(); } catch { }
        _instanceMutex?.Dispose();
        _instanceMutex = null;

        _tray?.Dispose();
        _tray = null;
        _overlay?.Dispose();
        _overlay = null;
        _main?.Close();
        _onboarding?.Close();
        Ui.UnregisterFonts();
        Exit();
    }
}
