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
        case .history: return "clock.arrow.circlepath"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct MainWindowView: View {
    @ObservedObject var model: AppModel
    @State private var tab: MainTab = .history

    var body: some View {
        ZStack {
            WindowBackdrop()

            HStack(spacing: 0) {
                sidebar
                Rectangle()
                    .fill(Color.black.opacity(0.07))
                    .frame(width: 1)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 620)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                BrandMark(size: 38)
                VStack(alignment: .leading, spacing: 1) {
                    Text("FUtter")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text("Offline dictation")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
            .padding(.top, 48)
            .padding(.horizontal, 22)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(MainTab.allCases) { item in
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) { tab = item }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .frame(width: 18)
                            Text(item.title)
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                            Spacer()
                        }
                        .foregroundStyle(tab == item ? Color.white : Color.black.opacity(0.68))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(tab == item ? Color.black.opacity(0.90) : Color.clear)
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
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.50))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.07), lineWidth: 1)
            )
            .padding(.horizontal, 16)
            .padding(.bottom, 22)
        }
        .frame(width: 228)
    }

    private var statusColor: Color {
        if model.selectedLanguageReady { return Color.black.opacity(0.85) }
        if model.activeDownloadPack != nil { return Color.black.opacity(0.42) }
        return Color.black.opacity(0.18)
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
                    Image(systemName: "waveform")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Color.black.opacity(0.26))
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
        .padding(.horizontal, 34)
        .padding(.top, 40)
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
                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(copied ? Color.black.opacity(0.88) : Color.black.opacity(0.34))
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

                if model.activeDownloadPack != nil || model.downloadError != nil {
                    DownloadStatusCard(model: model)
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
                        Picker("Dictation language", selection: Binding(
                            get: { model.settings.languageCode },
                            set: { model.selectLanguage($0) }
                        )) {
                            ForEach(model.catalog?.sortedLanguages ?? []) { language in
                                Text("\(language.name) — \(language.nativeName)").tag(language.code)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 250)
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
                        )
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
                }

                SettingsSection(title: "System access") {
                    VStack(spacing: 8) {
                        ForEach(PermissionKind.allCases) { kind in
                            PermissionRow(model: model, kind: kind, compact: true)
                        }
                    }
                    Text("FUtter never requests Screen Recording. macOS may ask you to restart after granting Input Monitoring.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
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
                    HStack(spacing: 12) {
                        BrandMark(size: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("FUtter 0.1.0")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .foregroundStyle(Theme.ink)
                            Text("Offline dictation powered by tinyasr. Audio and history stay on this device.")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.secondaryInk)
                        }
                        Spacer()
                        Link("tinyasr", destination: URL(string: "https://github.com/dkaraush/tinyasr")!)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                }
            }
            .padding(.horizontal, 34)
            .padding(.top, 40)
            .padding(.bottom, 30)
        }
        .onAppear { model.refreshPermissions() }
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
