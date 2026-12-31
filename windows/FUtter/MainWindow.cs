using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;

namespace FUtter;

public sealed class MainWindow : Window
{
    private readonly AppModel _model;
    private readonly Grid _root;
    private readonly Border _sidebar;
    private readonly ContentControl _contentHost = new();
    private readonly ContentControl _downloadHost = new();
    private readonly List<CatalogLanguage> _languageList = new();
    private readonly WindowsShortcut[] _shortcuts = WindowsShortcut.All;

    private string _tab = "history";
    private string _lastSignature = "";
    private bool _updatingSelections;
    private bool _updatingToggle;

    public MainWindow(AppModel model)
    {
        _model = model;
        Title = "FUtter";

        _root = new Grid();
        Ui.PrepareLightRoot(_root);
        Ui.ApplyLightTitleBar(this);
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(154) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1) });
        _root.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

        _sidebar = new Border
        {
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(110, 255, 255, 255)),
            BorderBrush = Ui.CardStroke,
            BorderThickness = new Thickness(0, 0, 1, 0)
        };
        Grid.SetColumn(_sidebar, 0);
        _root.Children.Add(_sidebar);

        var contentColumn = new Grid();
        contentColumn.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        contentColumn.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _downloadHost.Margin = new Thickness(32, 18, 32, 0);
        Grid.SetRow(_downloadHost, 0);
        contentColumn.Children.Add(_downloadHost);

        var scroll = new ScrollViewer
        {
            Content = _contentHost,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            Padding = new Thickness(32, 26, 32, 28)
        };
        Grid.SetRow(scroll, 1);
        contentColumn.Children.Add(scroll);
        Grid.SetColumn(contentColumn, 2);
        _root.Children.Add(contentColumn);

        Content = _root;
        _model.StateChanged += OnModelChanged;

        if (_model.Catalog is not null)
        {
            _languageList.AddRange(_model.Catalog.SortedLanguages());
        }

        SizeAndCenter(1060, 700);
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
            _tab,
            _model.LanguageCode,
            _model.History.Count,
            _model.History.FirstOrDefault()?.Id.ToString() ?? "",
            _model.CopiedHistoryId?.ToString() ?? "",
            _model.SelectedPackInstalled,
            _model.AssetsInstalled,
            _model.ActiveDownloadPack ?? "",
            _model.DownloadError ?? "",
            _model.DownloadErrorPack ?? "",
            _model.EngineReady,
            _model.EngineError ?? "",
            _model.Shortcut.Id,
            _model.StartAtLogin,
            _model.Permissions.Microphone,
            _model.MicrophoneId ?? "",
            _model.SettingsError ?? "");
    }

    private void OnModelChanged()
    {
        Refresh(force: false);
    }

    private void Refresh(bool force)
    {
        _downloadHost.Content = _model.ActiveDownloadPack != null || _model.DownloadError != null
            ? DownloadCard()
            : null;
        string signature = Signature();
        if (!force && signature == _lastSignature) return;
        _lastSignature = signature;
        BuildSidebar();
        if (_tab == "settings")
        {
            _model.RefreshMicrophones();
        }
        _contentHost.Content = _tab == "history" ? BuildHistory() : BuildSettings();
    }

    private void BuildSidebar()
    {
        var grid = new Grid { Padding = new Thickness(12, 22, 12, 18), RowSpacing = 14 };
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var top = Ui.Column(18);
        var brand = Ui.Column(1);
        brand.Children.Add(Ui.Text("FUtter", 19, 700, Ui.Ink, false, Ui.UiFont));
        brand.Children.Add(Ui.Text("Offline dictation", 11, 500, Ui.InkSoft));
        top.Children.Add(brand);

        var nav = Ui.Column(6);
        nav.Children.Add(NavButton("History", "clock", "history"));
        nav.Children.Add(NavButton("Settings", "sliders-horizontal", "settings"));
        top.Children.Add(nav);
        Grid.SetRow(top, 0);
        grid.Children.Add(top);

        var status = Ui.Column(6);
        var statusLine = Ui.Row(7);
        statusLine.Children.Add(new Border
        {
            Width = 7,
            Height = 7,
            CornerRadius = new CornerRadius(4),
            Background = _model.SelectedLanguageReady ? Ui.Ink : new SolidColorBrush(Windows.UI.Color.FromArgb(90, 0, 0, 0))
        });
        statusLine.Children.Add(Ui.Text(
            _model.SelectedLanguageReady ? "Ready" : (_model.ActiveDownloadPack != null ? "Downloading" : "Model needed"),
            11.5, 600));
        status.Children.Add(statusLine);
        status.Children.Add(Ui.Text(_model.SelectedLanguage?.Name ?? _model.LanguageCode, 12, 500, Ui.InkSoft));
        status.Children.Add(Ui.Text($"Hold {_model.Shortcut.DisplayName}", 11, 500, Ui.InkSoft));
        var statusCard = Ui.Card(status, 12, 16);
        Grid.SetRow(statusCard, 2);
        grid.Children.Add(statusCard);

        _sidebar.Child = grid;
    }

    private Button NavButton(string title, string iconName, string tab)
    {
        bool selected = _tab == tab;
        var row = Ui.Row(8);
        row.Children.Add(PixelIcon.Create(iconName, 14, selected ? Ui.White : Ui.InkSoft));
        row.Children.Add(Ui.Text(title, 13.5, 600, selected ? Ui.White : Ui.InkSoft));
        var button = new Button
        {
            Content = row,
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Left,
            Background = selected ? Ui.Ink : new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            CornerRadius = new CornerRadius(13),
            Padding = new Thickness(12, 9, 12, 9)
        };
        if (Ui.ButtonStyle is not null) button.Style = Ui.ButtonStyle;
        button.Click += (_, _) =>
        {
            _tab = tab;
            Refresh(force: true);
        };
        return button;
    }

    private UIElement BuildHistory()
    {
        var content = Ui.Column(16);
        var header = new Grid { ColumnSpacing = 12 };
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        header.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var titleStack = Ui.Column(4);
        titleStack.Children.Add(Ui.Text("History", 30, 700, Ui.Ink, false, Ui.UiFont));
        titleStack.Children.Add(Ui.Text(
            $"{_model.History.Count} transcript{(_model.History.Count == 1 ? "" : "s")} · click any card to copy",
            13, 500, Ui.InkSoft));
        Grid.SetColumn(titleStack, 0);
        header.Children.Add(titleStack);
        if (_model.History.Count > 0)
        {
            var clear = Ui.SecondaryButton("Clear History", async (_, _) =>
            {
                var dialog = new ContentDialog
                {
                    Title = "Clear all transcripts?",
                    Content = "This removes every saved transcript from this PC. It cannot be undone.",
                    PrimaryButtonText = "Clear",
                    CloseButtonText = "Cancel",
                    DefaultButton = ContentDialogButton.Close,
                    RequestedTheme = ElementTheme.Light,
                    XamlRoot = _root.XamlRoot
                };
                var result = await dialog.ShowAsync();
                if (result == ContentDialogResult.Primary)
                {
                    _model.ClearHistory();
                }
            }, true);
            Grid.SetColumn(clear, 1);
            header.Children.Add(clear);
        }
        content.Children.Add(header);

        if (_model.History.Count == 0)
        {
            var empty = Ui.Column(10);
            empty.HorizontalAlignment = HorizontalAlignment.Center;
            empty.VerticalAlignment = VerticalAlignment.Center;
            empty.Padding = new Thickness(0, 90, 0, 90);
            empty.Children.Add(PixelIcon.Create("audio-waveform", 44, Ui.InkFaint));
            empty.Children.Add(Ui.Text("Nothing dictated yet", 19, 600, Ui.Ink, false, Ui.UiFont));
            empty.Children.Add(Ui.Text(
                $"Hold {_model.Shortcut.DisplayName}, speak, then release.\nYour transcript appears here and is copied automatically.",
                13, 500, Ui.InkSoft, true));
            content.Children.Add(empty);
        }
        else
        {
            foreach (var entry in _model.History)
            {
                content.Children.Add(HistoryCard(entry));
            }
        }
        return content;
    }

    private UIElement HistoryCard(HistoryEntry entry)
    {
        bool copied = _model.CopiedHistoryId == entry.Id;
        bool rtl = entry.LanguageCode is "fa" or "ar" or "ur" or "he";
        var stack = Ui.Column(9);

        var top = Ui.Row(8);
        top.Children.Add(Ui.Pill(_model.Catalog?.Language(entry.LanguageCode)?.Name ?? entry.LanguageCode));
        top.Children.Add(Ui.Text(entry.CreatedAt.ToLocalTime().ToString("MMM d, HH:mm"), 11, 500, Ui.InkSoft));
        if (entry.DurationSeconds > 0)
        {
            top.Children.Add(Ui.Text($"· {entry.DurationSeconds:0.0} s", 11, 500, Ui.InkFaint));
        }
        top.Children.Add(PixelIcon.Create(copied ? "check" : "copy", 14, copied ? Ui.Success : Ui.InkFaint));
        stack.Children.Add(top);

        stack.Children.Add(new TextBlock
        {
            Text = entry.Text,
            FontFamily = entry.LanguageCode is "fa" or "ur" ? Ui.PersianFont : Ui.UiTextFont,
            FontSize = entry.LanguageCode is "fa" or "ur" ? 17 : 15,
            FontWeight = new Windows.UI.Text.FontWeight { Weight = (entry.LanguageCode is "fa" or "ur") ? (ushort)400 : (ushort)500 },
            Foreground = Ui.Ink,
            TextWrapping = TextWrapping.Wrap,
            TextAlignment = rtl ? TextAlignment.Right : TextAlignment.Left,
            MaxLines = 6,
            TextTrimming = TextTrimming.CharacterEllipsis
        });

        var button = new Button
        {
            Content = Ui.Card(stack, 16, 18, new SolidColorBrush(Windows.UI.Color.FromArgb(copied ? (byte)245 : (byte)225, 255, 255, 255))),
            HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0),
            Padding = new Thickness(0)
        };
        if (Ui.ButtonStyle is not null) button.Style = Ui.ButtonStyle;
        button.Click += (_, _) => _model.CopyHistory(entry);
        var flyout = new MenuFlyout();
        var copyItem = new MenuFlyoutItem { Text = "Copy" };
        copyItem.Click += (_, _) => _model.CopyHistory(entry);
        var deleteItem = new MenuFlyoutItem { Text = "Delete" };
        deleteItem.Click += (_, _) => _model.DeleteHistory(entry);
        flyout.Items.Add(copyItem);
        flyout.Items.Add(deleteItem);
        button.ContextFlyout = flyout;
        return button;
    }

    private UIElement BuildSettings()
    {
        var content = Ui.Column(16);
        var title = Ui.Column(4);
        title.Children.Add(Ui.Text("Settings", 30, 700, Ui.Ink, false, Ui.UiFont));
        title.Children.Add(Ui.Text("Language, shortcut, startup and system access", 13, 500, Ui.InkSoft));
        content.Children.Add(title);

        content.Children.Add(SettingsSection("Language & model", BuildLanguageSettings()));
        content.Children.Add(SettingsSection("Shortcut", BuildShortcutSettings()));
        content.Children.Add(SettingsSection("General", BuildGeneralSettings()));
        content.Children.Add(SettingsSection("System access", BuildPermissionsSettings()));
        content.Children.Add(SettingsSection("Storage", BuildStorageSettings()));
        content.Children.Add(SettingsSection("About", BuildAboutSettings()));
        return content;
    }

    private UIElement SettingsSection(string title, UIElement child)
    {
        var stack = Ui.Column(12);
        stack.Children.Add(Ui.Text(title.ToUpperInvariant(), 11, 700, Ui.InkSoft));
        stack.Children.Add(child);
        return Ui.Card(stack, 18, 20);
    }

    private UIElement BuildLanguageSettings()
    {
        var stack = Ui.Column(12);
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var label = Ui.Column(3);
        label.Children.Add(Ui.Text("Dictation language", 14, 600));
        label.Children.Add(Ui.Text("One model pack can contain several languages.", 12, 500, Ui.InkSoft));
        Grid.SetColumn(label, 0);
        row.Children.Add(label);

        _updatingSelections = true;
        var combo = new ComboBox
        {
            Width = 260,
            RequestedTheme = ElementTheme.Light,
            ItemsSource = _languageList.Select(l => $"{l.Name} — {l.NativeName}").ToList(),
            SelectedIndex = _languageList.FindIndex(l => l.Code == _model.LanguageCode)
        };
        combo.SelectionChanged += (_, _) =>
        {
            if (_updatingSelections) return;
            int index = combo.SelectedIndex;
            if (index >= 0 && index < _languageList.Count) _model.SelectLanguage(_languageList[index].Code);
        };
        Grid.SetColumn(combo, 1);
        row.Children.Add(combo);
        _updatingSelections = false;
        stack.Children.Add(row);

        if (_model.SelectedLanguage is { } language && _model.SelectedPack is { } pack)
        {
            var packGrid = new Grid { ColumnSpacing = 12 };
            packGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            packGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var info = Ui.Column(3);
            info.Children.Add(Ui.Text($"{language.Name} · {language.NativeName}", 14, 600));
            info.Children.Add(Ui.Text($"{PackDisplayName(pack)} · {pack.Size.FileSize()}", 12, 500, Ui.InkSoft, true));
            if (!string.IsNullOrEmpty(_model.EngineError) && _model.SelectedPackInstalled)
            {
                info.Children.Add(Ui.Text(_model.EngineError!, 11, 500, Ui.Error, true));
            }
            Grid.SetColumn(info, 0);
            packGrid.Children.Add(info);

            FrameworkElement control;
            if (_model.SelectedPackInstalled && _model.AssetsInstalled)
            {
                control = _model.EngineReady ? Ui.Pill("Ready", true) : Ui.Pill(string.IsNullOrEmpty(_model.EngineError) ? "Preparing…" : "Load failed");
            }
            else if (_model.ActiveDownloadPack == pack.Id)
            {
                var progress = Ui.Column(4);
                progress.Children.Add(Ui.Text($"{_model.ActiveDownloadProgress * 100:0}%", 13, 600));
                progress.Children.Add(Ui.Bar(_model.ActiveDownloadProgress));
                control = progress;
            }
            else
            {
                var button = Ui.PrimaryButton("Download model", async (_, _) => await _model.DownloadSelectedAsync(), true);
                button.IsEnabled = _model.ActiveDownloadPack is null;
                control = button;
            }
            Grid.SetColumn(control, 1);
            packGrid.Children.Add(control);
            stack.Children.Add(packGrid);
        }
        return stack;
    }

    private UIElement BuildShortcutSettings()
    {
        var stack = Ui.Column(8);
        _updatingSelections = true;
        var combo = new ComboBox
        {
            Width = 280,
            HorizontalAlignment = HorizontalAlignment.Left,
            RequestedTheme = ElementTheme.Light,
            ItemsSource = _shortcuts.Select(s => s.DisplayName).ToList(),
            SelectedIndex = Array.FindIndex(_shortcuts, s => s.Id == _model.Shortcut.Id)
        };
        combo.SelectionChanged += (_, _) =>
        {
            if (_updatingSelections) return;
            int index = combo.SelectedIndex;
            if (index >= 0 && index < _shortcuts.Length) _model.SetShortcut(_shortcuts[index]);
        };
        stack.Children.Add(combo);
        _updatingSelections = false;
        stack.Children.Add(Ui.Text("Hold the shortcut to talk; release to finish. Default: Ctrl.", 12, 500, Ui.InkSoft, true));
        return stack;
    }

    private UIElement BuildGeneralSettings()
    {
        var stack = Ui.Column(8);
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var text = Ui.Column(3);
        text.Children.Add(Ui.Text("Start at login", 14, 600));
        text.Children.Add(Ui.Text("Keep FUtter available in the system tray after you sign in.", 12, 500, Ui.InkSoft, true));
        Grid.SetColumn(text, 0);
        row.Children.Add(text);
        _updatingToggle = true;
        var toggle = new ToggleSwitch
        {
            IsOn = _model.StartAtLogin,
            OnContent = "",
            OffContent = "",
            RequestedTheme = ElementTheme.Light,
            MinWidth = 0,
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Center
        };
        toggle.Toggled += (_, _) =>
        {
            if (_updatingToggle) return;
            _model.SetStartAtLogin(toggle.IsOn);
        };
        Grid.SetColumn(toggle, 1);
        row.Children.Add(toggle);
        _updatingToggle = false;
        stack.Children.Add(row);
        if (!string.IsNullOrEmpty(_model.SettingsError))
        {
            stack.Children.Add(Ui.Text(_model.SettingsError!, 11, 500, Ui.Error, true));
        }
        return stack;
    }

    private UIElement BuildPermissionsSettings()
    {
        var stack = Ui.Column(12);
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        var left = Ui.Row(10);
        left.VerticalAlignment = VerticalAlignment.Center;
        left.Children.Add(PixelIcon.Create("mic", 18, Ui.Ink));
        var text = Ui.Column(3);
        text.Children.Add(Ui.Text("Microphone input", 14, 600));
        text.Children.Add(Ui.Text(
            "Choose the microphone FUtter records from. If it is disconnected, the system default is used.",
            12, 500, Ui.InkSoft, true));
        left.Children.Add(text);
        Grid.SetColumn(left, 0);
        row.Children.Add(left);

        var choices = new List<string> { "System default" };
        choices.AddRange(_model.Microphones.Select(device => device.Name));
        int selectedIndex = 0;
        if (_model.MicrophoneId is { } selectedId)
        {
            int found = _model.Microphones.FindIndex(device => device.Id == selectedId);
            if (found >= 0) selectedIndex = found + 1;
        }
        _updatingSelections = true;
        var combo = new ComboBox
        {
            Width = 240,
            RequestedTheme = ElementTheme.Light,
            ItemsSource = choices,
            SelectedIndex = selectedIndex
        };
        combo.SelectionChanged += (_, _) =>
        {
            if (_updatingSelections) return;
            int index = combo.SelectedIndex;
            if (index <= 0)
            {
                _model.SetMicrophone(null);
            }
            else if (index - 1 < _model.Microphones.Count)
            {
                _model.SetMicrophone(_model.Microphones[index - 1].Id);
            }
        };
        _updatingSelections = false;
        Grid.SetColumn(combo, 1);
        row.Children.Add(combo);
        stack.Children.Add(row);

        var actions = Ui.Row(8);
        actions.Children.Add(Ui.SecondaryButton(
            "Open Windows microphone settings",
            (_, _) => _model.OpenMicrophoneSettings(),
            true));
        stack.Children.Add(actions);

        stack.Children.Add(Ui.Text(
            "Microphone is the only system permission FUtter needs. The global shortcut and paste use local Windows input and never request screen access.",
            11, 500, Ui.InkSoft, true));
        return stack;
    }

    private UIElement BuildStorageSettings()
    {
        var grid = new Grid { ColumnSpacing = 12 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var info = Ui.Column(3);
        info.Children.Add(Ui.Text("Local models", 14, 600));
        info.Children.Add(Ui.Text(_model.ModelsDirectory, 11, 500, Ui.InkSoft, true));
        Grid.SetColumn(info, 0);
        grid.Children.Add(info);
        var reveal = Ui.SecondaryButton("Reveal in Explorer", (_, _) => _model.RevealModelsFolder(), true);
        Grid.SetColumn(reveal, 1);
        grid.Children.Add(reveal);
        return grid;
    }

    private UIElement BuildAboutSettings()
    {
        var row = Ui.Column(3);
        row.Children.Add(Ui.Text("FUtter", 19, 700, Ui.Ink, false, Ui.UiFont));
        row.Children.Add(Ui.Text("Version 0.1.5", 13, 600));
        row.Children.Add(Ui.Text("Offline dictation powered by tinyasr. Audio and history stay on this device.", 12, 500, Ui.InkSoft, true));
        return row;
    }

    private UIElement DownloadCard()
    {
        if (_model.ActiveDownloadPack is { } packId)
        {
            var pack = _model.Catalog?.Pack(packId);
            var stack = Ui.Column(8);
            var row = Ui.Row(10);
            row.Children.Add(Ui.Text($"Downloading {(pack is null ? packId : PackDisplayName(pack))}", 13, 600, Ui.Ink, true));
            row.Children.Add(Ui.Text($"{_model.ActiveDownloadProgress * 100:0}%", 13, 600));
            stack.Children.Add(row);
            stack.Children.Add(Ui.Bar(_model.ActiveDownloadProgress));
            stack.Children.Add(Ui.Text("Keep FUtter open or in the tray while the model downloads.", 11, 500, Ui.InkSoft, true));
            return Ui.Card(stack, 14, 18);
        }
        var grid = new Grid { ColumnSpacing = 10 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var text = Ui.Column(2);
        text.Children.Add(Ui.Text("Model download failed", 13, 600));
        text.Children.Add(Ui.Text(_model.DownloadError ?? "", 11, 500, Ui.InkSoft, true));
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
        return Ui.Card(grid, 14, 18);
    }

    private string PackDisplayName(ModelPack pack)
    {
        return string.Join(", ", pack.Languages.Select(code => _model.Catalog?.Language(code)?.Name ?? code));
    }

    public void Dispose()
    {
        _model.StateChanged -= OnModelChanged;
    }
}
