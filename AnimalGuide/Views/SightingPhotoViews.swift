import SwiftUI
import SwiftData
import PhotosUI
import Photos

/// A square thumbnail of a sighting photo, from its small inline copy.
struct SightingPhotoThumbnail: View {
    let photo: SightingPhoto
    var size: CGFloat = 64
    var cornerRadius: CGFloat = 10

    var body: some View {
        SightingPhotoImage(photo: photo, maxPixelSize: Int(size * 3))
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: cornerRadius))
    }
}

/// A sighting photo filling its frame (cropped). Small sizes decode the inline thumbnail,
/// larger ones (life list cards) the full photo.
struct SightingPhotoImage: View {
    let photo: SightingPhoto
    let maxPixelSize: Int

    @State private var image: UIImage?

    /// The size is part of the key: a small thumbnail must not stand in for a card photo.
    private var cacheKey: String { "photo-\(photo.persistentModelID.hashValue)-\(maxPixelSize)" }

    var body: some View {
        Rectangle()
            .fill(.fill.tertiary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .task(id: photo.persistentModelID) {
                if let cached = SightingPhotoCache.image(for: cacheKey) {
                    image = cached
                    return
                }
                // Photos synced from another device may arrive without a thumbnail at first.
                let wantsFullPhoto = maxPixelSize > SightingPhotoProcessing.thumbnailPixelSize
                guard let data = wantsFullPhoto ? (photo.imageData ?? photo.thumbnailData)
                                                : (photo.thumbnailData ?? photo.imageData) else { return }
                let pixels = maxPixelSize
                let decoded = await Task.detached {
                    SightingPhotoProcessing.image(from: data, maxPixelSize: pixels)
                }.value
                guard let decoded else { return }
                SightingPhotoCache.store(decoded, for: cacheKey)
                image = decoded
            }
            .accessibilityLabel(Text("Photo"))
    }
}

/// Horizontal row of thumbnails; tapping one opens the full-screen viewer.
struct SightingPhotoStrip: View {
    let photos: [SightingPhoto]
    var size: CGFloat = 72

    @State private var viewerIndex: Int?

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(photos.enumerated()), id: \.element.persistentModelID) { index, photo in
                    Button { viewerIndex = index } label: {
                        SightingPhotoThumbnail(photo: photo, size: size)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollIndicators(.hidden)
        .fullScreenCover(item: Binding(get: { viewerIndex.map(ViewerStart.init) },
                                       set: { viewerIndex = $0?.index })) { start in
            SightingPhotoViewer(photos: photos, startIndex: start.index)
        }
    }

    private struct ViewerStart: Identifiable {
        let index: Int
        var id: Int { index }
    }
}

/// Full-screen, swipeable view of sighting photos.
struct SightingPhotoViewer: View {
    let photos: [SightingPhoto]
    @State private var selection: Int
    @Environment(\.dismiss) private var dismiss

    init(photos: [SightingPhoto], startIndex: Int) {
        self.photos = photos
        _selection = State(initialValue: startIndex)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(Array(photos.enumerated()), id: \.element.persistentModelID) { index, photo in
                    FullPhoto(photo: photo).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .automatic : .never))
            .background(.black)
            .ignoresSafeArea(edges: .bottom)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
    }

    private struct FullPhoto: View {
        let photo: SightingPhoto
        @State private var image: UIImage?

        var body: some View {
            Group {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                guard let data = photo.imageData else { return }
                image = await Task.detached {
                    SightingPhotoProcessing.image(from: data, maxPixelSize: SightingPhotoProcessing.maxPixelSize)
                }.value
            }
        }
    }
}

/// A photo in the sighting editor: already saved, or picked and not saved yet.
struct EditorPhoto: Identifiable {
    enum Source {
        case saved(SightingPhoto)
        case new(SightingPhotoProcessing.Processed)
    }

    let id = UUID()
    let source: Source
    var thumbnail: UIImage?
}

/// The editor's photo section: thumbnails with a remove button, and a photo picker.
struct SightingPhotosSection: View {
    @Binding var photos: [EditorPhoto]
    /// The sighting's day: the picker then shows that day's photos first.
    var day: Date? = nil
    /// Called once per pick with the newly added photos, to take over their date and position.
    var onPicked: @MainActor ([SightingPhotoProcessing.Processed]) -> Void = { _ in }

    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var isLoading = false
    @State private var isShowingSystemPicker = false
    @State private var isShowingDayPicker = false
    /// "Show All Photos" in the day picker: open the system picker once it has closed.
    @State private var showsAllAfterDayPicker = false

    static let maxPhotos = 10

    var body: some View {
        Section {
            if !photos.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(photos) { photo in
                            thumbnail(photo)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .scrollIndicators(.hidden)
            }
            Button {
                if day != nil { isShowingDayPicker = true } else { isShowingSystemPicker = true }
            } label: {
                Label {
                    Text(isLoading ? LocalizedStringKey("Adding Photos…") : "Add Photos")
                } icon: {
                    if isLoading { ProgressView() } else { Image(systemName: "photo.on.rectangle.angled") }
                }
            }
            .disabled(isLoading || photos.count >= Self.maxPhotos)
            // On the button, not the section: section modifiers can apply to every row.
            .photosPicker(isPresented: $isShowingSystemPicker, selection: $pickerItems,
                          maxSelectionCount: remaining, matching: .images)
            .sheet(isPresented: $isShowingDayPicker, onDismiss: {
                if showsAllAfterDayPicker {
                    showsAllAfterDayPicker = false
                    isShowingSystemPicker = true
                }
            }) {
                if let day {
                    DayPhotoPicker(day: day, maxSelection: remaining,
                                   onPick: { assets in Task { await load(assets) } },
                                   onShowAll: { showsAllAfterDayPicker = true })
                }
            }
            .onChange(of: pickerItems) { _, items in
                guard !items.isEmpty else { return }
                pickerItems = []
                Task { await load(items) }
            }
        } header: {
            Text("Photos")
        } footer: {
            Text("Photos are stored with your life list and sync through iCloud. A photo's position becomes the sighting's location, and its date fills in an unchanged date.")
        }
    }

    private var remaining: Int { max(1, Self.maxPhotos - photos.count) }

    private func thumbnail(_ photo: EditorPhoto) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                switch photo.source {
                case .saved(let saved):
                    SightingPhotoThumbnail(photo: saved, size: 80)
                case .new:
                    Rectangle().fill(.fill.tertiary)
                        .overlay {
                            if let image = photo.thumbnail {
                                Image(uiImage: image).resizable().scaledToFill()
                            }
                        }
                        .frame(width: 80, height: 80)
                        .clipShape(.rect(cornerRadius: 10))
                }
            }
            Button {
                withAnimation { photos.removeAll { $0.id == photo.id } }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.borderless)
            .padding(4)
            .accessibilityLabel(Text("Remove Photo"))
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        isLoading = true
        defer { isLoading = false }
        var added: [SightingPhotoProcessing.Processed] = []
        for item in items where photos.count < Self.maxPhotos {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            let processed = await Task.detached { SightingPhotoProcessing.process(data) }.value
            guard let processed else { continue }
            append(processed)
            added.append(processed)
        }
        if !added.isEmpty { onPicked(added) }
    }

    private func load(_ assets: [PHAsset]) async {
        isLoading = true
        defer { isLoading = false }
        var added: [SightingPhotoProcessing.Processed] = []
        for asset in assets where photos.count < Self.maxPhotos {
            guard let processed = await PhotoLibrary.processedPhoto(asset) else { continue }
            append(processed)
            added.append(processed)
        }
        if !added.isEmpty { onPicked(added) }
    }

    private func append(_ processed: SightingPhotoProcessing.Processed) {
        let thumbnail = processed.thumbnailData.flatMap(UIImage.init(data:))
        withAnimation { photos.append(EditorPhoto(source: .new(processed), thumbnail: thumbnail)) }
    }
}
