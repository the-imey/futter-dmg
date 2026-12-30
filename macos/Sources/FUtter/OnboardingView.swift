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

            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        stepIndicator
                        switch step {
                        case 0:
                            LanguageStep(model: model)
                        case 1:
                            ShortcutStep(model: model)
                        default:
                            PermissionsStep(model: model)
                        }
                    }
                    .padding(.horizontal, 42)
                    .padding(.top, 18)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 860, alignment: .leading)
                }
                persistentDownloadArea
                footer
            }
        }
        .frame(minWidth: 820, minHeight: 640)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            model.refreshPermissions()
        }
        .onAppear { model.refreshPermissions() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            BrandMark(size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("FUtter")
                    .font(.system(size: 17, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Text("Offline dictation")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
            }
            Spacer()
            Button(step == 2 ? "Skip for now" : "Skip this step") {
                if step < 2 {
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                } else {
                    model.completeOnboarding()
                }
            }
            .buttonStyle(PlainIconButtonStyle())
        }
        .padding(.horizontal, 34)
        .padding(.top, 34)
        .padding(.bottom, 10)
    }

    private var stepIndicator: some View {
        HStack(spacing: 8) {
            ForEach(0..<stepTitles.count, id: \.self) { index in
                HStack(spacing: 6) {
                    Circle()
                        .fill(index == step ? Color.black.opacity(0.9) : Color.black.opacity(0.16))
                        .frame(width: 7, height: 7)
                    Text(stepTitles[index])
                        .font(.system(size: 12, weight: index == step ? .semibold : .medium, design: .rounded))
                        .foregroundStyle(index == step ? Theme.ink : Theme.secondaryInk)
                }
                if index < stepTitles.count - 1 {
                    Capsule()
                        .fill(Color.black.opacity(0.10))
                        .frame(width: 28, height: 1)
                }
            }
        }
    }

    @ViewBuilder
    private var persistentDownloadArea: some View {
        if model.activeDownloadPack != nil || model.downloadError != nil {
            DownloadStatusCard(model: model)
                .padding(.horizontal, 34)
                .padding(.bottom, 8)
        }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if step > 0 {
                Button("Back") {
                    withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            Spacer()
            Button(step == 2 ? (model.permissions.allGranted ? "Finish setup" : "Finish anyway") : "Continue") {
                if step < 2 {
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                } else {
                    model.completeOnboarding()
                }
            }
            .buttonStyle(PrimaryButtonStyle())
        }
        .padding(.horizontal, 34)
        .padding(.bottom, 28)
        .padding(.top, 8)
    }
}

// MARK: - Step 1: language

private struct LanguageStep: View {
    @ObservedObject var model: AppModel

    private var primaries: [CatalogLanguage] {
        model.catalog?.primaryLanguages ?? []
    }

    private var selected: CatalogLanguage? {
        model.selectedLanguage
    }

    private var pack: ModelPack? {
        model.selectedPack
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Choose your dictation language")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Text("FUtter downloads one compact model for the language you choose. You can add another language later in Settings.")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 14) {
                ForEach(primaries) { language in
                    PrimaryLanguageCard(
                        language: language,
                        selected: selected?.code == language.code
                    ) {
                        model.selectLanguage(language.code)
                    }
                }
            }

            Menu {
                ForEach(model.catalog?.sortedLanguages ?? []) { language in
                    Button("\(language.name) — \(language.nativeName)") {
                        model.selectLanguage(language.code)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "globe")
                    Text(selected.map { "\($0.name) · \($0.nativeName)" } ?? "More languages")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .foregroundStyle(Theme.ink)

            if let selected, let pack {
                GlassPanel(padding: 20, cornerRadius: 22) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(selected.nativeName)  ·  \(selected.name)")
                                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                                    .foregroundStyle(Theme.ink)
                                Text("Model pack: \(packDisplayName(pack, catalog: model.catalog))")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(Theme.secondaryInk)
                                    .lineLimit(2)
                                Text("\(pack.size.fileSizeString) download · works offline afterwards")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(Theme.secondaryInk)
                            }
                            Spacer()
                            downloadControl(pack: pack)
                        }

                        if model.engineError != nil, model.selectedPackInstalled {
                            Text(model.engineError ?? "")
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Color.red.opacity(0.78))
                        }
                    }
                }
            }

            Text("Persian and English are the recommended choices. The dropdown lists every language in the official tinyasr models. Download starts only after you press Download.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.tertiaryInk)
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
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }
            }
        } else if model.activeDownloadPack == pack.id {
            VStack(alignment: .trailing, spacing: 6) {
                Text("\(Int((model.downloadProgress[pack.id] ?? 0) * 100))%")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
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

private struct PrimaryLanguageCard: View {
    let language: CatalogLanguage
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.nativeName)
                        .font(language.code == "fa" ? FontRegistry.persianFont(size: 24) : .system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.ink)
                    Text(language.name)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(selected ? Color.black.opacity(0.90) : Color.black.opacity(0.20))
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white.opacity(selected ? 0.86 : 0.58))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(selected ? Color.black.opacity(0.42) : Color.black.opacity(0.08), lineWidth: selected ? 1.5 : 1)
            )
            .shadow(color: selected ? Color.black.opacity(0.08) : Color.clear, radius: 12, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.30, dampingFraction: 0.82), value: selected)
    }
}

// MARK: - Step 2: shortcut

private struct ShortcutStep: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Pick your push-to-talk shortcut")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Text("Hold the shortcut, speak, then release. Release finalises the text, copies it, and pastes it into the field that was focused before.")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GlassPanel(padding: 22, cornerRadius: 22) {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Shortcut")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                    ShortcutRecorderView(
                        shortcut: Binding(
                            get: { model.settings.shortcut },
                            set: { model.setShortcut($0) }
                        )
                    )
                    Divider().opacity(0.35)
                    HStack(spacing: 8) {
                        Image(systemName: "hand.tap")
                        Text("Default: hold ⌥ Option. A modifier-only shortcut works anywhere without a second key.")
                    }
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "lock.shield")
                    .foregroundStyle(Theme.secondaryInk)
                Text("The shortcut is handled locally by FUtter. The next step shows the system permission it needs.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
            }
        }
    }
}

// MARK: - Step 3: permissions

private struct PermissionsStep: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Give FUtter the system access it needs")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                Text("These permissions are used only for dictation on this Mac. FUtter does not record your screen or send audio anywhere.")
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 10) {
                ForEach(PermissionKind.allCases) { kind in
                    PermissionRow(model: model, kind: kind)
                }
            }

            HStack(spacing: 10) {
                Image(systemName: model.permissions.allGranted ? "checkmark.seal.fill" : "exclamationmark.triangle")
                    .foregroundStyle(model.permissions.allGranted ? Color.black.opacity(0.85) : Color.black.opacity(0.55))
                Text(model.permissions.allGranted
                     ? "All permissions are granted. FUtter is ready to dictate."
                     : "Some permissions are still missing. You can grant them now or finish and enable them later in Settings.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryInk)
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
                .foregroundStyle(Color.black.opacity(0.82))
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.70))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.07), lineWidth: 1)
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(kind.title)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.ink)
                if !compact {
                    Text(kind.detail)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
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
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.54))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.black.opacity(0.07), lineWidth: 1)
        )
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
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Spacer()
                        Text("\(Int((model.downloadProgress[packID] ?? 0) * 100))%")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    ProgressBar(value: model.downloadProgress[packID] ?? 0)
                    Text("Keep FUtter open or in the menu bar. You can continue setup while the model downloads.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryInk)
                }
                .padding(15)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white.opacity(0.72))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.black.opacity(0.09), lineWidth: 1)
                )
            } else if let error = model.downloadError {
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Color.red.opacity(0.72))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Model download failed")
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text(error)
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(Theme.secondaryInk)
                            .lineLimit(2)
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
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.white.opacity(0.72))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.18), lineWidth: 1)
                )
            }
        }
    }
}

func packDisplayName(_ pack: ModelPack, catalog: Catalog?) -> String {
    let names = pack.languages.compactMap { catalog?.language($0)?.name }
    if names.isEmpty { return pack.id }
    return names.joined(separator: ", ")
}
