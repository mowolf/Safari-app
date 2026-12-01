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
        .toolbar {
            if let currentAnimal {
                AnimalActionToolbar(animal: currentAnimal)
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

// MARK: - Bottom toolbar

/// The animal page's bottom bar: seen on the left, tags (with the wishlist) on the right.
struct AnimalActionToolbar: ToolbarContent {
    let animal: Animal

    var body: some ToolbarContent {
        ToolbarItem(placement: .bottomBar) {
            SeenToolbarButton(animal: animal)
                .id(animal.id)
        }
        ToolbarSpacer(.flexible, placement: .bottomBar)
        ToolbarItem(placement: .bottomBar) {
            TagToolbarButton(animal: animal)
                .id(animal.id)
        }
    }
}

/// Opens the tag checklist (wishlist included); filled when the animal has a tag.
struct TagToolbarButton: View {
    let animal: Animal

    @Query private var tags: [AnimalTag]
    @State private var isPicking = false

    var body: some View {
        let mine = tags.filter { $0.contains(animal.id) }
        let onWishlist = mine.contains(where: \.isWishlist)
        Button { isPicking = true } label: {
            Label(mine.isEmpty ? LocalizedStringKey("Add Tag") : "Edit Tags",
                  systemImage: onWishlist ? "star.fill" : mine.isEmpty ? "tag" : "tag.fill")
        }
        .tint(onWishlist ? .yellow : nil)
        .sensoryFeedback(.selection, trigger: mine.count)
        .sheet(isPresented: $isPicking) {
            TagPickerView(animal: animal)
        }
    }
}

// MARK: - Seen button

/// Bottom toolbar button that puts the animal on the life list, or takes it off after asking.
/// After marking an animal seen it offers to record the sighting right away.
struct SeenToolbarButton: View {
    let animal: Animal

    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]
    @State private var isConfirmingRemove = false
    @State private var isOfferingSighting = false
    @State private var isEditingSighting = false

    init(animal: Animal) {
        self.animal = animal
        let id = animal.id
        _seenRecords = Query(filter: #Predicate<SeenAnimal> { $0.taxonID == id })
    }

    private var record: SeenAnimal? { seenRecords.first }

    var body: some View {
        Group {
            if record != nil {
                Button { isConfirmingRemove = true } label: {
                    Label("Seen", systemImage: "checkmark.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.headline)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.glassProminent)
                .tint(.green)
                .accessibilityHint(Text("Removes the animal from your life list"))
            } else {
                Button {
                    withAnimation { modelContext.toggleSeen(animal) }
                    isOfferingSighting = true
                } label: {
                    Label("Mark as Seen", systemImage: "binoculars")
                        .labelStyle(.titleAndIcon)
                        .font(.headline)
                        .padding(.horizontal, 8)
                }
            }
        }
        .sensoryFeedback(.success, trigger: record != nil) { _, isSeen in isSeen }
        .confirmationDialog("Add a sighting?", isPresented: $isOfferingSighting, titleVisibility: .visible) {
            Button("Add Current Date & Location") { addCurrentSighting() }
            Button("Set Date & Location…") { isEditingSighting = true }
            Button("Keep Empty", role: .cancel) {}
        }
        .sheet(isPresented: $isEditingSighting) {
            SightingEditorView(animal: animal)
        }
        .confirmationDialog("Remove from your life list?", isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                withAnimation { modelContext.toggleSeen(animal) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if let record, !record.allSightings.isEmpty {
                Text("Its recorded sightings will be deleted too.")
            }
        }
    }

    /// Records today's date at once, then the position and place once they are known
    /// (left empty if location access is off).
    private func addCurrentSighting() {
        let sighting = Sighting(date: Calendar.current.startOfDay(for: .now))
        modelContext.addSighting(sighting, to: animal)
        let context = modelContext
        Task {
            guard let point = try? await LocationLookup.currentPosition() else { return }
            sighting.latitude = point.latitude
            sighting.longitude = point.longitude
            if let place = await LocationLookup.place(at: point) {
                if let code = place.countryCode, code.count == 2 { sighting.countryCode = code.uppercased() }
                sighting.location = place.name
            }
            try? context.save()
        }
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
