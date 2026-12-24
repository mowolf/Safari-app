import SwiftUI
import SwiftData

/// The animals of a list, in its order, so an animal page opened from the list can swipe
/// to the next and previous one. A class, so navigation values compare by identity
/// instead of hashing thousands of animals.
final class AnimalSequence: Hashable, Sendable {
    enum Entry: Sendable {
        case animal(Animal)
        /// Loaded when shown (the life list keeps ids, not catalog animals).
        case taxon(Int)

        var taxonID: Int {
            switch self {
            case .animal(let animal): animal.id
            case .taxon(let id): id
            }
        }
    }

    let entries: [Entry]

    init(_ animals: [Animal]) {
        entries = animals.map(Entry.animal)
    }

    init(taxonIDs: [Int]) {
        entries = taxonIDs.map(Entry.taxon)
    }

    /// Nil for lists of ids, which are always of the catalog on show.
    var kingdom: Kingdom? {
        if case .animal(let animal)? = entries.first { animal.group.kingdom } else { nil }
    }

    /// The loaded animals of the list.
    var animals: [Animal] {
        entries.compactMap { if case .animal(let animal) = $0 { animal } else { nil } }
    }

    static func == (lhs: AnimalSequence, rhs: AnimalSequence) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

/// Navigation value for an animal opened from a list.
struct AnimalPage: Hashable {
    let sequence: AnimalSequence
    let taxonID: Int
}

/// Animal pages side by side: swiping sideways goes to the next or previous animal of the list.
struct AnimalPagerView: View {
    let sequence: AnimalSequence

    @Environment(AnimalLibrary.self) private var library
    @State private var position: Int?
    /// The animal on screen, for the toolbar (pages loaded by id fill it in).
    @State private var loadedAnimal: Animal?
    @Environment(\.horizontalSizeClass) private var sizeClass

    init(page: AnimalPage) {
        sequence = page.sequence
        let index = page.sequence.entries.firstIndex { $0.taxonID == page.taxonID } ?? 0
        _position = State(initialValue: index)
    }

    private var currentIndex: Int { position ?? 0 }

    private func step(_ offset: Int) {
        guard sequence.entries.indices.contains(currentIndex + offset) else { return }
        withAnimation { position = currentIndex + offset }
    }

    private var currentAnimal: Animal? {
        guard sequence.entries.indices.contains(currentIndex) else { return nil }
        switch sequence.entries[currentIndex] {
        case .animal(let animal): return animal
        case .taxon(let id): return loadedAnimal?.id == id ? loadedAnimal : nil
        }
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(sequence.entries.indices, id: \.self) { index in
                    page(sequence.entries[index])
                        .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if let currentAnimal {
                AnimalActionBar(animal: currentAnimal, sequence: sequence)
            }
        }
        .toolbar {
            // A mouse can't swipe: buttons, and the arrow keys.
            if sizeClass == .regular && sequence.entries.count > 1 {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Previous Species", systemImage: "chevron.left") { step(-1) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                        .disabled(currentIndex == 0)
                    Button("Next Species", systemImage: "chevron.right") { step(1) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                        .disabled(currentIndex >= sequence.entries.count - 1)
                }
            }
            if let currentAnimal {
                ToolbarItem(placement: .topBarTrailing) {
                    AnimalCopyNameButton(animal: currentAnimal)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    AnimalShareButton(animal: currentAnimal)
                        .id(currentAnimal.id)
                }
            }
        }
        .hidesTabBar()
        .sensoryFeedback(.selection, trigger: position)
        .task(id: position) {
            guard sequence.entries.indices.contains(currentIndex),
                  case .taxon(let id) = sequence.entries[currentIndex], loadedAnimal?.id != id else { return }
            loadedAnimal = try? await library.animal(id: id)
        }
    }

    @ViewBuilder
    private func page(_ entry: AnimalSequence.Entry) -> some View {
        switch entry {
        case .animal(let animal): AnimalDetailView(animal: animal, showsToolbar: false)
        case .taxon(let id): AnimalLoaderView(taxonID: id, showsToolbar: false)
        }
    }
}

// MARK: - Bottom bar

/// The animal page's bottom bar: tags on the left, seen (bigger) in the middle, similar
/// animals on the right. Icons only; their names are accessibility labels. In photo
/// identification it is `PhotoIDActionBar` instead.
struct AnimalActionBar: View {
    let animal: Animal
    /// The list the page was opened from, to go through when comparing with a photo.
    var sequence: AnimalSequence?

    @Environment(\.photoIDFlow) private var photoIDFlow

    var body: some View {
        Group {
            if let photoIDFlow {
                PhotoIDActionBar(animal: animal, flow: photoIDFlow, sequence: sequence)
            } else {
                GlassEffectContainer {
                    HStack(alignment: .bottom, spacing: 12) {
                        TagBarButton(animal: animal)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        SeenBarButton(animal: animal)
                        SimilarBarButton(animal: animal)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        // Within reach of each other in a wide window.
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        // Sit close to the home indicator, like a tab bar.
        .padding(.bottom, -14)
        .id(animal.id)
    }
}

/// An icon for the side buttons of the bottom bar; the title is read by VoiceOver.
struct BarButtonLabel: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.title3)
            .frame(width: 44, height: 44)
            .accessibilityLabel(Text(title))
    }
}

/// Opens the tag checklist (wishlist included); filled when the animal has a tag.
struct TagBarButton: View {
    let animal: Animal

    @Query private var tags: [AnimalTag]
    @State private var isPicking = false

    var body: some View {
        let mine = tags.filter { $0.contains(animal.id) }
        let onWishlist = mine.contains(where: \.isWishlist)
        Button { isPicking = true } label: {
            BarButtonLabel(title: onWishlist ? "Wishlist" : "Tags",
                           systemImage: onWishlist ? "star.fill" : mine.isEmpty ? "tag" : "tag.fill")
        }
        .buttonStyle(.glass)
        .tint(onWishlist ? .wishlist : nil)
        .accessibilityLabel(mine.isEmpty ? Text("Add Tag") : Text("Edit Tags"))
        .sensoryFeedback(.selection, trigger: mine.count)
        .sheet(isPresented: $isPicking) {
            TagPickerView(animal: animal)
        }
    }
}

/// Opens the animals that look and live like this one in the selected regions, or in the
/// photo's country in photo identification (there, for plants, their closest relatives).
struct SimilarBarButton: View {
    let animal: Animal

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @Environment(\.photoIDFlow) private var photoIDFlow
    @State private var traits: AnimalTraits?

    var body: some View {
        if let catalog, !catalog.animals.isEmpty {
            // The finder works on animal features; plants have none yet.
            if library.kingdom == .animals {
                NavigationLink(value: FinderResultsDestination(criteria: FinderCriteria(similarTo: animal, traits: traits))) {
                    SimilarSpeciesSymbol()
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(Text("Find Similar Animals"))
                .accessibilityHint(Text("Animals in \(catalog.displayName) that look and live like this one, in the animal finder."))
                .task(id: animal.id) {
                    traits = try? await library.traits(for: animal)
                }
            } else if photoIDFlow != nil, let relatives = relatives(in: catalog) {
                NavigationLink(value: SpeciesList(node: relatives)) {
                    SimilarSpeciesSymbol(systemImage: "leaf.fill")
                        .font(.title3)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.glass)
                .accessibilityLabel(Text("Find Similar Plants"))
                .accessibilityHint(Text("Related plants in \(catalog.displayName)"))
            }
        } else if photoIDFlow != nil, catalog?.isLoading == true {
            ProgressView()
                .frame(width: 44, height: 44)
        }
    }

    /// The species' family in the region, or its order when it is the only one of its family.
    private func relatives(in catalog: RegionCatalog) -> BrowseNode? {
        var nodes: [BrowseNode] = []
        var node = BrowseNode(group: animal.group)
        for rank in TaxonRank.allCases {
            node = node.child(rank: rank, value: rank.value(of: animal))
            if rank != .className, rank.value(of: animal) != nil { nodes.append(node) }
        }
        return nodes.last { node in
            catalog.animals(in: node).contains { $0.id != animal.id }
        }
    }
}

/// A magnifier with a paw print (or a leaf) in its lens: find species like this one. Kept apart
/// from the Identify tab's sparkle magnifier so the two don't read as the same action.
struct SimilarSpeciesSymbol: View {
    var systemImage = "pawprint.fill"

    var body: some View {
        Image(systemName: "magnifyingglass")
            .overlay {
                GeometryReader { proxy in
                    let side = min(proxy.size.width, proxy.size.height)
                    // The lens sits up and to the left of the symbol's centre.
                    Image(systemName: systemImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: side * 0.34, height: side * 0.34)
                        .position(x: proxy.size.width * 0.42, y: proxy.size.height * 0.42)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Seen button

/// The bottom bar's main button. A tap puts the animal on the life list (if needed) and
/// expands the button: tapped again it records a sighting now and here, while a second
/// button above it opens the sighting editor. So a double tap marks an animal seen and
/// records where and when. (Taking the animal off the list is in the sightings card,
/// while it has no sightings.)
struct SeenBarButton: View {
    let animal: Animal

    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]
    @State private var isExpanded = false
    @State private var isEditingSighting = false
    @State private var addedSightings = 0
    @State private var saveError: String?

    init(animal: Animal) {
        self.animal = animal
        let id = animal.id
        _seenRecords = Query(filter: #Predicate<SeenAnimal> { $0.taxonID == id })
    }

    private var isSeen: Bool { !seenRecords.isEmpty }

    var body: some View {
        VStack(spacing: 10) {
            if isExpanded {
                Button {
                    collapse()
                    isEditingSighting = true
                } label: {
                    Label("Set Date & Location…", systemImage: "calendar.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.glass)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            Button(action: tap) {
                Group {
                    if isExpanded {
                        Label("Add Current Date & Location", systemImage: "location.fill")
                            .font(.subheadline.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    } else {
                        Image(systemName: isSeen ? "checkmark.circle.fill" : "binoculars.fill")
                            .font(.title)
                            .contentTransition(.symbolEffect(.replace))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.glassProminent)
            .tint(isSeen ? .seen : nil)
            .accessibilityLabel(isExpanded ? Text("Add Current Date & Location")
                                : isSeen ? Text("Add Sighting") : Text("Mark as Seen"))
            .accessibilityHint(isSeen ? Text("Records another sighting") : Text("Adds the animal to your life list"))
        }
        .frame(width: isExpanded ? 210 : 88)
        .sensoryFeedback(.success, trigger: isSeen) { _, isSeen in isSeen }
        .sensoryFeedback(.success, trigger: addedSightings)
        .task(id: isExpanded) {
            // Fold back if the offer is not taken up.
            guard isExpanded else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { collapse() }
        }
        .alert("Could Not Save Sighting", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(saveError ?? "")
        }
        .sheet(isPresented: $isEditingSighting) {
            SightingEditorView(animal: animal)
        }
    }

    private func tap() {
        if isExpanded {
            do {
                try modelContext.addCurrentSighting(to: animal)
                addedSightings += 1
                collapse()
            } catch {
                saveError = error.localizedDescription
            }
            return
        }
        withAnimation(.snappy) {
            if !isSeen { modelContext.toggleSeen(animal) }
            isExpanded = true
        }
    }

    private func collapse() {
        withAnimation(.snappy) { isExpanded = false }
    }
}

// MARK: - Full-screen photo

/// The animal's photos full screen: swipe sideways through its iNaturalist photos (loaded
/// when online), pinch or double-tap to zoom, swipe down to close.
struct TaxonPhotoViewer: View {
    let media: TaxonMedia
    let group: AnimalGroup
    let taxonID: Int

    @Environment(\.dismiss) private var dismiss
    @State private var photos: [TaxonPhoto]
    @State private var selection = 0
    @State private var isZoomed = false

    /// `photos` is what the animal page's photo strip shows, opened at `initialIndex`.
    init(media: TaxonMedia, group: AnimalGroup, taxonID: Int, photos: [TaxonPhoto]? = nil, initialIndex: Int = 0) {
        self.media = media
        self.group = group
        self.taxonID = taxonID
        let photos = photos ?? media.galleryPhotos
        _photos = State(initialValue: photos)
        _selection = State(initialValue: photos.indices.contains(initialIndex) ? initialIndex : 0)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(Array(photos.enumerated()), id: \.element.url) { index, photo in
                    ZoomablePhoto(photo: photo, isZoomed: $isZoomed, close: { dismiss() })
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .scrollDisabled(isZoomed)
            .background(.black)
            .overlay(alignment: .bottom) {
                VStack(spacing: 4) {
                    if photos.count > 1 {
                        Text("\(selection + 1) of \(photos.count)")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                    if photos.indices.contains(selection), let credit = photos[selection].credit {
                        Text(credit)
                            .font(.caption)
                            .multilineTextAlignment(.center)
                    }
                }
                .foregroundStyle(.white.opacity(0.8))
                .padding()
                .allowsHitTesting(false)
            }
            .ignoresSafeArea(edges: .bottom)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
        }
        .preferredColorScheme(.dark)
        .task {
            // More photos when online; the one on screen stays first.
            let gallery = await TaxonMediaService.shared.gallery(for: taxonID)
            guard gallery.count > photos.count else { return }
            let current = photos.first
            photos = (current.map { [$0] } ?? []) + gallery.filter { $0.url != current?.url }
        }
    }
}

/// One photo of the viewer: shows the medium size at once, then the large one. Or an image
/// that is already there (the user's photo, when comparing).
struct ZoomablePhoto: View {
    private let photo: TaxonPhoto?
    @Binding private var isZoomed: Bool
    /// Swiping down closes the viewer; nil where it should not.
    private let close: (() -> Void)?

    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    init(photo: TaxonPhoto? = nil, image: UIImage? = nil, isZoomed: Binding<Bool>, close: (() -> Void)? = nil) {
        self.photo = photo
        self.close = close
        _isZoomed = isZoomed
        _image = State(initialValue: image)
    }

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(magnify)
                        // Zoomed: drag moves the photo (paging is off). Not zoomed: a
                        // vertical drag closes the viewer while sideways ones page.
                        .gesture(pan, including: scale > 1 ? .all : .subviews)
                        .simultaneousGesture(dismissDrag(in: geometry.size), including: scale > 1 || close == nil ? .subviews : .all)
                        .onTapGesture(count: 2) {
                            withAnimation(.snappy) {
                                setScale(scale > 1 ? 1 : 2.5)
                                offset = .zero
                                baseOffset = .zero
                            }
                        }
                } else {
                    ProgressView()
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .task(id: photo?.url) {
            guard let photo else { return }
            image = PhotoLoader.cachedImage(for: photo.url)
            if image == nil { image = await PhotoLoader.image(for: photo.url) }
            if let large = photo.largeURL, let loaded = await PhotoLoader.image(for: large) {
                image = loaded
            }
        }
        .onDisappear {
            // Swiped to another photo: leave this one unzoomed.
            setScale(1)
            offset = .zero
            baseOffset = .zero
        }
    }

    private func setScale(_ value: CGFloat) {
        scale = value
        baseScale = value
        isZoomed = value > 1
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged {
                scale = min(max(baseScale * $0.magnification, 1), 6)
                isZoomed = scale > 1
            }
            .onEnded { _ in
                setScale(scale)
                if scale == 1 {
                    withAnimation(.snappy) { offset = .zero }
                    baseOffset = .zero
                }
            }
    }

    private var pan: some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(width: baseOffset.width + value.translation.width,
                                height: baseOffset.height + value.translation.height)
            }
            .onEnded { _ in baseOffset = offset }
    }

    private func dismissDrag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                offset = CGSize(width: 0, height: max(0, value.translation.height))
            }
            .onEnded { value in
                if value.translation.height > size.height * 0.15,
                   abs(value.translation.height) > abs(value.translation.width) {
                    close?()
                } else {
                    withAnimation(.snappy) { offset = .zero }
                }
            }
    }
}

extension TaxonPhoto {
    /// iNaturalist serves each photo in several sizes; the list keeps the medium one.
    var largeURL: URL? {
        guard url.lastPathComponent.hasPrefix("medium.") else { return nil }
        let name = url.lastPathComponent.replacingOccurrences(of: "medium.", with: "large.")
        return url.deletingLastPathComponent().appendingPathComponent(name)
    }

    /// The photographer and licence, without ", uploaded by …".
    var credit: String? {
        TaxonMedia.credit(from: attribution)
    }
}

extension TaxonMedia {
    /// The taxon's photos, the default photo first (just that one for details saved before
    /// the gallery existed).
    var galleryPhotos: [TaxonPhoto] {
        let first = photoURL.map { [TaxonPhoto(url: $0, attribution: photoAttribution)] } ?? []
        return photos.flatMap { $0.isEmpty ? nil : $0 } ?? first
    }

    /// The photographer and licence, without iNaturalist's ", uploaded by …" (who uploaded
    /// the photo is not part of the credit).
    var photoCredit: String? {
        Self.credit(from: photoAttribution)
    }

    static func credit(from attribution: String?) -> String? {
        guard let attribution else { return nil }
        let credit = attribution
            .replacing(/,?\s*uploaded by .*$/.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespaces)
        return credit.isEmpty ? nil : credit
    }
}
