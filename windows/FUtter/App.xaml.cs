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

    public App()
    {
        InitializeComponent();
        Instance = this;
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Ui.RegisterFonts();
        var dispatcher = DispatcherQueue.GetForCurrentThread();
        Model = new AppModel(dispatcher);
        Model.Bootstrap();

        _overlay = new OverlayWindow(Model);
        _tray = new TrayIcon(_overlay.Hwnd, ShowMain, ShowOnboarding, Quit);
        Model.OnboardingCompleted += () =>
        {
            _onboarding?.Close();
            _onboarding = null;
            ShowMain();
        };

        if (!Model.OnboardingDone)
        {
            ShowOnboarding();
        }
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
        _tray?.Dispose();
        _tray = null;
        _overlay?.Dispose();
        _overlay = null;
        _main?.Close();
        _onboarding?.Close();
        Exit();
    }
}
