using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;

namespace FUtter;

public sealed class OnboardingWindow : Window
{
    private readonly AppModel _model;
    private readonly Grid _root;
    private readonly ContentControl _stepHost = new();
    private readonly ContentControl _downloadHost = new();
    private readonly Grid _footer = new();
    private readonly Button _skipButton;
    private readonly List<CatalogLanguage> _languageList = new();

    private int _step;
    private string _lastSignature = "";
    private bool _updatingLanguage;
    private bool _updatingShortcut;

    public OnboardingWindow(AppModel model)
    {
        _model = model;
        Title = "Welcome to FUtter";

        _root = new Grid
        {
            Padding = new Thickness(34, 22, 34, 26),
            RowSpacing = 14
        };
        Ui.PrepareLightRoot(_root);
        Ui.ApplyLightTitleBar(this);
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var header = new Grid { ColumnSpacing = 12 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var brand = Ui.Column(0);
        brand.Children.Add(Ui.Text("FUtter", 19, 700, Ui.Ink, false, Ui.UiFont));
        brand.Children.Add(Ui.Text("Offline dictation", 12, 500, Ui.InkSoft));
        Grid.SetColumn(brand, 0);
        header.Children.Add(brand);

        _skipButton = Ui.SecondaryButton("Skip this step", (_, _) => OnSkip(), true);
        Grid.SetColumn(_skipButton, 2);
        header.Children.Add(_skipButton);
        Grid.SetRow(header, 0);
        _root.Children.Add(header);

        var scroll = new ScrollViewer
        {
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Content = _stepHost,
            Padding = new Thickness(0, 10, 0, 6)
        };
        Grid.SetRow(scroll, 1);
        _root.Children.Add(scroll);

        Grid.SetRow(_downloadHost, 2);
        _root.Children.Add(_downloadHost);

        Grid.SetRow(_footer, 3);
        _root.Children.Add(_footer);

        Content = _root;
        _model.StateChanged += OnModelChanged;

        if (_model.Catalog is not null)
        {
            _languageList.AddRange(_model.Catalog.SortedLanguages());
        }

        SizeAndCenter(920, 720);
        Refresh(force: true);
    }

    private void SizeAndCenter(int width, int height)
    {
        AppWindow.Resize(new SizeInt32(width, height));
        var work = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        int x = work.X + Math.Max(0, (work.Width - width) / 2);
        int y = work.Y + Math.Max(0, (work.Height - height) / 2);
        AppWindow.Move(new PointInt32(x, y));
    }

    private string Signature()
    {
        return string.Join("|",
            _step,
            _model.LanguageCode,
            _model.SelectedPackInstalled,
            _model.AssetsInstalled,
            _model.ActiveDownloadPack ?? "",
            _model.DownloadError ?? "",
            _model.DownloadErrorPack ?? "",
            _model.EngineReady,
            _model.EngineError ?? "",
            _model.Shortcut.Id,
            _model.Permissions.Microphone);
    }

    private void OnModelChanged()
    {
        Refresh(force: false);
    }

    private void Refresh(bool force)
    {
        string signature = Signature();
        if (force || signature != _lastSignature)
        {
            _lastSignature = signature;
            _skipButton.Content = _step == 2 ? "Skip for now" : "Skip this step";
            _stepHost.Content = BuildStep();
            BuildFooter();
        }
        RefreshDownloadHost();
    }

    private UIElement BuildStep()
    {
        return _step switch
        {
            0 => BuildLanguageStep(),
            1 => BuildShortcutStep(),
            _ => BuildPermissionsStep()
        };
    }

    private UIElement StepHeader(string title, string subtitle)
    {
        var stack = Ui.Column(6);
        stack.Children.Add(Ui.Text(title, 30, 700, Ui.Ink, true, Ui.UiFont));
        stack.Children.Add(Ui.Text(subtitle, 14, 500, Ui.InkSoft, true));
        return stack;
    }

    private UIElement BuildLanguageStep()
    {
        var content = Ui.Column(18);
        content.Children.Add(StepHeader(
            "Choose your dictation language",
            "Persian and English appear first. Pick any other language from the same list. Download starts only after you press Download."));

        _updatingLanguage = true;
        var combo = new ComboBox
        {
            Width = 430,
            HorizontalAlignment = HorizontalAlignment.Left,
            RequestedTheme = ElementTheme.Light,
            ItemsSource = _languageList.Select(l => $"{l.Name} — {l.NativeName}").ToList(),
            SelectedIndex = _languageList.FindIndex(l => l.Code == _model.LanguageCode)
        };
        combo.SelectionChanged += (_, _) =>
        {
            if (_updatingLanguage) return;
            int index = combo.SelectedIndex;
            if (index >= 0 && index < _languageList.Count)
            {
                _model.SelectLanguage(_languageList[index].Code);
            }
        };
        content.Children.Add(combo);
        _updatingLanguage = false;

        if (_model.SelectedLanguage is { } selected && _model.SelectedPack is { } pack)
        {
            var left = Ui.Column(4);
            left.Children.Add(Ui.Text($"{selected.NativeName}  ·  {selected.Name}", 20, selected.Code == "fa" ? 500 : 600, Ui.Ink, false, selected.Code == "fa" ? Ui.PersianFont : Ui.UiFont));
            left.Children.Add(Ui.Text($"Model pack: {PackDisplayName(pack)}", 12, 500, Ui.InkSoft, true));
            left.Children.Add(Ui.Text($"{pack.Size.FileSize()} download · works offline afterwards", 12, 500, Ui.InkSoft, true));
            if (!string.IsNullOrEmpty(_model.EngineError) && _model.SelectedPackInstalled)
            {
                left.Children.Add(Ui.Text(_model.EngineError!, 12, 500, Ui.Error, true));
            }

            var cardGrid = new Grid { ColumnSpacing = 14 };
            cardGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            cardGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(left, 0);
            cardGrid.Children.Add(left);

            FrameworkElement control;
            if (_model.SelectedPackInstalled && _model.AssetsInstalled)
            {
                if (_model.EngineReady)
                {
                    control = Ui.Pill("Ready", dark: true);
                }
                else if (!string.IsNullOrEmpty(_model.EngineError))
                {
                    control = Ui.Pill("Load failed");
                }
                else
                {
                    control = Ui.Pill("Preparing…");
                }
            }
            else if (_model.ActiveDownloadPack == pack.Id)
            {
                var progress = Ui.Column(4);
                progress.Children.Add(Ui.Text($"{_model.ActiveDownloadProgress * 100:0}%", 14, 600, Ui.Ink));
                progress.Children.Add(Ui.Bar(_model.ActiveDownloadProgress));
                control = progress;
            }
            else if (_model.DownloadError != null && _model.DownloadErrorPack == pack.Id)
            {
                control = Ui.SecondaryButton("Retry", async (_, _) => await _model.RetryDownloadAsync(), true);
            }
            else
            {
                var download = Ui.PrimaryButton("Download", async (_, _) => await _model.DownloadSelectedAsync(), true);
                download.IsEnabled = _model.ActiveDownloadPack is null;
                control = download;
            }
            Grid.SetColumn(control, 1);
            cardGrid.Children.Add(control);
            content.Children.Add(Ui.Card(cardGrid, 18, 20));
        }

        content.Children.Add(Ui.Text(
            "A model pack can cover several languages. If you switch to another language in the same pack later, FUtter reuses the downloaded files.",
            12, 500, Ui.InkFaint, true));
        return content;
    }

    private Button LanguageCard(CatalogLanguage language, bool selected)
    {
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var text = Ui.Column(2);
        text.Children.Add(Ui.Text(
            language.NativeName, 24, 600, Ui.Ink, false, language.Code == "fa" ? Ui.PersianFont : Ui.UiFont));
        text.Children.Add(Ui.Text(language.Name, 12, 500, Ui.InkSoft));
        Grid.SetColumn(text, 0);
        grid.Children.Add(text);
        var check = Ui.Text(selected ? "●" : "○", 18, 600, selected ? Ui.Ink : Ui.InkFaint);
        Grid.SetColumn(check, 1);
        grid.Children.Add(check);

        var button = new Button
        {
            Content = grid,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(selected ? (byte)245 : (byte)230, 255, 255, 255)),
            BorderBrush = new SolidColorBrush(Windows.UI.Color.FromArgb(selected ? (byte)170 : (byte)35, 0, 0, 0)),
            BorderThickness = new Thickness(selected ? 1.5 : 1),
            CornerRadius = new CornerRadius(20),
            Padding = new Thickness(18, 16, 18, 16)
        };
        if (Ui.ButtonStyle is not null) button.Style = Ui.ButtonStyle;
        button.Click += (_, _) => _model.SelectLanguage(language.Code);
        return button;
    }

    private UIElement BuildShortcutStep()
    {
        var content = Ui.Column(18);
        content.Children.Add(StepHeader(
            "Pick your push-to-talk shortcut",
            "Hold the shortcut, speak, then release. Release finalises the text, copies it, and pastes it into the field that was focused before."));

        var card = Ui.Column(12);
        card.Children.Add(Ui.Text("Shortcut", 12, 600, Ui.InkSoft));
        var shortcuts = WindowsShortcut.All;
        _updatingShortcut = true;
        var combo = new ComboBox
        {
            Width = 280,
            HorizontalAlignment = HorizontalAlignment.Left,
            RequestedTheme = ElementTheme.Light,
            ItemsSource = shortcuts.Select(s => s.DisplayName).ToList(),
            SelectedIndex = Array.FindIndex(shortcuts, s => s.Id == _model.Shortcut.Id)
        };
        combo.SelectionChanged += (_, _) =>
        {
            if (_updatingShortcut) return;
            int index = combo.SelectedIndex;
            if (index >= 0 && index < shortcuts.Length)
            {
                _model.SetShortcut(shortcuts[index]);
            }
        };
        card.Children.Add(combo);
        _updatingShortcut = false;
        card.Children.Add(Ui.Text(
            "Default: Ctrl. Modifier-only shortcuts work anywhere; the combo shortcuts are useful if you use Ctrl for other commands.",
            12, 500, Ui.InkSoft, true));
        content.Children.Add(Ui.Card(card, 20, 20));

        content.Children.Add(Ui.Text(
            "Windows handles the shortcut locally; no global-hotkey permission is required. On the next step you can test your microphone.",
            12, 500, Ui.InkSoft, true));
        return content;
    }

    private UIElement BuildPermissionsStep()
    {
        var content = Ui.Column(16);
        content.Children.Add(StepHeader(
            "Give FUtter the access it needs",
            "On Windows, the microphone privacy setting is the only system permission FUtter needs. FUtter never records your screen or sends audio anywhere."));

        content.Children.Add(PermissionCard(
            "\uE720",
            "Microphone",
            "Needed to capture your voice for on-device dictation. Windows controls desktop microphone access in Settings › Privacy & security › Microphone.",
            _model.Permissions.Microphone,
            new List<UIElement>
            {
                Ui.SecondaryButton("Open Settings", (_, _) => _model.OpenMicrophoneSettings(), true)
            }));

        content.Children.Add(Ui.Text(
            _model.Permissions.Microphone
                ? "A microphone is available. FUtter can run from the system tray and use the shortcut without another system permission."
                : "No microphone was found. Open Windows Settings › Privacy & security › Microphone, then reopen FUtter.",
            12, 500, Ui.InkSoft, true));
        return content;
    }

    private Border PermissionCard(string glyph, string title, string detail, bool granted, List<UIElement> actions)
    {
        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var icon = new Border
        {
            Width = 38,
            Height = 38,
            CornerRadius = new CornerRadius(12),
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(180, 255, 255, 255)),
            BorderBrush = Ui.CardStroke,
            BorderThickness = new Thickness(1),
            Child = new FontIcon
            {
                Glyph = glyph,
                FontSize = 17,
                Foreground = Ui.Ink,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center
            }
        };
        Grid.SetColumn(icon, 0);
        grid.Children.Add(icon);

        var text = Ui.Column(3);
        text.Children.Add(Ui.Text(title, 14, 600));
        text.Children.Add(Ui.Text(detail, 12, 500, Ui.InkSoft, true));
        Grid.SetColumn(text, 1);
        grid.Children.Add(text);

        var right = Ui.Row(6);
        right.VerticalAlignment = VerticalAlignment.Center;
        var statusPill = Ui.Pill(granted ? "Ready" : "Needs access", dark: granted);
        statusPill.Height = 32;
        right.Children.Add(statusPill);
        foreach (var action in actions) right.Children.Add(action);
        Grid.SetColumn(right, 2);
        grid.Children.Add(right);

        return Ui.Card(grid, 14, 18, new SolidColorBrush(Windows.UI.Color.FromArgb(255, 255, 255, 255)));
    }

    private void BuildFooter()
    {
        _footer.Children.Clear();
        _footer.ColumnDefinitions.Clear();
        _footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        _footer.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        if (_step > 0)
        {
            var back = Ui.SecondaryButton("Back", (_, _) =>
            {
                _step--;
                Refresh(force: true);
            });
            Grid.SetColumn(back, 0);
            _footer.Children.Add(back);
        }

        string primaryText = _step < 2
            ? "Continue"
            : (_model.Permissions.AllGranted ? "Finish setup" : "Finish anyway");
        var primary = Ui.PrimaryButton(primaryText, (_, _) => OnContinue());
        Grid.SetColumn(primary, 2);
        _footer.Children.Add(primary);
    }

    private void RefreshDownloadHost()
    {
        if (_model.ActiveDownloadPack is { } packId)
        {
            var pack = _model.Catalog?.Pack(packId);
            var stack = Ui.Column(8);
            var top = Ui.Row(10);
            top.Children.Add(Ui.Text($"Downloading {(pack is null ? packId : PackDisplayName(pack))}", 13, 600, Ui.Ink, true));
            var percent = Ui.Text($"{_model.ActiveDownloadProgress * 100:0}%", 13, 600, Ui.Ink);
            top.Children.Add(percent);
            stack.Children.Add(top);
            stack.Children.Add(Ui.Bar(_model.ActiveDownloadProgress));
            stack.Children.Add(Ui.Text(
                string.IsNullOrEmpty(_model.ActiveDownloadStage)
                    ? "Keep FUtter open or in the tray. You can continue setup while the model downloads."
                    : $"{_model.ActiveDownloadStage}. You can continue setup while it downloads.",
                11, 500, Ui.InkSoft, true));
            _downloadHost.Content = Ui.Card(stack, 14, 18);
            return;
        }

        if (!string.IsNullOrEmpty(_model.DownloadError))
        {
            var grid = new Grid { ColumnSpacing = 10 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var text = Ui.Column(2);
            text.Children.Add(Ui.Text("Model download failed", 13, 600));
            text.Children.Add(Ui.Text(_model.DownloadError!, 11, 500, Ui.InkSoft, true));
            Grid.SetColumn(text, 0);
            grid.Children.Add(text);
            var actions = Ui.Row(6);
            if (_model.DownloadErrorPack != null)
            {
                actions.Children.Add(Ui.PrimaryButton("Retry", async (_, _) => await _model.RetryDownloadAsync(), true));
            }
            actions.Children.Add(Ui.SecondaryButton("Dismiss", (_, _) => _model.DismissDownloadError(), true));
            Grid.SetColumn(actions, 1);
            grid.Children.Add(actions);
            _downloadHost.Content = Ui.Card(grid, 14, 18);
            return;
        }

        _downloadHost.Content = null;
    }

    private string PackDisplayName(ModelPack pack)
    {
        var names = pack.Languages.Select(code => _model.Catalog?.Language(code)?.Name ?? code);
        return string.Join(", ", names);
    }

    private void OnSkip()
    {
        if (_step < 2)
        {
            _step++;
            Refresh(force: true);
        }
        else
        {
            _model.CompleteOnboarding();
        }
    }

    private void OnContinue()
    {
        if (_step < 2)
        {
            _step++;
            Refresh(force: true);
        }
        else
        {
            _model.CompleteOnboarding();
        }
    }

    public void Dispose()
    {
        _model.StateChanged -= OnModelChanged;
    }
}
