import Photos
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// A photo picked from the library, through PhotoKit (the app's own picker) or, after
/// "Show All Photos", the system picker; or one opened in the app from another app's share sheet.
enum PickedPhoto: Equatable {
    case asset(PHAsset)
    case item(PhotosPickerItem)
    case shared(SharedPhoto)

    var id: String {
        switch self {
        case .asset(let asset): "asset-\(asset.localIdentifier)"
        case .item(let item): "item-\(item.itemIdentifier ?? "")"
        case .shared(let photo): "shared-\(photo.id)"
        }
    }

    /// The photo scaled down for a sighting, with its date and position.
    @MainActor func processed() async -> SightingPhotoProcessing.Processed? {
        switch self {
        case .asset(let asset):
            return await PhotoLibrary.processedPhoto(asset)
        case .item(let item):
            guard let data = try? await item.loadTransferable(type: Data.self) else { return nil }
            return await Task.detached { SightingPhotoProcessing.process(data) }.value
        case .shared(let photo):
            return await Task.detached { SightingPhotoProcessing.process(photo.data) }.value
        }
    }
}

/// A photo shared to this app: through the share extension (`SharedPhotoInbox`) or opened as a file
/// (the image document type in Info.plist).
struct SharedPhoto: Equatable, Sendable, Identifiable {
    let id = UUID()
    let data: Data

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    /// Reads the file and deletes the copy made for the app in an Inbox folder. Nil if it can't be read.
    init?(url: URL) {
        self.init(url: url, removingInboxCopy: true)
    }

    /// `removingInboxCopy` false: a file the user picked themselves, which stays where it is.
    init?(url: URL, removingInboxCopy: Bool) {
        guard url.isFileURL else { return nil }
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return nil }
        self.data = data
        if removingInboxCopy, url.deletingLastPathComponent().lastPathComponent == "Inbox" {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

extension View {
    /// Picks photos from the library, showing the photos of animals first (of plants and fungi
    /// when the app shows those; and only those of `day`, when given). "Show All Photos" opens the
    /// system picker.
    func libraryPhotoPicker(isPresented: Binding<Bool>, day: Date? = nil, maxSelection: Int = 1,
                            onPick: @escaping ([PickedPhoto]) -> Void) -> some View {
        modifier(LibraryPhotoPickerModifier(isPresented: isPresented, day: day,
                                            maxSelection: maxSelection, onPick: onPick))
    }
}

private struct LibraryPhotoPickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let day: Date?
    let maxSelection: Int
    let onPick: ([PickedPhoto]) -> Void

    /// Picked in the library picker, handed over once it has closed (so the caller can
    /// present the next screen).
    @State private var picked: [PHAsset] = []
    /// "Show All Photos": open the system picker once the library picker has closed.
    @State private var showsSystemPickerNext = false
    @State private var isShowingSystemPicker = false
    @State private var systemItems: [PhotosPickerItem] = []
    /// On a Mac: "Open File…" opens the file picker once the library picker has closed.
    @State private var opensFilesNext = false
    @State private var isImportingFiles = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented, onDismiss: {
                if !picked.isEmpty {
                    let assets = picked
                    picked = []
                    onPick(assets.map(PickedPhoto.asset))
                } else if showsSystemPickerNext {
                    showsSystemPickerNext = false
                    isShowingSystemPicker = true
                } else if opensFilesNext {
                    opensFilesNext = false
                    isImportingFiles = true
                }
            }) {
                LibraryPhotoPicker(day: day, maxSelection: maxSelection,
                                   onPick: { picked = $0 },
                                   onShowAll: { showsSystemPickerNext = true },
                                   onOpenFiles: { opensFilesNext = true })
            }
            // Photos from anywhere on the Mac (raw files too), with their date and position.
            .fileImporter(isPresented: $isImportingFiles, allowedContentTypes: [.image, .rawImage],
                          allowsMultipleSelection: maxSelection > 1) { result in
                guard case .success(let urls) = result, !urls.isEmpty else { return }
                Task {
                    let photos = await Task.detached {
                        urls.prefix(maxSelection).compactMap { SharedPhoto(url: $0, removingInboxCopy: false) }
                    }.value
                    if !photos.isEmpty { onPick(photos.map(PickedPhoto.shared)) }
                }
            }
            .photosPicker(isPresented: $isShowingSystemPicker, selection: $systemItems,
                          maxSelectionCount: maxSelection, matching: .images,
                          preferredItemEncoding: .current)
            .onChange(of: systemItems) { _, items in
                guard !items.isEmpty else { return }
                systemItems = []
                onPick(items.map(PickedPhoto.item))
            }
    }
}

/// The library's photos read through PhotoKit: only those showing an animal, only those
/// showing a plant or fungus, or all (found on the device by `NaturePhotoFilter`, newest first
/// and filling in while the library is looked through). With a `day`, only that day's photos. The system
/// photo picker can filter neither by content nor by date; "Show All Photos" falls back to it.
struct LibraryPhotoPicker: View {
    let day: Date?
    let maxSelection: Int
    var onPick: ([PHAsset]) -> Void
    var onShowAll: () -> Void
    /// "Open File…", offered only when the app runs on a Mac.
    var onOpenFiles: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @State private var assets: PHFetchResult<PHAsset>?
    @State private var scan: NaturePhotoScan?
    @State private var didLoad = false
    @Environment(\.kingdom) private var kingdom
    /// The tab chosen here; until then the one of the app's animals/plants switch.
    @State private var chosenFilter: Filter?
    /// In the order they were tapped.
    @State private var selection: [PHAsset] = []

    private enum Filter: Hashable {
        case only(Kingdom), everything
    }

    private var filter: Filter { chosenFilter ?? .only(kingdom) }

    private var title: String {
        if let day { return day.formatted(date: .long, time: .omitted) }
        return maxSelection == 1 ? String(localized: "Choose Photo") : String(localized: "Photos")
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .safeAreaBar(edge: .top) {
                    if let assets, assets.count > 0 { filterBar }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel", systemImage: "xmark") { dismiss() }
                    }
                    if maxSelection > 1 {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Add") {
                                onPick(selection)
                                dismiss()
                            }
                            .disabled(selection.isEmpty)
                        }
                    }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Show All Photos", systemImage: "photo.on.rectangle", action: showAll)
                    }
                    if ProcessInfo.processInfo.isiOSAppOnMac {
                        ToolbarItem(placement: .bottomBar) {
                            Button("Open File…", systemImage: "folder") {
                                onOpenFiles()
                                dismiss()
                            }
                        }
                    }
                }
        }
        .task { await load() }
    }

    private var filterBar: some View {
        VStack(spacing: 6) {
            Picker("Show", selection: Binding { filter } set: { chosenFilter = $0 }) {
                Text("Animals").tag(Filter.only(.animals))
                Text("Plants").tag(Filter.only(.plants))
                Text("All").tag(Filter.everything)
            }
            .pickerStyle(.segmented)
            if filter != .everything, let scan, !scan.isFinished {
                ProgressView(value: Double(scan.checkedCount), total: Double(max(scan.total, 1))) {
                    Text("Looking for animals and plants… \(scan.checkedCount) of \(scan.total)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if status == .limited {
                Text("Only the photos you shared with Wildtome are shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private var content: some View {
        if !didLoad {
            ProgressView()
        } else if status != .authorized && status != .limited {
            ContentUnavailableView {
                Label("No Access to Photos", systemImage: "photo.badge.exclamationmark")
            } description: {
                Text(day == nil
                     ? LocalizedStringKey("Allow Wildtome to read your photos in Settings to find your photos of animals and plants, or pick from all photos.")
                     : "Allow Wildtome to read your photos in Settings to see the photos of this day, or pick from all photos.")
            } actions: {
                Button("Show All Photos", action: showAll)
                    .buttonStyle(.glassProminent)
            }
        } else if let assets, assets.count > 0 {
            if case .only(let shown) = filter {
                filteredGrid(assets, showing: shown)
            } else {
                grid(assets, indexes: Array(0..<assets.count))
            }
        } else {
            ContentUnavailableView {
                Label(day == nil ? LocalizedStringKey("No Photos") : "No Photos on This Day",
                      systemImage: "photo.on.rectangle.angled")
            } description: {
                if status == .limited {
                    Text("Only the photos you shared with Wildtome are shown.")
                }
            } actions: {
                Button("Show All Photos", action: showAll)
                    .buttonStyle(.glassProminent)
            }
        }
    }

    @ViewBuilder
    private func filteredGrid(_ assets: PHFetchResult<PHAsset>, showing kingdom: Kingdom) -> some View {
        if let indexes = scan?.matches[kingdom], !indexes.isEmpty {
            grid(assets, indexes: indexes)
        } else if let scan, !scan.isFinished {
            ProgressView()
        } else {
            ContentUnavailableView {
                Label(kingdom == .animals ? LocalizedStringKey("No Photos of Animals") : "No Photos of Plants",
                      systemImage: kingdom == .animals ? "pawprint" : "leaf")
            } description: {
                Text("Animals and plants are recognized on your device. Photos where they are small or hard to make out are only shown under All.")
            } actions: {
                Button("Show All") { chosenFilter = .everything }
                    .buttonStyle(.glassProminent)
            }
        }
    }

    private func grid(_ assets: PHFetchResult<PHAsset>, indexes: [Int]) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 2)], spacing: 2) {
                ForEach(indexes, id: \.self) { index in
                    cell(assets.object(at: index))
                }
            }
        }
    }

    private func cell(_ asset: PHAsset) -> some View {
        let order = selection.firstIndex { $0.localIdentifier == asset.localIdentifier }
        return Button {
            tap(asset)
        } label: {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { LibraryThumbnail(asset: asset) }
                .clipped()
                .overlay(alignment: .topTrailing) {
                    if let order {
                        Text("\(order + 1)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Color.accentColor, in: .circle)
                            .overlay(Circle().stroke(.white, lineWidth: 2))
                            .padding(6)
                    }
                }
                .opacity(order == nil && maxSelection > 1 && selection.count >= maxSelection ? 0.5 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(asset.creationDate?.formatted(date: day == nil ? .abbreviated : .omitted,
                                                               time: .shortened) ?? ""))
        .accessibilityAddTraits(order != nil ? .isSelected : [])
    }

    private func tap(_ asset: PHAsset) {
        if maxSelection == 1 {
            onPick([asset])
            dismiss()
        } else if let index = selection.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) {
            selection.remove(at: index)
        } else if selection.count < maxSelection {
            selection.append(asset)
        }
    }

    private func showAll() {
        onShowAll()
        dismiss()
    }

    private func load() async {
        if status == .notDetermined {
            status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        guard status == .authorized || status == .limited else {
            didLoad = true
            return
        }
        let options = PHFetchOptions()
        if let day {
            let start = Calendar.current.startOfDay(for: day)
            let end = Calendar.current.date(byAdding: .day, value: 1, to: start) ?? start
            options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@",
                                            start as NSDate, end as NSDate)
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        } else {
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        }
        let result = PHAsset.fetchAssets(with: .image, options: options)
        let scan = NaturePhotoScan(assets: result)
        assets = result
        self.scan = scan
        didLoad = true
        await scan.run()
    }
}

/// Looks through a fetch result for photos of animals, plants and fungi: remembered verdicts
/// first, then the rest with Vision, a few at a time. Stops when its task is cancelled.
@MainActor @Observable
final class NaturePhotoScan {
    let assets: PHFetchResult<PHAsset>
    /// Indexes into `assets` of the photos showing animals, and plants or fungi, in fetch order.
    private(set) var matches: [Kingdom: [Int]] = [:]
    private(set) var checkedCount = 0
    private(set) var isFinished = false
    var total: Int { assets.count }

    @ObservationIgnored private var pending: [Int] = []
    @ObservationIgnored private var nextPending = 0

    init(assets: PHFetchResult<PHAsset>) {
        self.assets = assets
    }

    func run() async {
        let remembered = await NaturePhotoFilter.shared.allVerdicts()
        var found: [Kingdom: [Int]] = [:]
        var checked = 0
        for index in 0..<assets.count {
            let asset = assets.object(at: index)
            if asset.mediaSubtypes.contains(.photoScreenshot) {
                checked += 1
            } else if let verdict = remembered[asset.localIdentifier],
                      verdict.modified == NaturePhotoFilter.modificationStamp(of: asset) {
                for kingdom in Kingdom.allCases where verdict.contents.shows(kingdom) {
                    found[kingdom, default: []].append(index)
                }
                checked += 1
            } else {
                pending.append(index)
            }
            if index % 500 == 499 {
                matches = found
                checkedCount = checked
                await Task.yield()
                if Task.isCancelled { return }
            }
        }
        matches = found
        checkedCount = checked
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<3 {
                group.addTask { await self.work() }
            }
        }
        await NaturePhotoFilter.shared.save()
        if !Task.isCancelled { isFinished = true }
    }

    private func work() async {
        while !Task.isCancelled, nextPending < pending.count {
            let index = pending[nextPending]
            nextPending += 1
            let asset = assets.object(at: index)
            let id = asset.localIdentifier
            let modified = NaturePhotoFilter.modificationStamp(of: asset)
            let contents = await Task.detached(priority: .userInitiated) {
                NaturePhotoFilter.contents(localIdentifier: id)
            }.value
            checkedCount += 1
            guard let contents else { continue }
            await NaturePhotoFilter.shared.record(contents, for: id, modified: modified)
            for kingdom in Kingdom.allCases where contents.shows(kingdom) {
                let known = matches[kingdom] ?? []
                matches[kingdom, default: []].insert(index, at: known.firstIndex { $0 > index } ?? known.count)
            }
        }
    }
}

/// A square thumbnail of a library photo.
private struct LibraryThumbnail: View {
    let asset: PHAsset
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(.fill.tertiary)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .task(id: asset.localIdentifier) {
                image = await PhotoLibrary.thumbnail(of: asset, side: 120 * displayScale)
            }
    }
}

@MainActor
enum PhotoLibrary {
    static func thumbnail(of asset: PHAsset, side: CGFloat) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat  // one callback
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            // @Sendable: PhotoKit calls back on its own queue.
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFill, options: options) { @Sendable image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    /// The photo's data, scaled down for a sighting. Position and date come from the library,
    /// which also knows them when the file's metadata doesn't.
    static func processedPhoto(_ asset: PHAsset) async -> SightingPhotoProcessing.Processed? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        let data: Data? = await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { @Sendable data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
        guard let data else { return nil }
        let libraryLocation = asset.location.map { GeoPoint($0.coordinate) }
        let libraryDate = asset.creationDate
        guard let processed = await Task.detached(operation: { SightingPhotoProcessing.process(data) }).value
        else { return nil }
        return SightingPhotoProcessing.Processed(imageData: processed.imageData,
                                                 thumbnailData: processed.thumbnailData,
                                                 takenAt: libraryDate ?? processed.takenAt,
                                                 takenMinute: processed.takenMinute,
                                                 location: libraryLocation ?? processed.location)
    }
}
