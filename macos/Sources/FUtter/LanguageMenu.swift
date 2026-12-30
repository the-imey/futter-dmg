import SwiftUI

/// Native macOS menu for language selection, with a trigger styled like the
/// rest of the glass panels instead of the default grey pop-up button.
struct LanguageMenu: View {
    @ObservedObject var model: AppModel

    private var selected: CatalogLanguage? {
        model.selectedLanguage
    }

    var body: some View {
        Menu {
            ForEach(model.catalog?.sortedLanguages ?? []) { language in
                Button {
                    model.selectLanguage(language.code)
                } label: {
                    Text((language.code == model.settings.languageCode ? "✓  " : "    ") +
                         "\(language.name) — \(language.nativeName)")
                }
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(selected?.name ?? "Select language")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if let selected {
                        Text(selected.nativeName)
                            .font(selected.code == "fa" ? FontRegistry.persianFont(size: 11, weight: .regular) : .system(size: 11))
                            .foregroundStyle(Palette.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 12)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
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
