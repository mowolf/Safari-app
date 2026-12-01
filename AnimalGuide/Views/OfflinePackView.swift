import SwiftUI

/// Sheet from the offline button on the region overview: saves the photos of the selected
/// region's animals, and leads to other regions and the saved photos.
struct OfflinePackView: View {
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OfflinePackForm(regionName: catalog.displayName, animals: catalog.animals,
                            initialLocation: catalog.locationFilter, showsSavedPhotos: true)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
    }
}

/// Download options and progress for a list of animals (most observed first).
struct OfflinePackForm: View {
    enum Scope: Hashable { case all, common }

    let regionName: String
    let animals: [Animal]
    /// Adds other regions and the saved photos below the form (the sheet's top level).
    var showsSavedPhotos = false

    @Environment(AnimalLibrary.self) private var library
    @Environment(OfflineDownloader.self) private var downloader
    @State private var scope = Scope.all
    @AppStorage("offlineLargePhotos") private var includeLargePhotos = true
    @State private var savedCount: Int?
    /// Only these groups; empty means all.
    @State private var groups: Set<AnimalGroup> = []
    /// Only animals whose range map includes this place.
    @State private var location: LocationMatch?
    @State private var isLocating = false
    @State private var locationError: String?
    @State private var locationTask: Task<Void, Never>?
    @State private var isPickingOnMap = false

    /// "Most observed" covers the animals a visitor is likely to meet.
    static let commonCount = 500
    /// Range maps are coarse, so a lodge or park counts within ~30 km of a range.
    static let locationTolerance = 0.3

    init(regionName: String, animals: [Animal], initialLocation: LocationMatch? = nil,
         showsSavedPhotos: Bool = false) {
        self.regionName = regionName
        self.animals = animals
        self.showsSavedPhotos = showsSavedPhotos
        _location = State(initialValue: initialLocation)
    }

    private var isFiltered: Bool { !groups.isEmpty || location != nil }

    /// The animals left after the group and location filters, most observed first.
    private var filteredAnimals: [Animal] {
        animals.filter { animal in
            (groups.isEmpty || groups.contains(animal.group))
                && (location?.taxonIDs.contains(animal.id) ?? true)
        }
    }

    private var selectedAnimals: [Animal] {
        let filtered = filteredAnimals
        return scope == .all ? filtered : Array(filtered.prefix(Self.commonCount))
    }

    private var savedCountKey: [Int] { selectedAnimals.map(\.id) }

    private var estimatedBytes: Int64 {
        let perAnimal = OfflineDownloader.detailsBytes + OfflineDownloader.thumbnailBytes
            + (includeLargePhotos ? OfflineDownloader.largePhotoBytes : 0)
        return Int64(selectedAnimals.count) * perAnimal
    }

    /// A download of another region is running: this one has to wait.
    private var isBusyElsewhere: Bool { downloader.isRunning && downloader.regionName != regionName }

    var body: some View {
        Form {
            Section {
                Text("Save photos and descriptions of the animals in \(regionName), so they show without a connection on safari. Animal lists, range maps and characteristics always work offline.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            if downloader.isRunning && !isBusyElsewhere {
                progressSection
            } else {
                groupSection
                locationSection
                optionsSection
                resultSection
                Section {
                    Button {
                        downloader.start(animals: selectedAnimals, includeLargePhotos: includeLargePhotos,
                                         regionName: regionName)
                    } label: {
                        Label(scope == .all && !isFiltered ? LocalizedStringKey("Download All Photos")
                                                           : "Download \(selectedAnimals.count) Animals",
                              systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(selectedAnimals.isEmpty || isBusyElsewhere)
                } footer: {
                    if isBusyElsewhere {
                        Text("\(downloader.regionName) is downloading. Wait until it is done or stop it there.")
                    } else {
                        Text("Keep Animal Guide open while it downloads; the screen stays on until it is done. Photos already saved are skipped, so you can stop and continue later.")
                    }
                }
            }
            if showsSavedPhotos {
                SavedPhotosSection()
            }
        }
        .navigationTitle("Download for Offline Use")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: savedCountKey) { await refreshSavedCount() }
        .sheet(isPresented: $isPickingOnMap) {
            NavigationStack {
                MapLocationPicker(point: Binding(
                    get: { location?.point },
                    set: { point in if let point { setLocation { point } } }
                ))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { isPickingOnMap = false }
                    }
                }
            }
        }
        .onChange(of: downloader.phase) {
            guard !downloader.isRunning else { return }
            Task { await refreshSavedCount() }
        }
    }

    private func refreshSavedCount() async {
        savedCount = nil
        let ids = selectedAnimals.map(\.id)
        savedCount = await Task.detached { OfflineDownloader.savedCount(of: ids) }.value
    }

    // MARK: Filters

    private var groupSection: some View {
        let counts = Dictionary(grouping: animals, by: \.group).mapValues(\.count)
        return Section {
            GroupFilterChips(selection: $groups, counts: counts)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } header: {
            Text("Animal Groups")
        } footer: {
            Text(groups.isEmpty ? LocalizedStringKey("All groups. Tap groups to download only those, e.g. only fish.")
                                : "Only the selected groups.")
        }
    }

    private var locationSection: some View {
        Section {
            if let location {
                HStack(spacing: 12) {
                    SightingMapPreview(point: location.point)
                        .frame(width: 60, height: 60)
                        .clipShape(.rect(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(location.title)
                            .font(.headline)
                            .lineLimit(2)
                        Text("\(location.taxonIDs.count) animals with a range map here")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Remove Location", systemImage: "xmark.circle.fill") {
                        withAnimation { self.location = nil }
                    }
                    .labelStyle(.iconOnly)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .buttonStyle(.borderless)
                }
            }
            if isLocating {
                HStack {
                    Text("Finding animals…").foregroundStyle(.secondary)
                    Spacer()
                    ProgressView()
                }
            } else {
                Button("Current Location", systemImage: "location.fill") {
                    setLocation { try await LocationLookup.currentPosition() }
                }
                Button(location == nil ? LocalizedStringKey("Choose on Map") : "Change on Map", systemImage: "map") {
                    isPickingOnMap = true
                }
            }
            if let locationError {
                Text(locationError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Location")
        } footer: {
            Text(location == nil
                 ? LocalizedStringKey("Anywhere in \(regionName). Choose a place, e.g. your lodge or a national park, to download only the animals living around it.")
                 : "Only animals whose range map includes this place (within about 30 km).")
        }
    }

    private func setLocation(_ position: @escaping @MainActor () async throws -> GeoPoint) {
        locationTask?.cancel()
        isLocating = true
        locationError = nil
        let candidates = Set(animals.map(\.id))
        locationTask = Task {
            do {
                let point = try await position()
                let match = try await library.locationMatch(at: point, among: candidates,
                                                            tolerance: Self.locationTolerance)
                try Task.checkCancellation()
                withAnimation { location = match }
            } catch is CancellationError {
                return
            } catch {
                locationError = error.localizedDescription
            }
            isLocating = false
        }
    }

    // MARK: Options

    private var optionsSection: some View {
        let filteredCount = filteredAnimals.count
        return Section {
            Picker("Animals", selection: $scope) {
                Text(isFiltered ? LocalizedStringKey("All \(filteredCount) matching animals") : "All \(filteredCount) animals")
                    .tag(Scope.all)
                if filteredCount > Self.commonCount {
                    Text("\(Self.commonCount) most observed").tag(Scope.common)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle("Large photos for animal pages", isOn: $includeLargePhotos)
            LabeledContent("Estimated size", value: estimatedBytes.formatted(.byteCount(style: .file)))
            LabeledContent("Already saved") {
                if let savedCount {
                    Text("\(savedCount) of \(selectedAnimals.count)")
                } else {
                    ProgressView()
                }
            }
        } header: {
            Text("Animals")
        }
        .onChange(of: filteredCount) { _, count in
            // The "most observed" choice disappears for short lists.
            if count <= Self.commonCount { scope = .all }
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        switch downloader.phase {
        case .finished(let saved, let failed) where downloader.regionName == regionName:
            Section {
                Label("Saved \(saved) animals of \(downloader.regionName).", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if failed > 0 {
                    Text("\(failed) could not be loaded. Try again with a better connection.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        case .cancelled where downloader.regionName == regionName:
            Section {
                Label("Download stopped. Animals saved so far stay on the device.", systemImage: "pause.circle")
                    .foregroundStyle(.secondary)
            }
        default:
            EmptyView()
        }
    }

    private var progressSection: some View {
        Section {
            OfflineDownloadProgress()
            Button("Stop Download", role: .destructive) { downloader.cancel() }
        } footer: {
            Text("You can close this screen; the download continues while Animal Guide is open.")
        }
    }
}

/// Group chips that can be combined (several groups at once); none selected means all.
private struct GroupFilterChips: View {
    @Binding var selection: Set<AnimalGroup>
    let counts: [AnimalGroup: Int]

    var body: some View {
        FlowLayout(spacing: 8) {
            ForEach(AnimalGroup.allCases.filter { counts[$0, default: 0] > 0 }) { group in
                let isSelected = selection.contains(group)
                Button {
                    withAnimation(.snappy) { selection.formSymmetricDifference([group]) }
                } label: {
                    CompactLabel(Text("\(group.title) \(Text("\(counts[group, default: 0])").foregroundStyle(isSelected ? Color.white.opacity(0.8) : Color.secondary))"),
                                 systemImage: group.symbol, spacing: 6)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .foregroundStyle(isSelected ? .white : .primary)
                        .background(isSelected ? AnyShapeStyle(group.color) : AnyShapeStyle(.fill.tertiary), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }
}

/// Region name, progress bar and count of a running download.
struct OfflineDownloadProgress: View {
    @Environment(OfflineDownloader.self) private var downloader

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Downloading \(downloader.regionName)…")
                .font(.headline)
            ProgressView(value: downloader.fraction)
                .tint(.green)
            Text("\(downloader.completed) of \(downloader.total) animals")
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Toolbar button on the region overview that opens the download sheet. Shows the
/// progress of a running download in place of its icon.
struct OfflineButton: View {
    @Environment(OfflineDownloader.self) private var downloader
    @State private var isShowingSheet = false

    var body: some View {
        Button { isShowingSheet = true } label: {
            if downloader.isRunning {
                ProgressView(value: downloader.fraction)
                    .progressViewStyle(.circular)
                    .tint(.green)
            } else {
                Image(systemName: "arrow.down.circle")
            }
        }
        .accessibilityLabel("Download for Offline Use")
        .accessibilityValue(downloader.isRunning
                            ? Text("\(downloader.completed) of \(downloader.total) animals") : Text(""))
        .sheet(isPresented: $isShowingSheet) {
            OfflinePackView()
        }
    }
}

/// Other regions to download, the size of the saved photos and deleting them.
private struct SavedPhotosSection: View {
    @Environment(OfflineDownloader.self) private var downloader
    @State private var savedPhotosSize: Int64?
    @State private var isClearingPhotos = false

    var body: some View {
        Section {
            NavigationLink {
                OfflineRegionListView()
            } label: {
                Label("Download a Region", systemImage: "globe.europe.africa")
            }
            LabeledContent("Saved Photos") {
                if let savedPhotosSize {
                    Text(savedPhotosSize.formatted(.byteCount(style: .file)))
                } else {
                    ProgressView()
                }
            }
            Button("Delete Saved Photos", systemImage: "trash", role: .destructive) {
                isClearingPhotos = true
                Task {
                    await Task.detached { await OfflineCache.clear() }.value
                    await refresh()
                    isClearingPhotos = false
                }
            }
            .disabled(isClearingPhotos || savedPhotosSize == 0 || downloader.isRunning)
        } header: {
            Text("Photos")
        } footer: {
            Text("Photos and descriptions are saved on this device once they have loaded, so they show again without a connection. Download a Region saves all of them for a country or region before a trip.")
        }
        .task { await refresh() }
        .onChange(of: downloader.phase) {
            guard !downloader.isRunning else { return }
            Task { await refresh() }
        }
    }

    private func refresh() async {
        savedPhotosSize = await Task.detached { OfflineCache.size() }.value
    }
}

// MARK: - Any region

/// Lists every country, subregion and continent to download photos for, without
/// changing the region selected in Explore.
struct OfflineRegionListView: View {
    @Environment(AnimalLibrary.self) private var library
    @Environment(OfflineDownloader.self) private var downloader
    @State private var searchText = ""

    private static let safariCountryCodes = ["KE", "TZ", "ZA", "BW", "NA", "ZM", "ZW", "UG", "RW", "IN", "LK", "EC"]

    var body: some View {
        List {
            if downloader.isRunning {
                Section {
                    OfflineDownloadProgress()
                    Button("Stop Download", role: .destructive) { downloader.cancel() }
                }
            }
            if searchText.isEmpty {
                let favorites = Self.safariCountryCodes.compactMap { library.regionsByID["country:\($0)"] }
                if !favorites.isEmpty {
                    Section("Popular Safari Destinations") {
                        ForEach(favorites) { row(for: $0) }
                    }
                }
                Section("Continents") {
                    ForEach(library.continents) { row(for: $0) }
                }
                ForEach(library.continents) { continent in
                    ForEach(library.subregions(of: continent)) { subregion in
                        Section(subregion.displayName) {
                            row(for: subregion, title: String(localized: "All of \(subregion.displayName)"))
                            ForEach(library.countries(in: subregion)) { row(for: $0) }
                        }
                    }
                }
            } else {
                ForEach(searchResults) { row(for: $0) }
            }
        }
        .overlay {
            if !searchText.isEmpty && searchResults.isEmpty {
                ContentUnavailableView.search(text: searchText)
            }
        }
        .searchable(text: $searchText, prompt: "Country or region")
        .navigationTitle("Download a Region")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var searchResults: [Region] {
        library.regions
            .filter {
                $0.displayName.localizedStandardContains(searchText)
                    || $0.name.localizedStandardContains(searchText)
                    || ($0.isoCode?.caseInsensitiveCompare(searchText) == .orderedSame)
            }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private func row(for region: Region, title: String? = nil) -> some View {
        NavigationLink {
            OfflineRegionView(region: region)
        } label: {
            HStack(spacing: 12) {
                Group {
                    if let flag = region.flag {
                        Text(flag)
                    } else {
                        Image(systemName: region.symbol).foregroundStyle(.tint)
                    }
                }
                .font(.title2)
                .frame(width: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title ?? region.displayName)
                    Text("\(region.taxonCount) species")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Loads a region's animals (most observed there first) and shows the download form.
private struct OfflineRegionView: View {
    let region: Region
    @Environment(AnimalLibrary.self) private var library
    @State private var animals: [Animal]?
    @State private var error: String?

    var body: some View {
        Group {
            if let animals {
                OfflinePackForm(regionName: region.displayName, animals: animals)
            } else if let error {
                ContentUnavailableView("Could Not Load Animals", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                ProgressView()
            }
        }
        .task(id: region.id) {
            do {
                animals = try await library.animals(in: region)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
