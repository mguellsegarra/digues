import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

struct CreateChatThemeView: View {
    let route: ThemeEditorRoute
    @State private var name = ""
    @State private var paint: ThemePaint
    @State private var editingColors = false
    @State private var importing = false
    @State private var fileURL: URL?
    @State private var importedSettings: AppearanceSettings?
    @State private var importError: String?
    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.dismiss) private var dismiss
    @FocusState private var naming: Bool

    init(route: ThemeEditorRoute) {
        self.route = route
        _paint = State(initialValue: route.paint)
    }

    var body: some View {
        let source = importedSettings ?? route.settings
        let palette = paint.preview(source, preset: route.preset, store: appearance)
        NavigationStack {
            List {
                Section {
                    TextField("Theme Name", text: $name)
                        .font(DiguesTypography.listRowTitle)
                        .focused($naming)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                }
                Section {
                    AppearancePreviewCard()
                        .environment(\.diguesTheme, palette)
                        .listRowInsets(EdgeInsets())
                    Button("Change Colors") { editingColors = true }
                        .font(DiguesTypography.listRowTitle)
                    Button("Create from File…") { importing = true }
                        .font(DiguesTypography.listRowTitle)
                } header: {
                    Text("Chat Preview").diguesSectionHeaderStyle()
                }
            }
            .appearanceList()
            .navigationTitle("Create Theme")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save Theme", systemImage: "checkmark") {
                        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, appearance.settings.currentStyleID == route.settings.currentStyleID else {
                            return
                        }
                        var settings = appearance.settings
                        settings.saveStyle(named: trimmed, basedOn: source)
                        paint.apply(changesFrom: ThemePaint(source, preset: route.preset), to: &settings, preset: route.preset)
                        appearance.settings = settings
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || fileURL != nil)
                }
            }
            .sheet(isPresented: $editingColors) {
                ThemeColorsEditor(preset: route.preset, base: source, initial: paint) { paint = $0 }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): fileURL = url
                case .failure(let error): importError = error.localizedDescription
                }
            }
            .task(id: fileURL) {
                guard let url = fileURL else { return }
                do {
                    let file = try await ChatThemeFile.read(url)
                    guard !Task.isCancelled, url == fileURL else { return }
                    let imported = file.settings
                    importedSettings = imported
                    paint = ThemePaint(imported, preset: route.preset)
                    name = file.name
                } catch {
                    guard !Task.isCancelled, url == fileURL else { return }
                    importError = error.localizedDescription
                }
                fileURL = nil
            }
            .alert(
                "Couldn't Import Theme", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })
            ) {
                Button("OK") {}
            } message: {
                Text(importError ?? "")
            }
        }
        .onAppear { naming = true }
    }
}

/// A portable set of colours. A photo belongs to its owner and local file names never cross devices.
struct ChatThemeFile: Codable, Transferable {
    let name: String
    let base: String
    let paints: [String: ThemePaint]

    init(style: SavedChatTheme, settings: AppearanceSettings) {
        name = style.name
        base = style.base
        var source = settings
        source.selectStyle(style.id)
        paints = Dictionary(
            uniqueKeysWithValues: DiguesThemePreset.allCases.map { preset in
                var paint = ThemePaint(source, preset: preset)
                if case .photo = paint.background { paint.background = nil }
                return (preset.rawValue, paint)
            })
    }

    var settings: AppearanceSettings {
        var settings = AppearanceSettings()
        settings.selectStyle(base)
        for preset in DiguesThemePreset.allCases {
            let empty = ThemePaint(settings, preset: preset)
            paints[preset.rawValue]?.apply(changesFrom: empty, to: &settings, preset: preset)
        }
        return settings
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json).suggestedFileName { _ in "Digues Theme.json" }
    }

    @concurrent static func read(_ url: URL) async throws -> Self {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let limit = 64 * 1024
        guard let data = try handle.read(upToCount: limit + 1), data.count <= limit else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try decode(data)
    }

    nonisolated static func decode(_ data: Data) throws -> Self {
        let file = try JSONDecoder().decode(Self.self, from: data)
        guard !file.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            ChatThemeChoice.builtIns.contains(where: { $0.id == file.base }),
            Set(file.paints.keys) == Set(DiguesThemePreset.allCases.map(\.rawValue))
        else { throw CocoaError(.fileReadCorruptFile) }
        func valid(_ colors: [UInt32]) -> Bool {
            (1...4).contains(colors.count) && colors.allSatisfy { $0 <= 0xFFFFFF }
        }
        for paint in file.paints.values {
            guard paint.accent.map({ $0 <= 0xFFFFFF }) ?? true, paint.messages.map(valid) ?? true else {
                throw CocoaError(.fileReadCorruptFile)
            }
            switch paint.background {
            case .photo: throw CocoaError(.fileReadCorruptFile)
            case .solid(let hex) where hex > 0xFFFFFF: throw CocoaError(.fileReadCorruptFile)
            case .gradient(let colors), .pattern(_, let colors, _):
                guard valid(colors) else { throw CocoaError(.fileReadCorruptFile) }
            default: break
            }
        }
        return file
    }
}
