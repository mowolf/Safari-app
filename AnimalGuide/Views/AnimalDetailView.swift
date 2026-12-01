import SwiftUI
import SwiftData

struct AnimalDetailView: View {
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
    @State private var isAddingSighting = false
    @State private var editingSighting: Sighting?
    @State private var isConfirmingRemove = false
    @State private var isShowingPhoto = false

    init(animal: Animal, showsToolbar: Bool = true) {
        self.animal = animal
        self.showsToolbar = showsToolbar
        let id = animal.id
        _seenRecords = Query(filter: #Predicate<SeenAnimal> { $0.taxonID == id })
    }

    private var seenRecord: SeenAnimal? { seenRecords.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                hero

                VStack(alignment: .leading, spacing: 20) {
                    header
                    seenButton
                    tagsCard
                    if let range {
                        RangeMapCard(animal: animal, range: range, countryCount: countries.count)
                    }
                    if !countries.isEmpty {
                        distribution
                    }
                    if let traits, !traits.isEmpty {
                        AnimalTraitsSection(animal: animal, traits: traits)
                    }
                    similarAnimalsButton
                    about
                    taxonomy
                }
                .padding(.horizontal)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, 32)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsToolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    WishlistToggleButton(animal: animal)
                }
            }
        }
        .fullScreenCover(isPresented: $isShowingPhoto) {
            if let media {
                TaxonPhotoViewer(media: media, group: animal.group)
            }
        }
        .sensoryFeedback(.success, trigger: seenRecord != nil) { _, isSeen in isSeen }
        .sheet(isPresented: $isAddingSighting) {
            SightingEditorView(animal: animal, suggestedCountries: countries)
        }
        .sheet(item: $editingSighting) { sighting in
            SightingEditorView(animal: animal, sighting: sighting, suggestedCountries: countries)
        }
        .task(id: animal.id) {
            // The photo details come from the network: don't queue them behind the database.
            async let loadedMedia = TaxonMediaService.shared.media(for: animal.id)
            countries = (try? await library.countries(for: animal)) ?? []
            range = try? await library.range(for: animal)
            traits = try? await library.traits(for: animal)
            media = await loadedMedia
        }
    }

    // MARK: Sections

    private var hero: some View {
        TaxonPhotoView(taxonID: animal.id, group: animal.group, style: .hero)
            .frame(maxWidth: .infinity)
            .frame(height: 340)
            .clipped()
            .contentShape(.rect)
            .onTapGesture {
                if media?.photoURL != nil { isShowingPhoto = true }
            }
            .accessibilityAddTraits(media?.photoURL != nil ? .isButton : [])
            .accessibilityLabel(Text("Photo"))
            .accessibilityHint(Text("Shows the photo full screen"))
            .overlay(alignment: .bottomTrailing) {
                if let attribution = media?.photoAttribution {
                    Text(attribution)
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.black.opacity(0.45), in: .capsule)
                        .padding(8)
                }
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(animal.group.title, systemImage: animal.group.symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(animal.group.color)
            Text(animal.displayName)
                .font(.largeTitle.bold())
            if animal.hasCommonName {
                Text(animal.scientificName)
                    .font(.title3)
                    .italic()
                    .foregroundStyle(.secondary)
            }
            if let english = animal.englishName, english != animal.displayName {
                Text(english)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if let regionID = animal.endemicRegionIDs.first,
               let region = library.regionsByID[regionID] {
                EndemicBadge(text: String(localized: "Endemic to \(region.displayName)"),
                             font: .subheadline.weight(.semibold))
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var seenButton: some View {
        if let seenRecord {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label {
                        Text("Seen")
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    }
                    .font(.headline)
                    Spacer()
                    Button("Remove", role: .destructive) {
                        if seenRecord.allSightings.isEmpty {
                            withAnimation { modelContext.toggleSeen(animal) }
                        } else {
                            isConfirmingRemove = true
                        }
                    }
                    .buttonStyle(.glass)
                }

                let photos = seenRecord.allPhotos
                if !photos.isEmpty {
                    SightingPhotoStrip(photos: photos)
                }

                ForEach(seenRecord.sortedSightings) { sighting in
                    Divider()
                    Button { editingSighting = sighting } label: {
                        SightingRow(sighting: sighting)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Edit", systemImage: "pencil") { editingSighting = sighting }
                        Button("Delete Sighting", systemImage: "trash", role: .destructive) {
                            withAnimation {
                                modelContext.delete(sighting)
                                try? modelContext.save()
                            }
                        }
                    }
                }

                Button { isAddingSighting = true } label: {
                    Label(seenRecord.allSightings.isEmpty ? LocalizedStringKey("Add Date & Location") : "Add Another Sighting",
                          systemImage: "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            .padding()
            .background(.green.opacity(0.12), in: .rect(cornerRadius: 16))
            .alert("Remove from your life list?", isPresented: $isConfirmingRemove) {
                Button("Remove", role: .destructive) {
                    withAnimation { modelContext.toggleSeen(animal) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its recorded sightings will be deleted too.")
            }
        } else {
            Button {
                withAnimation { modelContext.toggleSeen(animal) }
            } label: {
                Label("Mark as Seen", systemImage: "binoculars.fill")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.glassProminent)
            .tint(.green)
        }
    }

    private var tagsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tags").font(.title2.bold())
            AnimalTagsRow(animal: animal)
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quinary, in: .rect(cornerRadius: 16))
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("About").font(.title2.bold())
            if let summary = media?.summary, !summary.isEmpty {
                Text(summary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 20) { links }
                VStack(alignment: .leading, spacing: 8) { links }
            }
            .font(.subheadline)
        }
    }

    @ViewBuilder
    private var links: some View {
        if let url = media?.wikipediaURL {
            Link("Read more on Wikipedia", destination: url)
        }
        Link("View on iNaturalist", destination: animal.iNaturalistURL)
    }

    @ViewBuilder
    private var similarAnimalsButton: some View {
        if let catalog, !catalog.animals.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                NavigationLink(value: FinderDestination(initialCriteria: FinderCriteria(similarTo: animal, traits: traits),
                                                        similarTo: animal.displayName)) {
                    Label("Find Similar Animals", systemImage: "sparkle.magnifyingglass")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.glass)
                Text("Animals in \(catalog.displayName) that look and live like this one, in the animal finder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var taxonomy: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Taxonomy").font(.title2.bold())
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                taxonomyRow("Phylum", animal.phylum)
                taxonomyLink("Class", rank: .className)
                taxonomyLink("Order", rank: .order)
                taxonomyLink("Family", rank: .family)
                taxonomyRow("Genus", animal.genus)
                taxonomyRow("Rank", animal.rank?.capitalized)
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.fill.quinary, in: .rect(cornerRadius: 16))
            if let catalog, !catalog.animals.isEmpty {
                Text("Tap a class, order or family to see its animals in \(catalog.displayName).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
                    .accessibilityHint(Text("Shows the \(count) animals of this group"))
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

/// Loads an animal by taxon id (used from the life list).
struct AnimalLoaderView: View {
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
                ContentUnavailableView("Animal Not Found", systemImage: "questionmark.circle",
                                       description: Text("This animal is no longer in the catalog."))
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
