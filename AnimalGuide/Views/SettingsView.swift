import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// App settings: life list backup (export / import), catalog info and data sources.
struct SettingsView: View {
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncMonitor.self) private var syncMonitor
    @Query private var records: [SeenAnimal]
    @Query private var tags: [AnimalTag]
    @Query(filter: #Predicate<Sighting> { $0.needsIdentification })
    private var unidentifiedSightings: [Sighting]

    @State private var exportDocument: LifeListDocument?
    @State private var isImporting = false
    @State private var isReadingImport = false
    @State private var alert: AlertMessage?
    @State private var isShowingIntroduction = false

    private struct AlertMessage: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    private var sightingCount: Int { records.reduce(unidentifiedSightings.count) { $0 + $1.allSightings.count } }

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
                    if UIApplication.shared.supportsAlternateIcons {
                        AppIconRow()
                    }
                    Button("Show Introduction", systemImage: "sparkles") { isShowingIntroduction = true }
                }
                Section {
                    OfflineDownloadsRow()
                }
                lifeListSection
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
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json, .commaSeparatedText]) { result in
                Task { await importFile(result) }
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
            SyncStatusRow(status: syncMonitor.effectiveStatus)
            Button("Export Life List", systemImage: "square.and.arrow.up", action: export)
                .disabled(records.isEmpty && unidentifiedSightings.isEmpty && !tags.contains { !$0.isWishlist || !$0.taxonIDs.isEmpty })
            Button("Import Life List", systemImage: "square.and.arrow.down") { isImporting = true }
                .disabled(isReadingImport)
            if isReadingImport { ProgressView("Importing sightings…") }
        } header: {
            Text("Life List")
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if syncMonitor.effectiveStatus == .unavailable {
                    Text("iCloud sync is off. Your life list is stored on this device. You can move it to another device with a backup.")
                }
                Text("Export a backup of your life list, sightings, photos, notes and tags as a JSON file. Importing merges the backup with your existing life list.")
                Text("You can also import iNaturalist and eBird observation CSVs.")
            }
        }
    }

    private var catalogSection: some View {
        Section("Catalog") {
            LabeledContent(library.kingdom.title, value: library.info["taxa"] ?? "–")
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
            Link("Plant growth forms: World Checklist of Vascular Plants (Kew, CC BY 4.0)",
                 destination: URL(string: "https://powo.science.kew.org")!)
            Link("Native and introduced plants: WCVP distributions (Kew, CC BY 4.0)",
                 destination: URL(string: "https://doi.org/10.1038/s41597-021-00997-6")!)
            Link("Introduced and invasive species: GRIIS (IUCN SSC ISSG, CC BY 4.0)",
                 destination: URL(string: "https://griis.org")!)
            Link("Recordings: Xeno-canto (licence per recording)",
                 destination: URL(string: "https://xeno-canto.org/about/terms")!)
            Link("Recordings: Animal Sound Archive, Museum für Naturkunde Berlin (licence per recording)",
                 destination: URL(string: "https://www.tierstimmenarchiv.de")!)
            Link("Aquatic animals: World Register of Marine Species (WoRMS, CC BY 4.0)",
                 destination: URL(string: "https://www.marinespecies.org")!)
            Link("Plant characteristics: USDA PLANTS (public domain)",
                 destination: URL(string: "https://plants.usda.gov")!)
            Link("Reptile ranges: GARD 1.7 (Roll et al. 2017, CC0)",
                 destination: URL(string: "https://doi.org/10.5281/zenodo.6499637")!)
            Link("Food web: Global Biotic Interactions (GloBI, CC0)",
                 destination: URL(string: "https://www.globalbioticinteractions.org")!)
            Link("Mushroom features: Wikipedia mycomorphbox (CC BY-SA 4.0)",
                 destination: URL(string: "https://en.wikipedia.org/wiki/Template:Mycomorphbox")!)
            Link("Flowering and mushroom seasons: iNaturalist observations",
                 destination: URL(string: "https://www.inaturalist.org/observations")!)
            Link("Plant uses: Wikidata (CC0)", destination: URL(string: "https://www.wikidata.org")!)
            Link("Photo identification: BioCLIP 2 (Imageomics, MIT License)",
                 destination: URL(string: "https://huggingface.co/imageomics/bioclip-2")!)
        } header: {
            Text("Data Sources")
        } footer: {
            Text("Animal names and taxonomy come from the iNaturalist taxonomy export. Which animals live in a region is derived from the iNaturalist Open Range Maps (CC BY 4.0), intersected with Natural Earth country borders. Small spill-overs of a range across a border are ignored. Range maps are model estimates, so lists may include vagrants or miss rare species. Photos and sounds are loaded from iNaturalist and belong to their credited authors.")
        }

        Section {
            Link("AVONET (birds)", destination: URL(string: "https://doi.org/10.1111/ele.13898")!)
            Link("EltonTraits (birds and mammals)", destination: URL(string: "https://doi.org/10.1890/13-1917.1")!)
            Link("PanTHERIA (mammals)", destination: URL(string: "https://doi.org/10.1890/08-1494.1")!)
            Link("COMBINE (mammals)", destination: URL(string: "https://doi.org/10.1002/ecy.3344")!)
            Link("AnAge (lifespans)", destination: URL(string: "https://genomics.senescence.info/species/")!)
            Link("Amniote Life History Database", destination: URL(string: "https://doi.org/10.1890/15-0846R.1")!)
            Link("AmphiBIO (amphibians)", destination: URL(string: "https://doi.org/10.1038/sdata.2017.123")!)
            Link("FishBase (fish)", destination: URL(string: "https://www.fishbase.se")!)
            Link("Plumage colouration, Dale et al. 2015", destination: URL(string: "https://doi.org/10.1038/nature15509")!)
            Link("Bird plumage colours, Han et al. 2026", destination: URL(string: "https://doi.org/10.5061/dryad.70rxwdc6s")!)
            Link("LepTraits 1.0 (butterfly wingspans)", destination: URL(string: "https://doi.org/10.6084/m9.figshare.19874602.v1")!)
            Link("AnimalTraits (body mass)", destination: URL(string: "https://doi.org/10.5281/zenodo.6468938")!)
            Link("Arthropod body length, Gossner et al. 2015", destination: URL(string: "https://doi.org/10.5061/dryad.53ds2")!)
            Link("OdonTraits Europe", destination: URL(string: "https://doi.org/10.5281/zenodo.17248815")!)
            Link("TetrapodTraits", destination: URL(string: "https://doi.org/10.5281/zenodo.10530618")!)
            Link("EuPollTrait", destination: URL(string: "https://doi.org/10.5281/zenodo.18032357")!)
            Link("Subterranean spiders, World Spider Trait Database", destination: URL(string: "https://doi.org/10.6084/m9.figshare.16574255.v4")!)
            Link("TraitCH (spider traits)", destination: URL(string: "https://doi.org/10.5281/zenodo.15063844")!)
            Link("Bird parental care, Lavaniegos-Puebla et al. 2024", destination: URL(string: "https://doi.org/10.5061/dryad.wh70rxwx2")!)
            Link("RESOLVE Ecoregions 2017", destination: URL(string: "https://ecoregions.appspot.com")!)
            Link("SquamBase (lizards and snakes)", destination: URL(string: "https://doi.org/10.1111/geb.13812")!)
            Link("Bird nest traits, Chia et al. 2023", destination: URL(string: "https://doi.org/10.1038/s41597-023-02837-1")!)
            Link("Co-BreeD (cooperative breeding)", destination: URL(string: "https://doi.org/10.5281/zenodo.14697198")!)
            Link("Meiri 2018, lizard life history", destination: URL(string: "https://doi.org/10.5061/dryad.55610")!)
            Link("IUCN Red List (via Wikidata)", destination: URL(string: "https://www.wikidata.org")!)
            Link("Wikipedia", destination: URL(string: "https://en.wikipedia.org")!)
        } header: {
            Text("Animal Characteristics")
        } footer: {
            Text("Size, sex differences, habitat, activity, diet, lifespan, young and social life come from these open trait datasets, matched by scientific name or, through Wikidata, by the species' ids in other databases. Biomes are measured by laying each range map over the RESOLVE Ecoregions 2017 map (CC BY 4.0). Colours and patterns come from English Wikipedia descriptions. Han et al. 2026 fills gaps in bird plumage colours. Values are typical for the species and can be missing, especially for insects and other invertebrates. Full articles are loaded from Wikipedia (CC BY-SA 4.0) in your language when available and saved for offline use.")
        }
    }

    // MARK: Export / import

    private var exportFilename: String {
        "Animal Guide Life List \(Date.now.formatted(.iso8601.year().month().day()))"
    }

    private func export() {
        do {
            let archive = LifeListArchive(records: records, tags: tags, unidentified: unidentifiedSightings)
            exportDocument = LifeListDocument(data: try archive.encoded())
        } catch {
            alert = AlertMessage(title: String(localized: "Export Failed"), message: error.localizedDescription)
        }
    }

    private func importFile(_ result: Result<URL, Error>) async {
        isReadingImport = true
        defer { isReadingImport = false }
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let isCSV = url.pathExtension.lowercased() == "csv"
            let archive: LifeListArchive
            if isCSV {
                let csv = try await Task.detached {
                    try ObservationCSV(data: Data(contentsOf: url))
                }.value
                let assigned = Set(records.flatMap(\.allSightings).compactMap(\.backupID))
                archive = try await csv.archive(using: library, skipping: assigned)
            } else {
                archive = try await Task.detached { try LifeListArchive.decode(Data(contentsOf: url)) }.value
            }
            let imported = try modelContext.importLifeList(archive)
            let summary = String(localized: "New animals: \(imported.newAnimals)\nNew sightings: \(imported.newSightings)\nNew tagged animals: \(imported.newTaggedAnimals)")
            let note = (archive.unidentifiedSightings?.isEmpty == false && isCSV)
                ? "\n\n" + String(localized: "Animals the catalog could not match are in Unidentified Sightings.") : ""
            alert = AlertMessage(title: String(localized: "Life List Imported"), message: summary + note)
        } catch let error as CocoaError where error.code == .userCancelled {
            // Closing the file picker is not an import error.
        } catch {
            alert = AlertMessage(title: String(localized: "Import Failed"), message: error.localizedDescription)
        }
    }
}

/// Whether the life list syncs through iCloud, and when it last did.
private struct SyncStatusRow: View {
    let status: SyncMonitor.Status

    var body: some View {
        LabeledContent {
            switch status {
            case .unavailable:
                Text("Off")
            case .waiting:
                Text("Waiting…")
            case .syncing:
                Text("Syncing…")
            case .synced(let date):
                Text("Synced \(date, format: .relative(presentation: .named))")
            case .failed(let message):
                Text(message).foregroundStyle(.red).lineLimit(3)
            }
        } label: {
            Label("iCloud Sync", systemImage: symbol)
        }
    }

    private var symbol: String {
        switch status {
        case .unavailable: "icloud.slash"
        case .waiting, .syncing: "arrow.triangle.2.circlepath.icloud"
        case .synced: "checkmark.icloud"
        case .failed: "exclamationmark.icloud"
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
