import AppKit
import Combine
import SwiftUI

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @State private var step = 0

    private let stepTitles = ["Language", "Shortcut", "Access"]

    var body: some View {
        ZStack {
            WindowBackdrop()

            GlassPanel(padding: 28, cornerRadius: 28) {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    stepIndicator

                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            switch step {
                            case 0:
                                LanguageStep(model: model)
                            case 1:
                                ShortcutStep(model: model)
                            default:
                                PermissionsStep(model: model)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 4)
                    }
                    .frame(maxHeight: 430)

                    if model.activeDownloadPack != nil || model.downloadError != nil {
                        DownloadStatusCard(model: model)
                    }

                    footer
                }
            }
            .frame(width: 760)
            .frame(maxHeight: 640)
            .padding(22)
        }
        .frame(minWidth: 820, minHeight: 660)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            model.refreshPermissions()
        }
        .onAppear { model.refreshPermissions() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Wordmark(size: 25)
                Text("Offline dictation")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Palette.secondary)
            }
            Spacer()
            Button(step == 2 ? "Skip for now" : "Skip this step") {
                if step < 2 {
                    advance(to: step + 1)
                } else {
                    model.completeOnboarding()
                }
            }
            .buttonStyle(PlainIconButtonStyle())
        }
    }

    private var stepIndicator: some View {
        HStack(spacing: 8) {
            ForEach(0..<stepTitles.count, id: \.self) { index in
                HStack(spacing: 6) {
                    Circle()
                        .fill(index == step ? Palette.ink : Color.black.opacity(0.16))
                        .frame(width: 6, height: 6)
                    Text(stepTitles[index])
                        .font(.system(size: 12, weight: index == step ? .semibold : .regular))
                        .foregroundStyle(index == step ? Palette.ink : Palette.secondary)
                }
                if index < stepTitles.count - 1 {
                    Capsule()
                        .fill(Color.black.opacity(0.10))
                        .frame(width: 26, height: 1)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button("Back") { advance(to: step - 1) }
                    .buttonStyle(SecondaryButtonStyle())
            }
            Spacer()
            Button(step == 2 ? (model.permissions.allGranted ? "Finish setup" : "Finish anyway") : "Continue") {
                if step < 2 {
                    advance(to: step + 1)
                } else {
                    model.completeOnboarding()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
    }

    private func advance(to next: Int) {
        withAnimation(.easeInOut(duration: 0.2)) {
            step = max(0, min(2, next))
        }
    }
}

// MARK: - Step 1: language

private struct LanguageStep: View {
    @ObservedObject var model: AppModel

    private var languages: [CatalogLanguage] {
        model.catalog?.sortedLanguages ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose your dictation language")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("Pick any language from the official tinyasr models. The download starts only after you press Download, and one pack can cover several languages.")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("DICTATION LANGUAGE")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(Palette.secondary)

                LanguageMenu(model: model)
                    .frame(maxWidth: 420, alignment: .leading)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .panelSurface(cornerRadius: 18)

            if let selected = model.selectedLanguage, let pack = model.selectedPack {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 16) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(selected.nativeName)  ·  \(selected.name)")
                                .font(selected.code == "fa" ? FontRegistry.persianFont(size: 20, weight: .medium) : .system(size: 20, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                            Text("Model pack: \(packDisplayName(pack, catalog: model.catalog))")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Palette.secondary)
                                .lineLimit(2)
                            Text("\(pack.size.fileSizeString) download · works offline afterwards")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        downloadControl(pack: pack)
                    }

                    if model.engineError != nil, model.selectedPackInstalled {
                        Text(model.engineError ?? "")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Palette.error)
                    }
                }
                .padding(18)
                .panelSurface(cornerRadius: 20)
            }

            Text("Persian and English appear first in the list. Every model is loaded from the official tinyasr repository and stays offline after download.")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Palette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func downloadControl(pack: ModelPack) -> some View {
        if model.selectedPackInstalled && model.assetsInstalled {
            if model.engineReady {
                StatusBadge(text: "Ready", tone: .ready)
            } else if model.engineError != nil {
                StatusBadge(text: "Load failed", tone: .error)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Preparing")
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Palette.secondary)
                }
            }
        } else if model.activeDownloadPack == pack.id {
            VStack(alignment: .trailing, spacing: 6) {
                Text("\(Int((model.downloadProgress[pack.id] ?? 0) * 100))%")
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                ProgressBar(value: model.downloadProgress[pack.id] ?? 0)
                    .frame(width: 130)
            }
        } else if model.downloadError != nil, model.downloadErrorPack == pack.id {
            Button("Retry") { model.downloadSelectedLanguage() }
                .buttonStyle(SecondaryButtonStyle(compact: true))
        } else {
            Button("Download") { model.downloadSelectedLanguage() }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(model.activeDownloadPack != nil)
        }
    }
}

// MARK: - Step 2: shortcut

private struct ShortcutStep: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pick your push-to-talk shortcut")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("Hold the shortcut, speak, then release. Release finalises the text, copies it, and pastes it into the field that was focused before.")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 14) {
                Text("SHORTCUT")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(Palette.secondary)
                ShortcutRecorderView(
                    shortcut: Binding(
                        get: { model.settings.shortcut },
                        set: { model.setShortcut($0) }
                    ),
                    onRecordingChanged: { model.setShortcutCaptureActive($0) }
                )
                Divider().opacity(0.4)
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap")
                    Text("Default: hold ⌥ Option. A modifier-only shortcut works anywhere without a second key.")
                }
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Palette.secondary)
            }
            .padding(18)
            .panelSurface(cornerRadius: 20)

            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(Palette.secondary)
                Text("The shortcut is handled locally by FUtter. The next step shows the system permission it needs.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Palette.secondary)
            }
        }
    }
}

// MARK: - Step 3: permissions

private struct PermissionsStep: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Give FUtter the system access it needs")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text("These permissions are used only for dictation on this Mac. FUtter does not record your screen or send audio anywhere.")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                ForEach(PermissionKind.allCases) { kind in
                    PermissionRow(model: model, kind: kind)
                }
            }

            HotkeyStatusNotice(model: model)

            HStack(spacing: 10) {
                Image(systemName: model.permissions.allGranted ? "checkmark.seal.fill" : "exclamationmark.triangle")
                    .foregroundStyle(model.permissions.allGranted ? Palette.sage : Palette.amber)
                Text(model.permissions.allGranted
                     ? "All permissions are granted. FUtter is ready to dictate."
                     : "Some permissions are still missing. You can grant them now or finish and enable them later in Settings.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Palette.secondary)
            }
        }
    }
}

struct PermissionRow: View {
    @ObservedObject var model: AppModel
    let kind: PermissionKind
    var compact = false

    private var granted: Bool { model.permissions.isGranted(kind) }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: kind.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Palette.controlFill)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(kind.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if !compact {
                    Text(kind.detail)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 10)

            if granted {
                StatusBadge(text: "Granted", tone: .ready)
            } else {
                HStack(spacing: 6) {
                    Button("Grant") { model.requestPermission(kind) }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                    Button("Open Settings") { model.openPrivacySettings(for: kind) }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
        }
        .padding(compact ? 12 : 15)
        .panelSurface(cornerRadius: 18)
    }
}

struct HotkeyStatusNotice: View {
    @ObservedObject var model: AppModel

    private var hasSomePermission: Bool {
        model.permissions.inputMonitoring || model.permissions.accessibility
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: model.hotkeyRunning ? "checkmark.circle.fill" : (hasSomePermission ? "arrow.clockwise.circle.fill" : "keyboard.badge.exclamationmark"))
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(model.hotkeyRunning ? Palette.sage : Palette.amber)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.hotkeyRunning
                     ? "Global shortcut is active"
                     : (hasSomePermission ? "Restart FUtter to activate the shortcut" : "Input Monitoring is needed for the shortcut"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(model.hotkeyRunning
                     ? "Hold \(model.settings.shortcut.displayName) in any app to start dictating."
                     : (hasSomePermission
                        ? "macOS keeps an earlier event-tap permission until the app restarts. Restart FUtter once after enabling Input Monitoring or Accessibility."
                        : "Enable FUtter in System Settings › Privacy & Security › Input Monitoring, then return here."))
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !model.hotkeyRunning {
                if hasSomePermission {
                    Button("Restart FUtter") { model.restartApp() }
                        .buttonStyle(PrimaryButtonStyle(compact: true))
                } else {
                    Button("Open Settings") { model.openPrivacySettings(for: .inputMonitoring) }
                        .buttonStyle(SecondaryButtonStyle(compact: true))
                }
            }
        }
        .padding(14)
        .panelSurface(cornerRadius: 18)
    }
}

// MARK: - Shared download card

struct DownloadStatusCard: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Group {
            if let packID = model.activeDownloadPack, let pack = model.catalog?.pack(packID) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Downloading \(packDisplayName(pack, catalog: model.catalog))")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                        Text("\(Int((model.downloadProgress[packID] ?? 0) * 100))%")
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                    }
                    ProgressBar(value: model.downloadProgress[packID] ?? 0)
                    Text("Keep FUtter open or in the menu bar. You can continue setup while the model downloads.")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Palette.secondary)
                }
                .padding(15)
                .panelSurface(cornerRadius: 18)
            } else if let error = model.downloadError {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.error)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model download failed")
                            .font(.system(size: 13, weight: .semibold))
                        Text(error)
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(3)
                    }
                    Spacer()
                    if model.downloadErrorPack != nil {
                        Button("Retry") { model.retryDownloadError() }
                            .buttonStyle(PrimaryButtonStyle(compact: true))
                    }
                    Button("Dismiss") { model.dismissDownloadError() }
                        .buttonStyle(PlainIconButtonStyle())
                }
                .padding(15)
                .panelSurface(cornerRadius: 18)
            }
        }
    }
}

func packDisplayName(_ pack: ModelPack, catalog: Catalog?) -> String {
    let names = pack.languages.compactMap { catalog?.language($0)?.name }
    if names.isEmpty { return pack.id }
    return names.joined(separator: ", ")
}
