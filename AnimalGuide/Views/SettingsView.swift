import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// App settings: life list backup (export / import), catalog info and data sources.
struct SettingsView: View {
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(OfflineDownloader.self) private var offlineDownloader
    @Query private var records: [SeenAnimal]
    @Query private var tags: [AnimalTag]

    @State private var exportDocument: LifeListDocument?
    @State private var isImporting = false
    @State private var alert: AlertMessage?
    @State private var savedPhotosSize: Int64?
    @State private var isClearingPhotos = false
    @State private var isShowingIntroduction = false

    private struct AlertMessage: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private var sightingCount: Int { records.reduce(0) { $0 + $1.allSightings.count } }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    AppIconRow()
                    Button("Show Introduction", systemImage: "sparkles") { isShowingIntroduction = true }
                }
                lifeListSection
                savedPhotosSection
                catalogSection
                sourcesSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileExporter(isPresented: Binding(get: { exportDocument != nil },
                                               set: { if !$0 { exportDocument = nil } }),
                          document: exportDocument,
                          contentType: .json,
                          defaultFilename: exportFilename) { result in
                if case .failure(let error) = result {
                    alert = AlertMessage(title: String(localized: "Export Failed"), message: error.localizedDescription)
                }
            }
            .fullScreenCover(isPresented: $isShowingIntroduction) {
                OnboardingView()
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                importFile(result)
            }
            .alert(alert?.title ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } }),
                   presenting: alert) { _ in
                Button("OK") {}
            } message: { alert in
                Text(alert.message)
            }
        }
    }

    // MARK: Sections

    private var lifeListSection: some View {
        Section {
            LabeledContent("Animals", value: records.count.formatted())
            LabeledContent("Sightings", value: sightingCount.formatted())
            Button("Export Life List", systemImage: "square.and.arrow.up", action: export)
                .disabled(records.isEmpty)
            Button("Import Life List", systemImage: "square.and.arrow.down") { isImporting = true }
        } header: {
            Text("Life List")
        } footer: {
            Text("Your life list syncs through iCloud to your other devices. Exports every animal on your life list with its sightings, notes and tags as a JSON file (without photos). Importing adds the animals, sightings and tags from such a file; nothing on your list is removed or overwritten.")
        }
    }

    private var savedPhotosSection: some View {
        Section {
            LabeledContent("Saved Photos") {
                if let savedPhotosSize {
                    Text(savedPhotosSize.formatted(.byteCount(style: .file)))
                } else {
                    ProgressView()
                }
            }
            NavigationLink {
                OfflineRegionListView()
            } label: {
                Label("Download a Region", systemImage: "arrow.down.circle")
            }
            Button("Delete Saved Photos", systemImage: "trash", role: .destructive) {
                isClearingPhotos = true
                Task {
                    await Task.detached { await OfflineCache.clear() }.value
                    savedPhotosSize = await Task.detached { OfflineCache.size() }.value
                    isClearingPhotos = false
                }
            }
            .disabled(isClearingPhotos || savedPhotosSize == 0 || offlineDownloader.isRunning)
        } header: {
            Text("Photos")
        } footer: {
            Text("Photos and descriptions are saved on this device once they have loaded, so they show again without a connection. Download a Region saves all of them for a country or region before a trip.")
        }
        .task {
            savedPhotosSize = await Task.detached { OfflineCache.size() }.value
        }
    }

    private var catalogSection: some View {
        Section("Catalog") {
            LabeledContent("Animals", value: library.info["taxa"] ?? "–")
            LabeledContent("Regions", value: library.info["regions"] ?? "–")
            LabeledContent("Range map version", value: library.info["geomodel_version"] ?? "–")
            if let built = library.info["built_at"] {
                LabeledContent("Built", value: built)
            }
            LabeledContent("Version", value: appVersion)
        }
    }

    @ViewBuilder
    private var sourcesSection: some View {
        Section {
            Link("iNaturalist Taxonomy", destination: URL(string: "https://www.inaturalist.org/taxa/inaturalist-taxonomy.dwca.zip")!)
            Link("iNaturalist Open Range Maps", destination: URL(string: "https://www.inaturalist.org/pages/range_maps")!)
            Link("Natural Earth country borders", destination: URL(string: "https://www.naturalearthdata.com")!)
        } header: {
            Text("Data Sources")
        } footer: {
            Text("Animal names and taxonomy come from the iNaturalist taxonomy export. Which animals live in a region is derived from the iNaturalist Open Range Maps (CC BY 4.0), intersected with Natural Earth country borders. Small spill-overs of a range across a border are ignored. Range maps are model estimates, so lists may include vagrants or miss rare species. Photos are loaded from iNaturalist and belong to their credited authors.")
        }

        Section {
            Link("AVONET (birds)", destination: URL(string: "https://doi.org/10.1111/ele.13898")!)
            Link("EltonTraits (birds and mammals)", destination: URL(string: "https://doi.org/10.1890/13-1917.1")!)
            Link("PanTHERIA (mammals)", destination: URL(string: "https://doi.org/10.1890/08-1494.1")!)
            Link("Amniote Life History Database", destination: URL(string: "https://doi.org/10.1890/15-0846R.1")!)
            Link("AmphiBIO (amphibians)", destination: URL(string: "https://doi.org/10.1038/sdata.2017.123")!)
            Link("FishBase (fish)", destination: URL(string: "https://www.fishbase.se")!)
            Link("Plumage colouration, Dale et al. 2015", destination: URL(string: "https://doi.org/10.1038/nature15509")!)
            Link("RESOLVE Ecoregions 2017", destination: URL(string: "https://ecoregions.appspot.com")!)
            Link("Wikipedia", destination: URL(string: "https://en.wikipedia.org")!)
        } header: {
            Text("Animal Characteristics")
        } footer: {
            Text("Size, sex differences, habitat, activity and diet come from these open trait datasets, matched by scientific name. Biomes are measured by laying each range map over the RESOLVE Ecoregions 2017 map (CC BY 4.0). Colours and patterns are read from English Wikipedia descriptions. Values are typical for the species and can be missing, especially for insects and other invertebrates.")
        }
    }

    // MARK: Export / import

    private var exportFilename: String {
        "Animal Guide Life List \(Date.now.formatted(.iso8601.year().month().day()))"
    }

    private func export() {
        do {
            exportDocument = LifeListDocument(data: try LifeListArchive(records: records, tags: tags).encoded())
        } catch {
            alert = AlertMessage(title: String(localized: "Export Failed"), message: error.localizedDescription)
        }
    }

    private func importFile(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let archive = try LifeListArchive.decode(try Data(contentsOf: url))
            let imported = try modelContext.importLifeList(archive)
            alert = AlertMessage(
                title: String(localized: "Life List Imported"),
                message: String(localized: "New animals: \(imported.newAnimals)\nNew sightings: \(imported.newSightings)\nNew tagged animals: \(imported.newTaggedAnimals)"))
        } catch {
            alert = AlertMessage(title: String(localized: "Import Failed"), message: error.localizedDescription)
        }
    }
}

/// Toolbar button that opens the settings sheet.
struct SettingsButton: View {
    @State private var isShowingSettings = false

    var body: some View {
        Button("Settings", systemImage: "gearshape") { isShowingSettings = true }
            .sheet(isPresented: $isShowingSettings) {
                SettingsView()
            }
    }
}
