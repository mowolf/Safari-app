import SwiftUI

/// Sheet from the region overview: saves the photos of the selected region's animals.
struct OfflinePackView: View {
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OfflinePackForm(regionName: catalog.displayName, animals: catalog.animals)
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

    @Environment(OfflineDownloader.self) private var downloader
    @State private var scope = Scope.all
    @AppStorage("offlineLargePhotos") private var includeLargePhotos = true
    @State private var savedCount: Int?

    /// "Most observed" covers the animals a visitor is likely to meet.
    static let commonCount = 500

    private var selectedAnimals: [Animal] {
        scope == .all ? animals : Array(animals.prefix(Self.commonCount))
    }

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
                optionsSection
                resultSection
                Section {
                    Button {
                        downloader.start(animals: selectedAnimals, includeLargePhotos: includeLargePhotos,
                                         regionName: regionName)
                    } label: {
                        Label(scope == .all ? LocalizedStringKey("Download All Photos") : "Download \(selectedAnimals.count) Animals",
                              systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(selectedAnimals.isEmpty || isBusyElsewhere)
                } footer: {
                    if isBusyElsewhere {
                        Text("\(downloader.regionName) is downloading. Wait until it is done or stop it there.")
                    } else {
                        Text("Keep Animal Guide open while it downloads; the screen stays on until it is done. Photos already saved are skipped, so you can stop and continue later. Downloaded photos can be deleted in Settings.")
                    }
                }
            }
        }
        .navigationTitle("Download for Offline Use")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: scope) { await refreshSavedCount() }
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

    private var optionsSection: some View {
        Section {
            Picker("Animals", selection: $scope) {
                Text("All \(animals.count) animals").tag(Scope.all)
                if animals.count > Self.commonCount {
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

/// Row on the region overview that opens the download sheet and shows its progress.
struct OfflineDownloadRow: View {
    @Environment(RegionCatalog.self) private var catalog
    @Environment(OfflineDownloader.self) private var downloader
    @State private var isShowingSheet = false

    private var isDownloadingHere: Bool { downloader.isRunning && downloader.regionName == catalog.displayName }

    var body: some View {
        Button { isShowingSheet = true } label: {
            HStack(spacing: 14) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.blue, in: .rect(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Download for Offline Use")
                        .font(.headline)
                    if isDownloadingHere {
                        ProgressView(value: downloader.fraction)
                            .tint(.green)
                        Text("\(downloader.completed) of \(downloader.total) animals")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Photos of all \(catalog.animals.count) animals for the trip")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 4)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .sheet(isPresented: $isShowingSheet) {
            OfflinePackView()
        }
    }
}

// MARK: - Any region, from Settings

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
