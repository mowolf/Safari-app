import SwiftUI
import SwiftData
import UIKit

struct AnimalDetailView: View {
    @Environment(\.kingdom) private var kingdom
    let animal: Animal
    /// Off inside the pager, which shows the toolbar of the page on screen.
    var showsToolbar = true

    @Environment(AnimalLibrary.self) private var library
    /// The selected regions' animals, for links to related and similar animals (nil before
    /// a region is chosen).
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]
    @State private var media: TaxonMedia?
    @State private var countries: [Region] = []
    @State private var range: RangeMap?
    @State private var traits: AnimalTraits?
    /// Plants and fungi: seasons, mushroom features, uses, and where it is native.
    @State private var plantTraits: PlantTraits?
    @State private var season: AnimalSeason?
    @State private var interactions: [TaxonInteraction] = []
    @State private var nativeStatuses: [String: NativeStatus] = [:]
    /// Recordings from the bundled catalog; the section only appears for animals that have some.
    @State private var sounds: TaxonSounds?
    @State private var soundsTaxonID: Int?
    @State private var isAddingSighting = false
    @Environment(\.photoIDFlow) private var photoIDFlow
    @State private var editingSighting: Sighting?
    /// Asked about first, like the sighting editor's Delete button.
    @State private var deletingSighting: Sighting?
    @State private var isShowingPhoto = false
    /// The photos the photo strip at the top swipes through, and the one on screen.
    @State private var heroPhotos: [TaxonPhoto] = []
    @State private var heroIndex = 0
    @State private var article: WikipediaArticle?
    @State private var isShowingArticle = false
    /// Common names by language code.
    @State private var names: [String: String] = [:]
    /// Other names besides the preferred one, by language code.
    @State private var nameVariants: [String: [String]] = [:]
    @State private var isShowingOtherNames = false
    @AppStorage("showsTaxonomy") private var showsTaxonomy = false
    @State private var pageWidth: CGFloat = 0
    #if SCREENSHOTS
    @State private var screenshotScroll = ScrollPosition()
    @State private var screenshotSectionY: CGFloat?
    #endif

    init(animal: Animal, showsToolbar: Bool = true) {
        self.animal = animal
        self.showsToolbar = showsToolbar
        let id = animal.id
        _seenRecords = Query(filter: #Predicate<SeenAnimal> { $0.taxonID == id })
    }

    private var seenRecord: SeenAnimal? { seenRecords.first }

    private var isTwoColumn: Bool { WideLayout.hasTwoColumns(width: pageWidth) }

    /// Below each other, or side by side on a wide page. One layout, so resizing the window
    /// keeps what is open.
    private var columnsLayout: AnyLayout {
        isTwoColumn ? AnyLayout(HStackLayout(alignment: .top, spacing: 28))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
    }

    /// What the animal is: names, features, food web.
    @ViewBuilder
    private var factsColumn: some View {
        header
            .screenshotScrollTarget("facts")
        if let traits, !traits.isEmpty {
            AnimalTraitsSection(animal: animal, traits: traits)
        }
        if PlantTraitsSection.hasContent(traits: plantTraits, statuses: nativeStatuses, season: season) {
            PlantTraitsSection(animal: animal, traits: plantTraits, statuses: nativeStatuses, season: season)
        }
        if !interactions.isEmpty {
            InteractionsSection(animal: animal, interactions: interactions)
        }
    }

    /// The user's sightings, where it lives, sounds and further reading.
    @ViewBuilder
    private var placesColumn: some View {
        AnimalTagsRow(animal: animal)
        sightingsCard
            .screenshotScrollTarget("range")
        if let range {
            RangeMapCard(animal: animal, range: range, countryCount: countries.count)
        }
        if !countries.isEmpty {
            distribution
        }
        if let sounds, soundsTaxonID == animal.id, !sounds.playable.isEmpty {
            AnimalSoundsSection(taxonID: animal.id, sounds: sounds)
                .id(animal.id)
                .transition(.opacity)
        }
        about
        taxonomy
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero

                columnsLayout {
                    VStack(alignment: .leading, spacing: 16) { factsColumn }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) { placesColumn }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, isTwoColumn ? 24 : 16)
            }
            .padding(.bottom, 32)
            #if SCREENSHOTS
            .coordinateSpace(.named("page"))
            #endif
        }
        #if SCREENSHOTS
        .scrollPosition($screenshotScroll)
        .onPreferenceChange(ScreenshotSectionY.self) { screenshotSectionY = $0 }
        .task {
            guard ScreenshotMode.scrollSection != nil else { return }
            try? await Task.sleep(for: .seconds(5)) // until traits, range and sounds are loaded
            if let screenshotSectionY { screenshotScroll.scrollTo(y: screenshotSectionY - 110) }
        }
        #endif
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if showsToolbar {
                AnimalActionBar(animal: animal)
            }
        }
        .toolbar {
            if showsToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    AnimalCopyNameButton(animal: animal)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AnimalShareButton(animal: animal)
                }
            }
        }
        .hidesTabBar()
        .fullScreenCover(isPresented: $isShowingPhoto) {
            if let media {
                TaxonPhotoViewer(media: media, group: animal.group, taxonID: animal.id,
                                 photos: heroPhotos.isEmpty ? nil : heroPhotos, initialIndex: heroIndex)
            }
        }
        .sheet(isPresented: $isShowingArticle) {
            if let article {
                WikipediaArticleView(article: article)
            }
        }
        .sheet(isPresented: $isAddingSighting) {
            SightingEditorView(animal: animal, suggestedCountries: countries)
        }
        .sheet(item: $editingSighting) { sighting in
            SightingEditorView(animal: animal, sighting: sighting, suggestedCountries: countries)
        }
        .task(id: animal.id) {
            // The photo details come from the network: don't queue them behind the database.
            async let loadedMedia = TaxonMediaService.shared.media(for: animal.id)
            let savedArticle = await WikipediaService.shared.savedArticle(for: animal.id)
            let loadedCountries = (try? await library.countries(for: animal)) ?? []
            let loadedRange = try? await library.range(for: animal)
            let loadedTraits = try? await library.traits(for: animal)
            let loadedPlantTraits = try? await library.plantTraits(for: animal)
            let loadedSeason = try? await library.season(for: animal)
            let loadedInteractions = (try? await library.interactions(for: animal)) ?? []
            let loadedStatuses = (try? await library.nativeStatuses(for: animal)) ?? [:]
            let loadedSounds = try? await library.sounds(for: animal)
            let loadedNames = (try? await library.names(for: animal)) ?? [:]
            let loadedVariants = (try? await library.nameVariants(for: animal)) ?? [:]
            // One update from the device's data: sections appearing one at a time made the
            // page jump while it loaded (and while swiping between animals).
            article = savedArticle
            countries = loadedCountries
            range = loadedRange
            traits = loadedTraits
            plantTraits = loadedPlantTraits
            season = loadedSeason ?? nil
            interactions = loadedInteractions
            nativeStatuses = loadedStatuses
            sounds = loadedSounds
            soundsTaxonID = animal.id
            names = loadedNames
            nameVariants = loadedVariants
            media = await loadedMedia
            heroIndex = 0
            heroPhotos = media?.galleryPhotos ?? []
            if heroPhotos.count <= 1 {
                // Details saved before the gallery existed: fetch it (when online).
                let gallery = await TaxonMediaService.shared.gallery(for: animal.id)
                let current = heroPhotos.first
                if gallery.count > heroPhotos.count {
                    heroPhotos = (current.map { [$0] } ?? []) + gallery.filter { $0.url != current?.url }
                }
            }
            if article == nil {
                article = await WikipediaService.shared.article(for: animal.id, fallbackURL: media?.wikipediaURL)
            }
        }
    }

    // MARK: Sections

    /// Height of the window's top safe area (status bar, Dynamic Island), which the page ignores.
    static var statusBarInset: CGFloat {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return (windows.first(where: \.isKeyWindow) ?? windows.first)?.safeAreaInsets.top ?? 0
    }

    private var hero: some View {
        // Starts just below the Dynamic Island (which ends ~10 pt above the status bar's
        // safe area); the toolbar's glass buttons sit on the photo.
        let topInset = max(0, Self.statusBarInset - 10)
        return HeroPhotoStrip(taxonID: animal.id, group: animal.group, photos: heroPhotos, selection: $heroIndex)
            .frame(maxWidth: .infinity)
            .frame(height: WideLayout.heroHeight(width: pageWidth))
            .clipped()
            .contentShape(.rect)
            .onTapGesture {
                if media?.photoURL != nil || !heroPhotos.isEmpty { isShowingPhoto = true }
            }
            .accessibilityAddTraits(media?.photoURL != nil ? .isButton : [])
            .accessibilityLabel(Text("Photo"))
            .accessibilityValue(heroPhotos.count > 1 ? Text("\(heroIndex + 1) of \(heroPhotos.count)") : Text(""))
            .accessibilityHint(Text("Shows the photo full screen"))
            .overlay(alignment: .bottomLeading) {
                if let sounds, soundsTaxonID == animal.id, !sounds.playable.isEmpty {
                    AnimalSoundButton(taxonID: animal.id, sounds: sounds)
                        .padding(12)
                        .transition(.opacity)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                heroCaption
            }
            .padding(.top, topInset)
    }

    /// "3 of 12" and the photographer of the photo on screen, small.
    @ViewBuilder
    private var heroCaption: some View {
        let credit = heroPhotos.indices.contains(heroIndex) ? heroPhotos[heroIndex].credit : media?.photoCredit
        if heroPhotos.count > 1 || credit != nil {
            HStack(spacing: 5) {
                if heroPhotos.count > 1 {
                    Text("\(heroIndex + 1) of \(heroPhotos.count)")
                        .fontWeight(.semibold)
                        .monospacedDigit()
                }
                if let credit {
                    Text(credit).lineLimit(1)
                }
            }
            .font(.system(size: 10))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.black.opacity(0.45), in: .capsule)
            .padding(8)
            .frame(maxWidth: 260, alignment: .trailing)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(animal.group.title, systemImage: animal.group.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(animal.group.color)
            Text(animal.displayName)
                .font(.largeTitle.bold())
                .textSelection(.enabled)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 6) {
                    if animal.hasCommonName {
                        Text(animal.scientificName)
                            .font(.title3)
                            .italic()
                            .foregroundStyle(.secondary)
                    }
                    if !titleVariants.isEmpty {
                        Text("Also called \(titleVariants.joined(separator: ", "))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let english = animal.englishName, english != animal.displayName {
                        Text(verbatim: ([english] + (nameVariants["en"] ?? [])).joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    ForEach(localNames, id: \.code) { entry in
                        Text(verbatim: "\(entry.name) · \(entry.language)")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !otherNames.isEmpty {
                    Button {
                        withAnimation(.snappy) { isShowingOtherNames.toggle() }
                    } label: {
                        Image(systemName: "translate")
                            .font(.title3)
                            .foregroundStyle(isShowingOtherNames ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Names in Other Languages"))
                    .accessibilityValue(isShowingOtherNames ? Text("Shown") : Text("Hidden"))
                }
            }
            if isShowingOtherNames, !otherNames.isEmpty {
                otherNamesList
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let regionID = animal.endemicRegionIDs.first,
               let region = library.regionsByID[regionID] {
                EndemicBadge(text: String(localized: "Endemic to \(region.displayName)"),
                             font: .subheadline.weight(.semibold))
                    .padding(.top, 4)
            }
            if animal.isDomestic {
                DomesticBadge()
                    .padding(.top, 4)
            }
        }
    }

    /// Other names in the title's language ("Leu" for "Löwe"; English when the title is the
    /// English name).
    private var titleVariants: [String] {
        guard animal.hasCommonName else { return [] }
        return nameVariants[animal.localName != nil ? ContentLanguage.preferred : "en"] ?? []
    }

    /// The name in the languages of the countries being browsed (Thai in Thailand, Swahili
    /// in Kenya), shown under the title when it differs from the names already there.
    private var localNames: [(code: String, language: String, name: String)] {
        let countries = catalog?.regions.compactMap { $0.kind == .country ? $0.isoCode : nil } ?? []
        var seen: Set<String> = [animal.displayName, animal.englishName ?? ""]
        let entries: [(code: String, language: String, name: String)] = LocalLanguages.spoken(in: countries).compactMap { code in
            guard code != "en", code != ContentLanguage.preferred, let name = names[code],
                  seen.insert(name).inserted else { return nil }
            return (code, Self.languageName(code), name)
        }
        // A country with many languages (India, South Africa) keeps the header short;
        // the translate button lists the rest.
        return Array(entries.prefix(2))
    }

    /// Names in the catalog's other languages (not the title's, nor English, nor the local
    /// ones under the title), by language name.
    private var otherNames: [(language: String, name: String)] {
        let shown = Set(["en", ContentLanguage.preferred] + localNames.map(\.code))
        return names
            .filter { !shown.contains($0.key) }
            .map { (language: Self.languageName($0.key), name: $0.value) }
            .sorted { $0.language.localizedStandardCompare($1.language) == .orderedAscending }
    }

    /// "Thai", "Chinese, Simplified" for the catalog's codes ("th", "zh-Hans").
    private static func languageName(_ code: String) -> String {
        (Locale.current.localizedString(forIdentifier: code)
            ?? Locale.current.localizedString(forLanguageCode: code))?.localizedCapitalized ?? code
    }

    private var otherNamesList: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
            ForEach(otherNames, id: \.language) { entry in
                GridRow {
                    Text(entry.language)
                        .foregroundStyle(.secondary)
                    Text(entry.name)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
    }

    /// The user's photos and sightings once the animal is on the life list (marking it seen
    /// is in the bottom bar). Until a sighting is recorded it can be taken off the list here.
    @ViewBuilder
    private var sightingsCard: some View {
        if let seenRecord {
            VStack(alignment: .leading, spacing: 12) {
                if seenRecord.allSightings.isEmpty {
                    HStack {
                        Label("On your life list", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.green)
                        Spacer()
                        Button("Remove", systemImage: "minus.circle", role: .destructive) {
                            withAnimation { modelContext.toggleSeen(animal) }
                        }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .accessibilityHint(Text(kingdom.key("Removes the animal from your life list", "Removes the plant from your life list")))
                    }
                }

                let photos = seenRecord.allPhotos
                if !photos.isEmpty {
                    SightingPhotoStrip(photos: photos)
                }

                ForEach(Array(seenRecord.sortedSightings.enumerated()), id: \.element.persistentModelID) { index, sighting in
                    if index > 0 || !photos.isEmpty { Divider() }
                    Button { editingSighting = sighting } label: {
                        SightingRow(sighting: sighting)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editingSighting = sighting }
                        Button("Delete Sighting", systemImage: "trash", role: .destructive) {
                            deletingSighting = sighting
                        }
                    }
                }

                Button {
                    if let photoIDFlow { photoIDFlow.choose(animal) } else { isAddingSighting = true }
                } label: {
                    Label(seenRecord.allSightings.isEmpty ? LocalizedStringKey("Add Date & Location") : "Add Another Sighting",
                          systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .padding()
            .background(.green.opacity(0.12), in: .rect(cornerRadius: 16))
            .confirmationDialog("Delete this sighting?",
                                isPresented: Binding(get: { deletingSighting != nil },
                                                     set: { if !$0 { deletingSighting = nil } }),
                                titleVisibility: .visible, presenting: deletingSighting) { sighting in
                Button("Delete Sighting", role: .destructive) {
                    withAnimation {
                        _ = try? modelContext.saveSightingChanges { modelContext.delete(sighting) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About").font(.title2.bold())
            // iNaturalist's summary is short; offline the saved article's introduction stands in.
            if let summary = media?.summary, !summary.isEmpty {
                Text(summary)
            } else if let lead = article?.lead {
                Text(lead)
                    .lineLimit(10)
            }
            if let article, article.hasSections || media?.summary?.isEmpty == false {
                Button { isShowingArticle = true } label: {
                    Label("Read Full Article", systemImage: "book")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .accessibilityHint(article.language == ContentLanguage.preferred
                    ? Text("Opens the Wikipedia article, also available offline")
                    : Text("Opens the English Wikipedia article, also available offline"))
                .padding(.vertical, 4)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { links }
                VStack(alignment: .leading, spacing: 8) { links }
            }
            .font(.subheadline)
            if let traits, !traits.isEmpty {
                Text(AnimalTraitsSection.sourceNote(for: traits))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            if let note = PlantTraitsSection.sourceNote(traits: plantTraits, statuses: nativeStatuses,
                                                       isPlant: animal.group.kingdom == .plants,
                                                       hasSeason: season != nil) {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var links: some View {
        if let url = article?.url ?? media?.wikipediaURL {
            Link("Read more on Wikipedia", destination: url)
        }
        Link("View on iNaturalist", destination: animal.iNaturalistURL)
    }

    private var taxonomy: some View {
        DisclosureGroup(isExpanded: $showsTaxonomy) {
            VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                taxonomyRow("Phylum", animal.phylum)
                taxonomyLink("Class", rank: .className)
                taxonomyLink("Order", rank: .order)
                taxonomyLink("Family", rank: .family)
                taxonomyRow("Genus", animal.genus)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: .rect(cornerRadius: 16))
            if let catalog, !catalog.animals.isEmpty {
                Text(kingdom.key("Tap a class, order or family to see its animals in \(catalog.displayName).", "Tap a class, order or family to see its plants in \(catalog.displayName)."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            }
            .padding(.top, 8)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Taxonomy").font(.title2.bold()).foregroundStyle(.primary)
                if !showsTaxonomy {
                    Text([animal.className, animal.order, animal.family].compactMap { $0 }.joined(separator: " › "))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    /// The browse level of the animal's class, order or family (with the levels above it).
    private func node(through rank: TaxonRank) -> BrowseNode {
        var node = BrowseNode(group: animal.group)
        for level in TaxonRank.allCases {
            node = node.child(rank: level, value: level.value(of: animal))
            if level == rank { break }
        }
        return node
    }

    /// A class, order or family that opens its animals in the selected regions, with its
    /// common name and how many there are. Plain text when none live there.
    @ViewBuilder
    private func taxonomyLink(_ title: LocalizedStringKey, rank: TaxonRank) -> some View {
        if let value = rank.value(of: animal), !value.isEmpty {
            let target = node(through: rank)
            let count = catalog.map { $0.isLoading ? 0 : $0.animals(in: target).count } ?? 0
            let commonName = library.higherTaxon(rank, value)?.commonName
            GridRow {
                Text(title).foregroundStyle(.secondary)
                if count > 0 {
                    NavigationLink(value: target) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(commonName ?? value)
                                    .foregroundStyle(.tint)
                                if commonName != nil {
                                    Text(value)
                                        .font(.caption)
                                        .italic()
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 4)
                            Text("\(count)")
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(Text(kingdom.key("Shows the \(count) animals of this group", "Shows the \(count) plants of this group")))
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(commonName ?? value)
                        if commonName != nil {
                            Text(value).font(.caption).italic().foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func taxonomyRow(_ title: LocalizedStringKey, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            GridRow {
                Text(title).foregroundStyle(.secondary)
                Text(value)
            }
        }
    }

    private var distribution: some View {
        VStack(alignment: .leading, spacing: 8) {
            if range == nil {
                Text("Range").font(.title2.bold())
            }
            DisclosureGroup {
                FlowLayout(spacing: 6) {
                    ForEach(countries) { country in
                        Text("\(country.flag ?? "") \(country.displayName)")
                            .font(.subheadline)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.fill.tertiary, in: .capsule)
                    }
                }
                .padding(.top, 8)
            } label: {
                Text("Found in \(countries.count) countries")
            }
        }
    }
}

/// Shares the animal's link; in the navigation bar's trailing corner of an animal page.
#if SCREENSHOTS
/// Where the section an App Store screenshot starts at sits on the page.
private struct ScreenshotSectionY: PreferenceKey {
    static let defaultValue: CGFloat? = nil
    static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() }
}
#endif

private extension View {
    /// A section an App Store screenshot can start the page at, just below the floating back and
    /// share buttons (`-screenshotScroll <id>`).
    func screenshotScrollTarget(_ id: String) -> some View {
        #if SCREENSHOTS
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: ScreenshotSectionY.self,
                    value: ScreenshotMode.scrollSection == id ? proxy.frame(in: .named("page")).minY : nil)
            }
        }
        #else
        self
        #endif
    }
}

struct AnimalShareButton: View {
    @Environment(\.kingdom) private var kingdom
    let animal: Animal

    var body: some View {
        if let url = AnimalLink.shareURL(for: animal) {
            ShareLink(item: url, preview: SharePreview(animal.displayName)) {
                Label(kingdom.key("Share Animal", "Share Plant"), systemImage: "square.and.arrow.up")
            }
        }
    }
}

/// Copies "Wolf (Canis lupus)" to the clipboard, in a language picked from a menu: the
/// page's name first, then English and the other languages the catalog has a name in.
/// The icon turns into a check for a moment.
struct AnimalCopyNameButton: View {
    let animal: Animal
    @Environment(AnimalLibrary.self) private var library
    @State private var names: [String: String] = [:]
    @State private var copiedID: Int?

    private struct Choice: Identifiable {
        let id: String
        let language: String
        let name: String
    }

    /// The displayed name, then English, then the rest by language name; each name once.
    private var choices: [Choice] {
        let shownCode = animal.localName != nil ? ContentLanguage.preferred : "en"
        var seen: Set<String> = []
        var result: [Choice] = []
        func add(_ code: String, _ name: String?) {
            guard let name, !name.isEmpty, seen.insert(name).inserted else { return }
            result.append(Choice(id: code, language: Self.languageName(code), name: name))
        }
        add(shownCode, animal.commonName)
        add("en", names["en"] ?? animal.englishName)
        let rest = names.filter { $0.key != "en" && $0.key != shownCode }
            .map { (code: $0.key, language: Self.languageName($0.key), name: $0.value) }
            .sorted { $0.language.localizedStandardCompare($1.language) == .orderedAscending }
        for entry in rest { add(entry.code, entry.name) }
        return result
    }

    var body: some View {
        let copied = copiedID == animal.id
        Menu {
            Section("Copy Name") {
                ForEach(choices) { choice in
                    Button {
                        copy("\(choice.name) (\(animal.scientificName))")
                    } label: {
                        Text(verbatim: choice.name)
                        Text(verbatim: choice.language)
                    }
                }
                Button {
                    copy(animal.scientificName)
                } label: {
                    Text(verbatim: animal.scientificName)
                    Text("Scientific Name")
                }
            }
        } label: {
            Label(copied ? "Name Copied" : "Copy Name", systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .sensoryFeedback(.success, trigger: copiedID) { _, new in new != nil }
        .task(id: animal.id) {
            names = (try? await library.names(for: animal)) ?? [:]
        }
        .task(id: copiedID) {
            guard copiedID != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            withAnimation { copiedID = nil }
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copiedID = animal.id
    }

    /// "German", "Chinese, Simplified" for the catalog's codes ("de", "zh-Hans").
    private static func languageName(_ code: String) -> String {
        (Locale.current.localizedString(forIdentifier: code)
            ?? Locale.current.localizedString(forLanguageCode: code))?.localizedCapitalized ?? code
    }
}

/// Loads an animal by taxon id (used from the life list).
struct AnimalLoaderView: View {
    @Environment(\.kingdom) private var kingdom
    let taxonID: Int
    var showsToolbar = true
    @Environment(AnimalLibrary.self) private var library
    @State private var animal: Animal?
    @State private var failed = false

    var body: some View {
        Group {
            if let animal {
                AnimalDetailView(animal: animal, showsToolbar: showsToolbar)
            } else if failed {
                ContentUnavailableView(kingdom.key("Animal Not Found", "Plant Not Found"), systemImage: "questionmark.circle",
                                       description: Text(kingdom.key("This animal is no longer in the catalog.", "This plant is no longer in the catalog.")))
            } else {
                ProgressView()
            }
        }
        .task(id: taxonID) {
            animal = try? await library.animal(id: taxonID)
            failed = animal == nil
        }
    }
}

/// Simple wrapping layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews: subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews: subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                var size = subviews[index].sizeThatFits(.unspecified)
                size.width = min(size.width, bounds.width) // never wider than the screen
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty,
               rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

/// The photo at the top of an animal page: swipe sideways through the animal's photos.
private struct HeroPhotoStrip: View {
    let taxonID: Int
    let group: AnimalGroup
    let photos: [TaxonPhoto]
    @Binding var selection: Int

    var body: some View {
        if photos.count > 1 {
            TabView(selection: $selection) {
                ForEach(Array(photos.enumerated()), id: \.element.url) { index, photo in
                    Group {
                        if index == 0 {
                            // The default photo, already loaded by the lists.
                            TaxonPhotoView(taxonID: taxonID, group: group, style: .hero)
                        } else {
                            HeroPhoto(url: photo.url, group: group)
                        }
                    }
                    .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        } else {
            TaxonPhotoView(taxonID: taxonID, group: group, style: .hero)
        }
    }
}

/// One of the further photos in the strip, filling its frame.
private struct HeroPhoto: View {
    let url: URL
    let group: AnimalGroup
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(group.color.gradient.opacity(0.25))
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .transition(.opacity)
                } else {
                    ProgressView()
                }
            }
            .clipped()
            .task(id: url) {
                if let cached = PhotoLoader.cachedImage(for: url) {
                    image = cached
                    return
                }
                let loaded = await PhotoLoader.image(for: url)
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.2)) { image = loaded }
            }
    }
}
