// Adapted from Signal-iOS (AGPL-3.0-only), see NOTICE
import PhotosUI
import SwiftUI

struct NewDesignWallpaperPickerView: View {
    let chat: String?
    let author: String

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.diguesTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.tabRouter) private var router

    @State private var photoItem: PhotosPickerItem?
    @State private var photoTask: Task<Void, Never>?
    @State private var photoError: String?
    @State private var previewTarget: WallpaperPreviewTarget?

    private struct WallpaperPreviewTarget: Identifiable {
        let id = UUID()
        let mode: NewDesignWallpaperPreviewSheet.Mode
    }

    private var useDarkColors: Bool {
        let flavour = appearance.settings.resolvedNewDesign.resolvedFlavour(systemIsDark: colorScheme == .dark)
        return flavour.isDark && appearance.settings.resolvedNewDesignDimInDarkMode(for: chat)
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 3)

    var body: some View {
        List {
            Section {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                }
                .font(DiguesTypography.listRowTitle)
                .foregroundStyle(theme.list.primaryText)
            }

            Section {
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(NewDesignWallpaperCatalog.all) { preset in
                        Button {
                            previewTarget = WallpaperPreviewTarget(mode: .preset(preset.id))
                        } label: {
                            ColorOrGradientSwatch(
                                setting: preset.colorSetting(useDark: useDarkColors),
                                shapeMode: .rectangle
                            )
                            .aspectRatio(9.0 / 19.5, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: preset.id))
                    }
                }
                .padding(.vertical, 4)
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
            } header: {
                Text("Presets")
            }
        }
        .appearanceList(topInset: 18)
        .navigationTitle("Set Wallpaper")
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            photoTask?.cancel()
            photoTask = Task { await loadPhoto(item) }
        }
        .onDisappear {
            photoTask?.cancel()
            photoTask = nil
        }
        .alert(
            "Set Wallpaper",
            isPresented: Binding(get: { photoError != nil }, set: { if !$0 { photoError = nil } })
        ) {
            Button("OK", role: .cancel) { photoError = nil }
        } message: {
            Text(photoError ?? "")
        }
        .fullScreenCover(item: $previewTarget) { target in
            NewDesignWallpaperPreviewSheet(chat: chat, author: author, mode: target.mode) { applied in
                previewTarget = nil
                if applied {
                    if let router {
                        router.pop()
                    } else {
                        dismiss()
                    }
                }
            }
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) async {
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else { return }
            let file = try await appearance.importPhoto(data)
            guard !Task.isCancelled else {
                appearance.discardPhotos([file])
                return
            }
            guard let image = appearance.photo(named: file) else {
                appearance.discardPhotos([file])
                return
            }
            previewTarget = WallpaperPreviewTarget(mode: .photo(file: file, image: image))
        } catch is CancellationError {
            // Cancelled when leaving the screen or picking another photo.
        } catch {
            photoError = error.localizedDescription
        }
    }
}

private struct NewDesignWallpaperPreviewSheet: View {
    let chat: String?
    let author: String
    let mode: Mode
    let onFinish: (Bool) -> Void

    enum Mode {
        case preset(String)
        case photo(file: String, image: UIImage)
    }

    @Environment(AppearanceStore.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme

    @State private var selectedPresetId: String
    @State private var scrolledPresetId: String?
    @State private var blurPhoto = false
    @State private var photoScale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var photoOffset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var isSaving = false
    @State private var saveError: String?

    init(
        chat: String?,
        author: String,
        mode: Mode,
        onFinish: @escaping (Bool) -> Void
    ) {
        self.chat = chat
        self.author = author
        self.mode = mode
        self.onFinish = onFinish
        if case .preset(let id) = mode {
            _selectedPresetId = State(initialValue: id)
            _scrolledPresetId = State(initialValue: id)
        } else {
            let first = NewDesignWallpaperCatalog.all[0].id
            _selectedPresetId = State(initialValue: first)
            _scrolledPresetId = State(initialValue: first)
        }
    }

    private var useDarkColors: Bool {
        let flavour = appearance.settings.resolvedNewDesign.resolvedFlavour(systemIsDark: colorScheme == .dark)
        return flavour.isDark && appearance.settings.resolvedNewDesignDimInDarkMode(for: chat)
    }

    private var previewTheme: DiguesTheme {
        let choice: NewDesignWallpaperChoice?
        switch mode {
        case .preset:
            choice = .preset(selectedPresetId)
        case .photo(let file, _):
            choice = .photo(file: file, blurred: blurPhoto, dimmed: false)
        }
        return appearance.settings.previewNewDesignChatTheme(
            isDark: colorScheme == .dark,
            chat: chat,
            previewWallpaper: choice,
            photo: appearance.photo(named:))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                switch mode {
                case .preset:
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 0) {
                            ForEach(NewDesignWallpaperCatalog.all) { preset in
                                ColorOrGradientSwatch(
                                    setting: preset.colorSetting(useDark: useDarkColors),
                                    shapeMode: .rectangle
                                )
                                .containerRelativeFrame([.horizontal, .vertical])
                                .id(preset.id)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.paging)
                    .scrollIndicators(.hidden)
                    .scrollPosition(id: $scrolledPresetId)
                    .ignoresSafeArea()
                    .onChange(of: scrolledPresetId) { _, newValue in
                        if let newValue {
                            selectedPresetId = newValue
                        }
                    }
                case .photo(_, let image):
                    ZStack {
                        Color.black.ignoresSafeArea()
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .scaleEffect(photoScale)
                            .offset(photoOffset)
                            .blur(radius: blurPhoto ? 16 : 0, opaque: true)
                            .ignoresSafeArea()
                            .gesture(
                                SimultaneousGesture(
                                    MagnifyGesture()
                                        .onChanged { value in
                                            photoScale = max(1, min(4, lastScale * value.magnification))
                                        }
                                        .onEnded { _ in lastScale = photoScale },
                                    DragGesture()
                                        .onChanged { value in
                                            photoOffset = CGSize(
                                                width: lastOffset.width + value.translation.width,
                                                height: lastOffset.height + value.translation.height)
                                        }
                                        .onEnded { _ in lastOffset = photoOffset }
                                )
                            )
                        if useDarkColors {
                            Color.black.opacity(0.25).ignoresSafeArea().allowsHitTesting(false)
                        }
                    }
                }

                VStack {
                    NewDesignBubblesPreview(author: author, previewTheme: previewTheme, showsBackground: false)
                        .padding(.top, 20)
                        .allowsHitTesting(false)
                    Spacer()
                    if case .photo = mode {
                        blurButton
                            .padding(.bottom, 24)
                    }
                }
            }
            .navigationTitle("Wallpaper Preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if case .photo(let file, _) = mode {
                            appearance.discardPhotos([file])
                        }
                        onFinish(false)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        applyWallpaper()
                    }
                    .fontWeight(.semibold)
                    .disabled(isSaving)
                }
            }
            .alert(
                "Set Wallpaper",
                isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })
            ) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
    }

    private var blurButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) {
                blurPhoto.toggle()
            }
            DiguesHaptics.tap()
        } label: {
            Label("Blur", systemImage: blurPhoto ? "checkmark.circle.fill" : "circle")
                .font(DiguesTypography.compactButton)
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .environment(\.colorScheme, .dark)
        }
        .buttonStyle(.plain)
    }

    private func applyWallpaper() {
        switch mode {
        case .preset:
            let choice = NewDesignWallpaperChoice.preset(selectedPresetId)
            if let chat {
                appearance.updateNewDesignChat(chat) { $0.wallpaper = choice }
            } else {
                appearance.updateNewDesign { $0.wallpaper = choice }
            }
            DiguesHaptics.tap()
            onFinish(true)
        case .photo(let file, _):
            isSaving = true
            Task {
                do {
                    try await appearance.persistPhoto(in: .photo(file: file, blurred: blurPhoto, dimmed: false))
                    let choice = NewDesignWallpaperChoice.photo(file: file, blurred: blurPhoto, dimmed: false)
                    if let chat {
                        appearance.updateNewDesignChat(chat) { $0.wallpaper = choice }
                    } else {
                        appearance.updateNewDesign { $0.wallpaper = choice }
                    }
                    DiguesHaptics.tap()
                    onFinish(true)
                } catch {
                    saveError = error.localizedDescription
                    isSaving = false
                }
            }
        }
    }
}
