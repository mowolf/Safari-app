import SwiftUI

/// Set on species pages opened from photo identification. Everything that would mark an animal
/// seen there (also on pages opened further on, from links or lists of similar animals) adds
/// the identified photo as a sighting instead, and the page can be compared with the photo.
struct PhotoIDFlow {
    /// The photo being identified.
    let photo: UIImage
    /// "This is my animal": opens the sighting editor with the photo, its date and place.
    let choose: @MainActor (Animal) -> Void
}

extension EnvironmentValues {
    /// Nil outside photo identification.
    @Entry var photoIDFlow: PhotoIDFlow?
}

/// A suggestion's species page as its own card over photo identification: swiping it down
/// returns to the suggestions.
struct PhotoIDSpeciesView: View {
    let taxonID: Int
    let photo: UIImage
    let prefill: SightingPrefill
    /// Called with the animal once its sighting was saved; the card then closes itself.
    let onSave: (Animal) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.catalogLibraries) private var libraries
    @State private var chosenAnimal: Animal?
    @State private var didSave = false

    var body: some View {
        NavigationStack {
            AnimalLoaderView(taxonID: taxonID)
                .regionDestinations()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        // On the stack, so that every page pushed later has it too.
        .environment(\.photoIDFlow, PhotoIDFlow(photo: photo, choose: { chosenAnimal = $0 }))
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

    @State private var isComparing = false

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 12) {
                // Keeps its room when there is nothing similar to offer (plants).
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
        .fullScreenCover(isPresented: $isComparing) {
            PhotoCompareView(photo: flow.photo, animal: animal)
        }
    }
}

/// The user's photo above the species' photos, which swipe sideways. Both can be zoomed.
struct PhotoCompareView: View {
    static let symbol = "square.split.2x1"

    let photo: UIImage
    let animal: Animal

    @Environment(\.dismiss) private var dismiss
    @State private var speciesPhotos: [TaxonPhoto] = []
    @State private var didLoad = false
    @State private var selection = 0
    @State private var isOwnPhotoZoomed = false
    @State private var isZoomed = false

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                // On top of each other, or side by side when the screen is wide.
                let layout = geometry.size.width > geometry.size.height
                    ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
                layout {
                    ZoomablePhoto(image: photo, isZoomed: $isOwnPhotoZoomed)
                        .clipped()
                        .overlay(alignment: .topLeading) { caption(Text("Your Photo")) }
                        .accessibilityElement()
                        .accessibilityLabel(Text("Your Photo"))
                    species
                        .clipped()
                }
            }
            .background(.black)
            .navigationTitle(animal.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            speciesPhotos = await TaxonMediaService.shared.media(for: animal.id)?.galleryPhotos ?? []
            // More photos when online; the first one stays.
            let gallery = await TaxonMediaService.shared.gallery(for: animal.id)
            if gallery.count > speciesPhotos.count {
                let first = speciesPhotos.first
                speciesPhotos = (first.map { [$0] } ?? []) + gallery.filter { $0.url != first?.url }
            }
            didLoad = true
        }
    }

    @ViewBuilder
    private var species: some View {
        if speciesPhotos.isEmpty {
            Group {
                if didLoad {
                    ContentUnavailableView("No Photos", systemImage: "photo")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            TabView(selection: $selection) {
                ForEach(Array(speciesPhotos.enumerated()), id: \.element.url) { index, photo in
                    ZoomablePhoto(photo: photo, isZoomed: $isZoomed)
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .scrollDisabled(isZoomed)
            .overlay(alignment: .topLeading) {
                if speciesPhotos.count > 1 {
                    caption(Text("\(selection + 1) of \(speciesPhotos.count)").monospacedDigit())
                }
            }
            .overlay(alignment: .bottom) {
                if speciesPhotos.indices.contains(selection), let credit = speciesPhotos[selection].credit {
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

    private func caption(_ text: Text) -> some View {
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
