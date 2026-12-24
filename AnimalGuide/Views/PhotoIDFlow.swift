import SwiftUI

/// Set on species pages opened from photo identification. Everything that would mark an animal
/// seen there (also on pages opened further on, from links or lists of similar animals) adds
/// the identified photo as a sighting instead, and the page can be compared with the photo.
struct PhotoIDFlow {
    /// The photo being identified.
    let photo: UIImage
    /// What the photo may show, likeliest first.
    let suggestions: [Animal]
    /// The animals and plants of the country the photo was taken in.
    let catalogs: PhotoIDCatalogs
    /// "This is my animal": opens the sighting editor with the photo, its date and place.
    let choose: @MainActor (Animal) -> Void
}

/// The species of the photo's country, for similar species and the links on species pages:
/// whatever regions, and whichever of animals and plants, the rest of the app shows. Without a
/// place, those of the regions selected in the app.
@MainActor
@Observable
final class PhotoIDCatalogs {
    private(set) var byKingdom: [Kingdom: RegionCatalog] = [:]
    @ObservationIgnored private var point: GeoPoint?
    /// What the app shows, reused without a place instead of loading it again.
    @ObservationIgnored private var appCatalog: RegionCatalog?
    @ObservationIgnored private var appKingdom: Kingdom?

    /// Call before a species page opens; another place starts over.
    func prepare(point: GeoPoint?, appCatalog: RegionCatalog?, appKingdom: Kingdom) {
        if point != self.point { byKingdom = [:] }
        self.point = point
        self.appCatalog = appCatalog
        self.appKingdom = appKingdom
    }

    func load(_ kingdom: Kingdom, library: AnimalLibrary?) async {
        guard byKingdom[kingdom] == nil, let library else { return }
        let point = point
        await library.load()
        var regions: [Region] = []
        if let point, let code = await CountryShapes.shared.code(at: point),
           let country = library.regionsByID["country:\(code)"] {
            regions = [country]
        }
        // Another page may have been faster, or the place may have changed meanwhile.
        guard byKingdom[kingdom] == nil, point == self.point else { return }
        if regions.isEmpty {
            if kingdom == appKingdom, let appCatalog {
                byKingdom[kingdom] = appCatalog
                return
            }
            let selected = UserDefaults.standard.string(forKey: "selectedRegionIDs") ?? Region.worldID
            regions = library.withoutNested(selected.split(separator: ",").compactMap { library.regionsByID[String($0)] })
        }
        guard !regions.isEmpty else { return }
        let catalog = RegionCatalog(regions: regions)
        byKingdom[kingdom] = catalog
        // Its own task: leaving the page must not stop it halfway.
        Task { await catalog.load(using: library) }
    }
}

extension View {
    /// The library and regional species for a page of this kingdom, which may be the other one
    /// than the app shows. In photo identification the species of the photo's country.
    ///
    /// `requiresCatalog` is for pages that read a non-optional `RegionCatalog`, which would
    /// crash without one: they are left out while there is none. That happens for a moment when
    /// the app switches between animals and plants, before the old pages are gone.
    func inKingdom(_ kingdom: Kingdom?, requiresCatalog: Bool = false) -> some View {
        modifier(KingdomEnvironment(kingdom: kingdom, requiresCatalog: requiresCatalog))
    }
}

private struct KingdomEnvironment: ViewModifier {
    /// Nil keeps the surrounding one.
    let kingdom: Kingdom?
    let requiresCatalog: Bool

    @Environment(\.kingdom) private var current
    @Environment(\.catalogLibraries) private var libraries
    @Environment(\.photoIDFlow) private var photoIDFlow
    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?

    private var shown: Kingdom { kingdom ?? current }

    private var shownCatalog: RegionCatalog? {
        if let photoIDFlow { return photoIDFlow.catalogs.byKingdom[shown] }
        return shown == current ? catalog : nil
    }

    func body(content: Content) -> some View {
        if !requiresCatalog {
            page(content).environment(shownCatalog)
        } else if let shownCatalog {
            page(content).environment(shownCatalog)
        } else {
            ProgressView()
        }
    }

    private func page(_ content: Content) -> some View {
        content
            .environment(libraries[shown] ?? library)
            .environment(\.kingdom, shown)
    }
}

extension EnvironmentValues {
    /// Nil outside photo identification.
    @Entry var photoIDFlow: PhotoIDFlow?
}

/// A suggestion's species page as its own card over photo identification: swiping it down
/// returns to the suggestions.
struct PhotoIDSpeciesView: View {
    let taxonID: Int
    let kingdom: Kingdom
    let photo: UIImage
    let suggestions: [Animal]
    let catalogs: PhotoIDCatalogs
    let prefill: SightingPrefill
    /// Called with the animal once its sighting was saved; the card then closes itself.
    let onSave: (Animal) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.catalogLibraries) private var libraries
    @State private var chosenAnimal: Animal?
    @State private var didSave = false
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            AnimalLoaderView(taxonID: taxonID)
                .inKingdom(kingdom)
                .regionDestinations()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .providesCardGrid(path: $path)
        // On the stack, so that every page pushed later has it too.
        .environment(\.photoIDFlow, PhotoIDFlow(
            photo: photo, suggestions: suggestions, catalogs: catalogs, choose: { chosenAnimal = $0 }))
        .sheet(item: $chosenAnimal, onDismiss: { if didSave { dismiss() } }) { animal in
            SightingEditorView(animal: animal, prefill: prefill, onSave: {
                didSave = true
                onSave($0)
            })
            .environment(\.kingdom, animal.group.kingdom)
            .environment(libraries[animal.group.kingdom])
        }
    }
}

/// The bottom bar of a species page in photo identification: similar animals, "this is my
/// animal", and compare with the photo.
struct PhotoIDActionBar: View {
    let animal: Animal
    let flow: PhotoIDFlow
    /// The list the page was opened from (similar animals); nil for a single page.
    var sequence: AnimalSequence?

    @Environment(\.catalogLibraries) private var libraries
    @State private var isComparing = false

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                // Keeps its room when there is nothing similar to offer.
                Color.clear
                    .frame(height: 54)
                    .overlay(alignment: .leading) { SimilarBarButton(animal: animal) }
                Button { flow.choose(animal) } label: {
                    Label(animal.group.kingdom.key("This Is My Animal", "This Is My Plant"), systemImage: "plus")
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(minHeight: 54)
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glassProminent)
                .accessibilityHint(Text("Adds a sighting with your photo"))
                .layoutPriority(1)
                Color.clear
                    .frame(height: 54)
                    .overlay(alignment: .trailing) {
                        Button { isComparing = true } label: {
                            BarButtonLabel(title: "Compare with Photo", systemImage: PhotoCompareView.symbol)
                        }
                        .buttonStyle(.glass)
                    }
            }
        }
        .task(id: animal.id) {
            let kingdom = animal.group.kingdom
            await flow.catalogs.load(kingdom, library: libraries[kingdom])
        }
        .fullScreenCover(isPresented: $isComparing) {
            PhotoCompareView(photo: flow.photo, animal: animal,
                             animals: sequence?.animals ?? flow.suggestions)
        }
    }
}

/// The user's photo above the species' photos, which swipe sideways. Both can be zoomed. The
/// arrows beside the name go through the suggestions, or the list the species was opened from.
struct PhotoCompareView: View {
    static let symbol = "square.split.1x2"

    let photo: UIImage
    private let animals: [Animal]

    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var isOwnPhotoZoomed = false

    /// `animals` is the list to go through; just the animal when it is not part of it.
    init(photo: UIImage, animal: Animal, animals: [Animal]) {
        self.photo = photo
        let position = animals.firstIndex { $0.id == animal.id }
        self.animals = position == nil ? [animal] : animals
        _index = State(initialValue: position ?? 0)
    }

    private var animal: Animal { animals[min(index, animals.count - 1)] }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    // On top of each other, or side by side on a wide iPad.
                    let layout = geometry.size.width > geometry.size.height
                        ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
                    layout {
                        ZoomablePhoto(image: photo, isZoomed: $isOwnPhotoZoomed)
                            .clipped()
                            .overlay(alignment: .topLeading) { PhotoCaption(text: Text("Your Photo")) }
                            .accessibilityElement()
                            .accessibilityLabel(Text("Your Photo"))
                        ComparedSpeciesPhotos(taxonID: animal.id)
                            .id(animal.id)
                            .clipped()
                    }
                }
                nameBar
            }
            .background(.black)
            .navigationTitle("Compare with Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: index)
    }

    private var nameBar: some View {
        HStack(spacing: 12) {
            if animals.count > 1 {
                stepButton("Previous Species", systemImage: "chevron.up", to: index - 1)
            }
            VStack(spacing: 2) {
                Text(animal.displayName)
                    .font(.headline)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if animal.hasCommonName {
                    Text(animal.scientificName)
                        .font(.caption)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if animals.count > 1 {
                    Text("\(index + 1) of \(animals.count)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            if animals.count > 1 {
                stepButton("Next Species", systemImage: "chevron.down", to: index + 1)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func stepButton(_ title: LocalizedStringKey, systemImage: String, to target: Int) -> some View {
        Button { index = target } label: {
            BarButtonLabel(title: title, systemImage: systemImage)
        }
        .buttonStyle(.glass)
        .disabled(!animals.indices.contains(target))
    }
}

/// The photos of one species in the comparison.
private struct ComparedSpeciesPhotos: View {
    let taxonID: Int

    @State private var photos: [TaxonPhoto] = []
    @State private var didLoad = false
    @State private var selection = 0
    @State private var isZoomed = false

    var body: some View {
        // One container for both states, so that loading is not started again between them.
        ZStack {
            if !photos.isEmpty {
                pages
            } else if didLoad {
                ContentUnavailableView("No Photos", systemImage: "photo")
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            photos = await TaxonMediaService.shared.media(for: taxonID)?.galleryPhotos ?? []
            // More photos when online; the first one stays.
            let gallery = await TaxonMediaService.shared.gallery(for: taxonID)
            guard !Task.isCancelled else { return }
            if gallery.count > photos.count {
                let first = photos.first
                photos = (first.map { [$0] } ?? []) + gallery.filter { $0.url != first?.url }
            }
            didLoad = true
        }
    }

    private var pages: some View {
        TabView(selection: $selection) {
            ForEach(Array(photos.enumerated()), id: \.element.url) { index, photo in
                ZoomablePhoto(photo: photo, isZoomed: $isZoomed)
                    .tag(index)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .scrollDisabled(isZoomed)
        .overlay(alignment: .topLeading) {
            if photos.count > 1 {
                PhotoCaption(text: Text("\(selection + 1) of \(photos.count)").monospacedDigit())
            }
        }
        .overlay(alignment: .bottom) {
            if photos.indices.contains(selection), let credit = photos[selection].credit {
                Text(credit)
                    .font(.caption2)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white.opacity(0.8))
                    .shadow(radius: 2)
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct PhotoCaption: View {
    let text: Text

    var body: some View {
        text
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(0.55), in: .capsule)
            .padding(8)
            .allowsHitTesting(false)
    }
}
