import SwiftUI

/// Sheet from the offline button on the region overview: saves media for the selected
/// region's animals and leads to other regions and storage settings.
///
/// The sheet filters its own copy of the region, starting from the overview's endemic and
/// location filters, so choosing what to download leaves Explore as it is.
struct OfflinePackView: View {
    @Environment(RegionCatalog.self) private var catalog
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var packCatalog: RegionCatalog?

    var body: some View {
        NavigationStack {
            Group {
                if let packCatalog {
                    OfflinePackForm(showsSavedMedia: true)
                        .environment(packCatalog)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Offline Downloads")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
        }
        .task {
            guard packCatalog == nil else { return }
            let copy = RegionCatalog(regions: catalog.regions)
            await copy.load(using: library)
            copy.endemicOnly = catalog.endemicOnly
            copy.traitFilters = catalog.traitFilters
            if let point = catalog.locationFilter?.point { copy.filter(at: point) }
            packCatalog = copy
        }
    }
}

/// What to download for the region in the environment (most observed first): the list
/// filters (group, endemic, location) narrow the animals down, like in every animal list.
struct OfflinePackForm: View {
    enum Scope: Hashable { case all, common }

    /// Adds other regions and storage settings below the form (the sheet's top level).
    var showsSavedMedia = false

    @Environment(RegionCatalog.self) private var catalog
    @Environment(OfflineDownloader.self) private var downloader
    @Environment(AnimalLibrary.self) private var library
    @State private var scope = Scope.all
    @AppStorage("offlineLargePhotos") private var includeLargePhotos = true
    @AppStorage("offlineSounds") private var includeSounds = false
    @State private var savedCount: Int?
    /// Bundled recordings of the selected animals that the licence policy allows.
    @State private var recordingCount: Int?
    @State private var isShowingFilters = false

    /// "Most observed" covers the animals a visitor is likely to meet.
    static let commonCount = 500

    private var regionName: String { catalog.displayName }
    private var groupFilter: AnimalGroup? { catalog.listGroupFilter }

    /// The region's animals after the endemic and location filters (all groups).
    private var regionAnimals: [Animal] {
        catalog.isLoadingTraitFilters ? [] : catalog.animals(in: .root)
    }

    /// The animals left after every filter, most observed first.
    private var filteredAnimals: [Animal] {
        let animals = regionAnimals
        guard let groupFilter else { return animals }
        return animals.filter { $0.group == groupFilter }
    }

    private var selectedAnimals: [Animal] {
        let filtered = filteredAnimals
        return scope == .all ? filtered : Array(filtered.prefix(Self.commonCount))
    }

    private var activeFilters: [ActiveFilter] { ActiveFilter.region(catalog) }
    private var isFiltering: Bool { groupFilter != nil || !activeFilters.isEmpty }

    private var estimatedBytes: Int64 {
        let perAnimal = OfflineDownloader.detailsBytes + OfflineDownloader.articleBytes + OfflineDownloader.thumbnailBytes
            + (includeLargePhotos ? OfflineDownloader.largePhotoBytes : 0)
        let sounds = includeSounds ? Int64(recordingCount ?? 0) * OfflineDownloader.soundBytes : 0
        return Int64(selectedAnimals.count) * perAnimal + sounds
    }

    /// A download of another region is running: this one has to wait.
    private var isBusyElsewhere: Bool { downloader.isRunning && downloader.regionName != regionName }
    private var isRunningHere: Bool { downloader.isRunning && !isBusyElsewhere }

    var body: some View {
        let groupCounts = Dictionary(grouping: regionAnimals, by: \.group).mapValues(\.count)

        Form {
            Section {
                Label {
                    Group {
                        if let location = catalog.locationFilter {
                            Text("Saves the **photos** and full Wikipedia articles of the animals living near \(location.title) on this device. Lists, range maps and characteristics work offline anyway.")
                        } else {
                            Text("Saves the **photos** and full Wikipedia articles of the animals in \(regionName) on this device. Lists, range maps and characteristics work offline anyway.")
                        }
                    }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "photo.stack")
                        .foregroundStyle(.blue)
                }
            }

            if isRunningHere {
                progressSection
            } else {
                Section {
                    VStack(spacing: 0) {
                        GroupFilterBar(selection: Bindable(catalog).listGroupFilter, counts: groupCounts)
                        ActiveFiltersRow(filters: activeFilters, alwaysShowsClearAll: groupFilter != nil,
                                         clearAll: clearFilters)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                Section {
                    LocationFilterRow()
                } footer: {
                    Text("Use your position or a place on the map, e.g. your lodge, to save only the animals living there.")
                }
                optionsSection
                resultSection
            }

            if showsSavedMedia {
                SavedMediaSection(onClear: refreshSavedCount)
            }
        }
        .contentMargins(.top, 8, for: .scrollContent)
        .safeAreaInset(edge: .bottom) {
            if !isRunningHere {
                downloadButton
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                FilterButton(isFiltering: isFiltering) { isShowingFilters = true }
                    .disabled(isRunningHere)
            }
        }
        .sheet(isPresented: $isShowingFilters) {
            AnimalFilterSheet(groups: (counts: groupCounts, selection: Bindable(catalog).listGroupFilter),
                              showsTraitFilters: true, showsRegionFilters: true,
                              resultCount: filteredAnimals.count,
                              isFiltering: isFiltering,
                              clearAll: clearFilters)
        }
        .task(id: catalog.traitFilters.isEmpty) {
            if !catalog.traitFilters.isEmpty { await catalog.loadTraits() }
        }
        .task(id: selectedAnimals.map(\.id)) { await refreshSavedCount() }
        .onChange(of: includeSounds) {
            Task { await refreshSavedCount() }
        }
        .onChange(of: includeLargePhotos) {
            Task { await refreshSavedCount() }
        }
        .onChange(of: downloader.phase) {
            guard !downloader.isRunning else { return }
            Task { await refreshSavedCount() }
        }
        .onChange(of: filteredAnimals.count) { _, count in
            // The "most observed" choice disappears for short lists.
            if count <= Self.commonCount { scope = .all }
        }
    }

    private func clearFilters() {
        withAnimation {
            catalog.listGroupFilter = nil
            catalog.endemicOnly = false
            catalog.traitFilters = BrowseTraitFilters()
            if catalog.locationFilter != nil { catalog.clearLocationFilter() }
        }
    }

    private func refreshSavedCount() async {
        savedCount = nil
        let ids = selectedAnimals.map(\.id)
        let includesSounds = includeSounds
        let largePhotos = includeLargePhotos
        // The recording lists come from the bundled catalog, so this needs no connection.
        let soundLists = (try? await library.sounds(for: ids)) ?? [:]
        let count = await Task.detached {
            OfflineDownloader.savedCount(of: ids, includeLargePhotos: largePhotos,
                                         sounds: includesSounds ? soundLists : nil)
        }.value
        guard !Task.isCancelled, includesSounds == includeSounds, largePhotos == includeLargePhotos,
              ids == selectedAnimals.map(\.id) else { return }
        savedCount = count
        recordingCount = soundLists.values.reduce(0) { $0 + $1.offline.count }
    }

    // MARK: Sections

    private var optionsSection: some View {
        let filteredCount = filteredAnimals.count
        return Section {
            Picker("Animals", selection: $scope) {
                Text(isFiltering ? LocalizedStringKey("All \(filteredCount) matching animals") : "All \(filteredCount) animals")
                    .tag(Scope.all)
                if filteredCount > Self.commonCount {
                    Text("\(Self.commonCount) most observed").tag(Scope.common)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Toggle(isOn: $includeLargePhotos) {
                Text("Large photos")
                Text("For animal pages; small ones are always saved.")
            }
            Toggle(isOn: $includeSounds) {
                Text("Download Sounds")
                if let recordingCount {
                    Text("\(recordingCount) recordings, up to 2 per animal.")
                } else {
                    Text("Up to 2 recordings per animal.")
                }
            }
            LabeledContent("Already saved") {
                if let savedCount {
                    Text("\(savedCount) of \(selectedAnimals.count)")
                } else {
                    ProgressView()
                }
            }
            LabeledContent {
                Text("≈ \(estimatedBytes.formatted(.byteCount(style: .file)))")
            } label: {
                Text("Download size")
            }
        } header: {
            Text("Download Options")
        } footer: {
            if isBusyElsewhere {
                Text("\(downloader.regionName) is downloading. Wait until it is done or stop it there.")
            } else {
                Text("Keep the app open while it downloads. Saved files are skipped, so you can stop and continue later.")
            }
        }
        .monospacedDigit()
    }

    private var downloadButton: some View {
        Button {
            downloader.start(animals: selectedAnimals, includeLargePhotos: includeLargePhotos,
                             includeSounds: includeSounds, regionName: regionName, library: library)
        } label: {
            Label {
                if includeSounds {
                    Text("Download Photos and Sounds for \(selectedAnimals.count) Animals")
                } else {
                    Text("Download Photos of \(selectedAnimals.count) Animals")
                }
            } icon: {
                Image(systemName: "arrow.down.circle.fill")
            }
            .font(.headline)
            .contentTransition(.numericText())
            .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.glassProminent)
        .frame(maxWidth: 520)
        .disabled(selectedAnimals.isEmpty || isBusyElsewhere || catalog.isUpdatingLocation)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    @ViewBuilder
    private var resultSection: some View {
        switch downloader.phase {
        case .finished(let saved, let failed) where downloader.regionName == regionName:
            Section {
                if failed > 0 {
                    Label("Download Incomplete", systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.orange)
                    Text("\(failed) animals still need files. Download again to retry the missing files.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Saved \(saved) animals of \(downloader.regionName).", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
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

/// Region name, progress bar and count of a running download.
struct OfflineDownloadProgress: View {
    @Environment(OfflineDownloader.self) private var downloader

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Downloading \(downloader.regionName)…")
                .font(.headline)
            ProgressView(value: downloader.fraction)
                .tint(.accentColor)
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
                    .tint(.accentColor)
            } else {
                Image(systemName: "arrow.down.circle")
            }
        }
        .accessibilityLabel("Offline Downloads")
        .accessibilityValue(downloader.isRunning
                            ? Text("\(downloader.completed) of \(downloader.total) animals") : Text(""))
        .sheet(isPresented: $isShowingSheet) {
            OfflinePackView()
        }
    }
}

/// Other regions to download and controls for offline storage.
private struct SavedMediaSection: View {
    let onClear: () async -> Void

    @Environment(OfflineDownloader.self) private var downloader
    @State private var savedMediaSize: Int64?
    @State private var isClearingMedia = false

    var body: some View {
        Section {
            NavigationLink {
                OfflineRegionListView()
            } label: {
                Label("Other Regions", systemImage: "globe.europe.africa")
            }
            LabeledContent("Saved Media") {
                if let savedMediaSize {
                    Text(savedMediaSize.formatted(.byteCount(style: .file)))
                } else {
                    ProgressView()
                }
            }
            Button("Delete Saved Media", systemImage: "trash", role: .destructive) {
                isClearingMedia = true
                Task {
                    await Task.detached { await OfflineCache.clear() }.value
                    await refresh()
                    await onClear()
                    isClearingMedia = false
                }
            }
            .disabled(isClearingMedia || savedMediaSize == 0 || downloader.isRunning)
        } header: {
            Text("On This Device")
        } footer: {
            Text("Photos and sounds you have already opened are saved too.")
        }
        .task { await refresh() }
        .onChange(of: downloader.phase) {
            guard !downloader.isRunning else { return }
            Task { await refresh() }
        }
    }

    private func refresh() async {
        savedMediaSize = await Task.detached { OfflineCache.size() }.value
    }
}

// MARK: - Any region

/// Lists every country, subregion and continent to download media for, without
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
    @State private var catalog: RegionCatalog?

    var body: some View {
        Group {
            if let catalog, !catalog.isLoading {
                if let error = catalog.loadError {
                    ContentUnavailableView("Could Not Load Animals", systemImage: "exclamationmark.triangle",
                                           description: Text(error))
                } else {
                    OfflinePackForm()
                        .environment(catalog)
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(region.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: region.id) {
            let catalog = RegionCatalog(regions: [region])
            self.catalog = catalog
            await catalog.load(using: library)
        }
    }
}
