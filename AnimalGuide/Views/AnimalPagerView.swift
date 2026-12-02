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

    init(page: AnimalPage) {
        sequence = page.sequence
        let index = page.sequence.entries.firstIndex { $0.taxonID == page.taxonID } ?? 0
        _position = State(initialValue: index)
    }

    private var currentIndex: Int { position ?? 0 }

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
                AnimalActionBar(animal: currentAnimal)
            }
        }
        .toolbar(.hidden, for: .tabBar)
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
/// animals on the right. Icons only; their names are accessibility labels.
struct AnimalActionBar: View {
    let animal: Animal

    var body: some View {
        GlassEffectContainer {
            HStack(alignment: .bottom, spacing: 12) {
                TagBarButton(animal: animal)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SeenBarButton(animal: animal)
                SimilarBarButton(animal: animal)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 20)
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

/// Opens the animals that look and live like this one in the selected regions.
struct SimilarBarButton: View {
    let animal: Animal

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @State private var traits: AnimalTraits?

    var body: some View {
        if let catalog, !catalog.animals.isEmpty {
            NavigationLink(value: FinderResultsDestination(criteria: FinderCriteria(similarTo: animal, traits: traits))) {
                SimilarAnimalsSymbol()
                    .font(.title3)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .accessibilityLabel(Text("Find Similar Animals"))
            .accessibilityHint(Text("Animals in \(catalog.displayName) that look and live like this one, in the animal finder."))
            .task(id: animal.id) {
                traits = try? await library.traits(for: animal)
            }
        }
    }
}

/// A paw print with a "≈" badge: animals roughly like this one. Kept apart from the
/// Identify tab's magnifier so the button doesn't read as a search. The badge and the
/// ring around it are cut out, so the glass shows through as with an SF Symbol badge.
struct SimilarAnimalsSymbol: View {
    @ScaledMetric(relativeTo: .title3) private var badge: CGFloat = 12

    var body: some View {
        Image(systemName: "pawprint.fill")
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    Circle()
                        .padding(-1.5)
                        .blendMode(.destinationOut)
                    Circle()
                    ApproximatelyEqualShape()
                        .stroke(style: StrokeStyle(lineWidth: badge * 0.13, lineCap: .round))
                        .padding(badge * 0.22)
                        .blendMode(.destinationOut)
                }
                .frame(width: badge, height: badge)
                .offset(x: badge * 0.35, y: badge * 0.3)
            }
            .compositingGroup()
            .accessibilityHidden(true)
    }
}

/// Two waves, as in "≈".
private struct ApproximatelyEqualShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for y in [rect.minY + rect.height * 0.3, rect.minY + rect.height * 0.75] {
            let amp = rect.height * 0.14
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addCurve(to: CGPoint(x: rect.midX, y: y),
                          control1: CGPoint(x: rect.minX + rect.width * 0.15, y: y - amp),
                          control2: CGPoint(x: rect.midX - rect.width * 0.15, y: y - amp))
            path.addCurve(to: CGPoint(x: rect.maxX, y: y),
                          control1: CGPoint(x: rect.midX + rect.width * 0.15, y: y + amp),
                          control2: CGPoint(x: rect.maxX - rect.width * 0.15, y: y + amp))
        }
        return path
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
        .sheet(isPresented: $isEditingSighting) {
            SightingEditorView(animal: animal)
        }
    }

    private func tap() {
        if isExpanded {
            modelContext.addCurrentSighting(to: animal)
            addedSightings += 1
            collapse()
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

/// The animal's photo on black, with pinch and double-tap zoom.
struct TaxonPhotoViewer: View {
    let media: TaxonMedia
    let group: AnimalGroup

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                Group {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(scale)
                            .offset(offset)
                            .gesture(magnify.simultaneously(with: pan(in: geometry.size)))
                            .onTapGesture(count: 2) {
                                withAnimation(.snappy) {
                                    scale = scale > 1 ? 1 : 2.5
                                    baseScale = scale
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
            .background(.black)
            .overlay(alignment: .bottom) {
                if let attribution = media.photoCredit {
                    Text(attribution)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .multilineTextAlignment(.center)
                        .padding()
                }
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
            // The medium photo is cached already; show it at once, then the large one.
            if let medium = media.photoURL {
                image = PhotoLoader.cachedImage(for: medium)
                if image == nil { image = await PhotoLoader.image(for: medium) }
            }
            if let large = media.largePhotoURL, let loaded = await PhotoLoader.image(for: large) {
                image = loaded
            }
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { scale = min(max(baseScale * $0.magnification, 1), 6) }
            .onEnded { _ in
                baseScale = scale
                if scale == 1 {
                    withAnimation(.snappy) { offset = .zero }
                    baseOffset = .zero
                }
            }
    }

    /// Moves a zoomed photo; on an unzoomed one a downward swipe closes the viewer.
    private func pan(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                if scale > 1 {
                    offset = CGSize(width: baseOffset.width + value.translation.width,
                                    height: baseOffset.height + value.translation.height)
                } else {
                    offset = CGSize(width: 0, height: max(0, value.translation.height))
                }
            }
            .onEnded { value in
                if scale > 1 {
                    baseOffset = offset
                } else if value.translation.height > size.height * 0.15 {
                    dismiss()
                } else {
                    withAnimation(.snappy) { offset = .zero }
                }
            }
    }
}

extension TaxonMedia {
    /// iNaturalist serves each photo in several sizes; the catalog stores the medium one.
    var largePhotoURL: URL? {
        guard let photoURL, photoURL.lastPathComponent.hasPrefix("medium.") else { return nil }
        let name = photoURL.lastPathComponent.replacingOccurrences(of: "medium.", with: "large.")
        return photoURL.deletingLastPathComponent().appendingPathComponent(name)
    }
}

extension TaxonMedia {
    /// The photographer and licence, without iNaturalist's ", uploaded by …" (who uploaded
    /// the photo is not part of the credit).
    var photoCredit: String? {
        guard let photoAttribution else { return nil }
        let credit = photoAttribution
            .replacing(/,?\s*uploaded by .*$/.ignoresCase(), with: "")
            .trimmingCharacters(in: .whitespaces)
        return credit.isEmpty ? nil : credit
    }
}
