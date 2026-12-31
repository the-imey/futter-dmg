import AppKit
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case history
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: return "History"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .history: return "clock"
        case .settings: return "sliders-horizontal"
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var model: AppModel
    @State private var tab: MainTab = .history

    var body: some View {
        ZStack {
            WindowBackdrop()

            HStack(spacing: 16) {
                sidebar
                VStack(spacing: 10) {
                    if model.activeDownloadPack != nil || model.downloadError != nil {
                        DownloadStatusCard(model: model)
                            .padding(.horizontal, 2)
                    }
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .panelSurface(cornerRadius: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 46)
            .padding(.bottom, 18)
        }
        .frame(minWidth: 920, minHeight: 640)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Wordmark(size: 25)
                Text("Offline dictation")
                    .font(.system(size: 11, weight: .regular))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.top, 22)
            .padding(.horizontal, 20)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(MainTab.allCases) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { tab = item }
                    } label: {
                        HStack(spacing: 10) {
                            PixelIcon(name: item.symbol, size: 15, color: tab == item ? Color.white : Palette.secondary)
                                .frame(width: 18)
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                            Spacer()
                        }
                        .foregroundStyle(tab == item ? Color.white : Palette.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(tab == item ? Palette.ink : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 28)

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                    Text(statusTitle)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                }
                Text(languageDisplayName(model.settings.languageCode, catalog: model.catalog))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                Text("Hold \(model.settings.shortcut.displayName)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                if !model.hotkeyRunning {
                    Text(model.permissions.inputMonitoring || model.permissions.accessibility
                         ? "Restart FUtter for shortcut"
                         : "Shortcut needs Input Monitoring")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelSurface(cornerRadius: 16)
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
        }
        .frame(width: 172)
        .glassPanel(cornerRadius: 24)
    }

    private var statusColor: Color {
        if model.selectedLanguageReady { return Palette.sage }
        if model.activeDownloadPack != nil { return Palette.amber }
        return Color.black.opacity(0.20)
    }

    private var statusTitle: String {
        if model.selectedLanguageReady { return "Ready" }
        if model.activeDownloadPack != nil { return "Downloading model" }
        if model.selectedPackInstalled && model.assetsInstalled { return "Preparing model" }
        return "Model needed"
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .history:
            HistoryView(model: model)
        case .settings:
            SettingsView(model: model)
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @ObservedObject var model: AppModel
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("History")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("\(model.history.count) transcript\(model.history.count == 1 ? "" : "s") · click any card to copy")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }
                Spacer()
                if !model.history.isEmpty {
                    Button("Clear History") { confirmClear = true }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }

            if model.history.isEmpty {
                Spacer()
                VStack(spacing: 14) {
                    PixelIcon(name: "audio-waveform", size: 38, color: Color.black.opacity(0.26))
                    Text("Nothing dictated yet")
                        .font(.system(size: 19, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("Hold \(model.settings.shortcut.displayName), speak, then release.\nYour transcript appears here and is copied automatically.")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 90)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.history) { entry in
                            HistoryCard(
                                entry: entry,
                                copied: model.copiedHistoryID == entry.id,
                                languageName: languageDisplayName(entry.languageCode, catalog: model.catalog)
                            ) {
                                model.copyHistory(entry)
                            } onDelete: {
                                model.deleteHistory(entry)
                            }
                        }
                    }
                    .padding(.bottom, 26)
                }
            }
        }
        .padding(.horizontal, 30)
        .padding(.top, 26)
        .alert("Clear all transcripts?", isPresented: $confirmClear) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { model.clearHistory() }
        } message: {
            Text("This removes every saved transcript from this Mac. It cannot be undone.")
        }
        .onAppear { model.refreshPermissions() }
    }
}

private struct HistoryCard: View {
    let entry: HistoryEntry
    let copied: Bool
    let languageName: String
    let onCopy: () -> Void
    let onDelete: () -> Void

    private var isRTL: Bool {
        ["fa", "ar", "ur", "he"].contains(entry.languageCode)
    }

    private var transcriptFont: Font {
        if entry.languageCode == "fa" || entry.languageCode == "ur" {
            return FontRegistry.persianFont(size: 17, weight: .regular)
        }
        return .system(size: 15, weight: .medium, design: .rounded)
    }

    var body: some View {
        Button(action: onCopy) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 8) {
                    StatusBadge(text: languageName, tone: .neutral)
                    Text(entry.createdAt.historyTimestamp)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                    if entry.durationSeconds > 0 {
                        Text("· \(String(format: "%.1f s", entry.durationSeconds))")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.tertiaryInk)
                    }
                    Spacer()
                    PixelIcon(name: copied ? "check" : "copy", size: 14, color: copied ? Palette.sage : Color.black.opacity(0.34))
                }

                Text(entry.text)
                    .font(transcriptFont)
                    .foregroundStyle(Color.black.opacity(0.88))
                    .multilineTextAlignment(isRTL ? .trailing : .leading)
                    .lineLimit(6)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: isRTL ? .trailing : .leading)
                    .environment(\.layoutDirection, isRTL ? .rightToLeft : .leftToRight)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white.opacity(copied ? 0.84 : 0.56))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(copied ? Color.black.opacity(0.36) : Color.black.opacity(0.07), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 4)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.16), value: copied)
        .contextMenu {
            Button("Copy") { onCopy() }
            Divider()
            Button("Delete", role: .destructive) { onDelete() }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Settings")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("Language, shortcut, startup and system access")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }

                SettingsSection(title: "Language & model") {
                    HStack(alignment: .center, spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Dictation language")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.ink)
                            Text("One model pack can contain several languages.")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                        Spacer()
                        LanguageMenu(model: model)
                            .frame(width: 260)
                    }

                    Divider().opacity(0.35)

                    if let language = model.selectedLanguage, let pack = model.selectedPack {
                        HStack(alignment: .center, spacing: 14) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(language.name) · \(language.nativeName)")
                                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.ink)
                                Text("\(packDisplayName(pack, catalog: model.catalog)) · \(pack.size.fileSizeString)")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(Theme.secondaryInk)
                                    .lineLimit(2)
                                if let error = model.engineError, model.selectedPackInstalled {
                                    Text(error)
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .foregroundStyle(Color.red.opacity(0.76))
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                            selectedDownloadControl(pack: pack)
                        }
                    }
                }

                SettingsSection(title: "Shortcut") {
                    ShortcutRecorderView(
                        shortcut: Binding(
                            get: { model.settings.shortcut },
                            set: { model.setShortcut($0) }
                        ),
                        onRecordingChanged: { model.setShortcutCaptureActive($0) }
                    )
                    Text("Hold the shortcut to talk; release to finish. The default is ⌥ Option.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }

                SettingsSection(title: "General") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Start at login")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.ink)
                            Text("Keep FUtter available in the menu bar after you sign in.")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { model.settings.startAtLogin },
                            set: { model.setStartAtLogin($0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                    }
                    if let error = model.loginItemError {
                        Text(error)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.red.opacity(0.76))
                    }
                    Button("Copy Diagnostics") {
                        FutterLog.copyDiagnostics()
                    }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
                }

                SettingsSection(title: "System access") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Microphone input")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.ink)
                            Text("Choose the microphone FUtter records from. If it disconnects, the system default is used.")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        MicrophoneMenu(model: model)
                            .frame(width: 220)
                    }
                    VStack(spacing: 8) {
                        ForEach(PermissionKind.allCases.filter { $0 != .microphone }) { kind in
                            PermissionRow(model: model, kind: kind, compact: true)
                        }
                        PermissionRow(model: model, kind: .microphone, compact: true)
                    }
                    HotkeyStatusNotice(model: model)
                    Text("FUtter never asks for Screen Recording. Only Microphone, Input Monitoring and Accessibility are needed.")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Palette.secondary)
                }

                SettingsSection(title: "Storage") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Local models")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.ink)
                            Text(model.modelsDirectory.path)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(Theme.secondaryInk)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                        Spacer()
                        Button("Reveal in Finder") { model.revealModelsFolder() }
                            .buttonStyle(SecondaryButtonStyle(compact: true))
                    }
                }

                SettingsSection(title: "About") {
                    HStack(alignment: .top, spacing: 12) {
                        Wordmark(size: 21)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Version 0.1.4")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                            Text("Offline dictation powered by tinyasr. Audio and history stay on this device.")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        Link("tinyasr", destination: URL(string: "https://github.com/dkaraush/tinyasr")!)
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
            }
            .padding(.horizontal, 30)
            .padding(.top, 26)
            .padding(.bottom, 26)
        }
        .onAppear {
            model.refreshPermissions()
            model.refreshMicrophones()
        }
    }

    @ViewBuilder
    private func selectedDownloadControl(pack: ModelPack) -> some View {
        if model.selectedPackInstalled && model.assetsInstalled {
            if model.engineReady {
                StatusBadge(text: "Ready", tone: .ready)
            } else if model.engineError != nil {
                StatusBadge(text: "Load failed", tone: .error)
            } else {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Preparing")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
        } else if model.activeDownloadPack == pack.id {
            VStack(alignment: .trailing, spacing: 5) {
                Text("\(Int((model.downloadProgress[pack.id] ?? 0) * 100))%")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                ProgressBar(value: model.downloadProgress[pack.id] ?? 0)
                    .frame(width: 130)
            }
        } else {
            Button("Download model") { model.downloadSelectedLanguage() }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(model.activeDownloadPack != nil)
        }
    }
}

struct MicrophoneMenu: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Menu {
            Button {
                model.selectMicrophone(nil)
            } label: {
                Text((model.settings.microphoneUID == nil ? "✓  " : "    ") + "System default")
            }
            ForEach(model.microphones) { device in
                Button {
                    model.selectMicrophone(device.id)
                } label: {
                    Text((model.settings.microphoneUID == device.id ? "✓  " : "    ") + device.name)
                }
            }
        } label: {
            HStack(spacing: 8) {
                PixelIcon(name: "mic", size: 13, color: Palette.ink)
                Text(model.selectedMicrophoneName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                PixelIcon(name: "chevron-down", size: 10, color: Palette.secondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Palette.controlFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.8)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        GlassPanel(padding: 20, cornerRadius: 22) {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                    .textCase(.uppercase)
                content()
            }
        }
    }
}
