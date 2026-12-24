import SwiftUI

/// Settings → Language.
struct LanguageSettingsView: View {
    @Environment(\.diguesTheme) private var theme
    @State private var selected = AppLanguage.selected()

    var body: some View {
        List {
            Group {
                Section {
                    row(nil, name: String(localized: "System", comment: "Language choice: follow the iPhone's language"))
                    ForEach(AppLanguage.all, id: \.code) { row($0.code, name: $0.name) }
                } header: {
                    Text("App Language")
                } footer: {
                    Text("Changes apply after you close and reopen Digues")
                }
            }
            .listRowBackground(theme.list.blockCardBackground)
        }
        .listSectionSpacing(DiguesMetrics.Settings.sectionSpacing)
        .scrollContentBackground(.hidden)
        .background(theme.list.blocksBackground)
        .navigationTitle("Language")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ code: String?, name: String) -> some View {
        Button {
            AppLanguage.select(code)
            selected = code
        } label: {
            HStack {
                Text(name).font(DiguesTypography.listRowTitle).foregroundStyle(theme.list.primaryText)
                Spacer()
                // Always laid out, so choosing another row moves nothing.
                Image(systemName: "checkmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .opacity(code == selected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(code == selected ? .isSelected : [])
    }
}
