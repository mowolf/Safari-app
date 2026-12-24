import PhotosUI
import SwiftUI

/// Identify the animal or plant in a photo: pick a photo, check when and where it was taken
/// (from the photo, or set by hand), and see the likeliest species from BioCLIP, weighted by
/// place and season. A suggestion can be opened, or added to the life list as a sighting
/// with the photo, its date and place.
struct PhotoIdentifyView: View {
    @Environment(\.catalogLibraries) private var libraries
    @Environment(\.kingdom) private var activeKingdom
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.showInLifeList) private var showInLifeList

    @State private var pickedPhoto: PickedPhoto?
    /// The photo whose date and place were read: tasks run again when the view reappears
    /// (back from the map), which must not reset what the user entered.
    @State private var loadedPhoto: PickedPhoto?

    /// Opens with a photo already chosen (from the Identify tab).
    init(photo: PickedPhoto? = nil) {
        _pickedPhoto = State(initialValue: photo)
    }
    @State private var isPickingPhoto = false
    @State private var photo: SightingPhotoProcessing.Processed?
    @State private var image: UIImage?
    @State private var isLoadingPhoto = false
    @State private var hasDate = false
    @State private var date = Date.now
    @State private var point: GeoPoint?
    @State private var placeName: String?
    @State private var results: [PhotoIdentification.Result] = []
    @State private var animals: [Int: Animal] = [:]
    @State private var isIdentifying = false
    @State private var errorMessage: String?
    /// Shows the suggestions although none of them is a clear match.
    @State private var showsUnclearGuesses = false
    @State private var sightingAnimal: Animal?
    /// The suggestion whose species page is open, as a card of its own.
    @State private var openedResult: PhotoIdentification.Result?
    @State private var comparedAnimal: Animal?
    @State private var isWide = false
    /// The species of the photo's country, kept while suggestions are opened and closed.
    @State private var catalogs = PhotoIDCatalogs()
    /// The animal of a sighting just added, shown in the life list once the editor closes.
    @State private var addedAnimal: Animal?

    private var context: PhotoIdentification.Context {
        PhotoIdentification.Context(point: point, date: hasDate ? date : nil)
    }

    /// The photo's time of day, unless another day was set by hand.
    private var takenMinute: Int? {
        guard hasDate, let photo, let takenAt = photo.takenAt,
              Calendar.current.isDate(takenAt, inSameDayAs: date) else { return nil }
        return photo.takenMinute ?? ClockTime.minutes(of: takenAt)
    }

    /// What a sighting of a suggestion starts with.
    private var prefill: SightingPrefill {
        SightingPrefill(photo: photo, date: hasDate ? date : nil, minute: takenMinute, point: point)
    }

    /// Suggestions that round to 0 % are noise.
    private var shownResults: [PhotoIdentification.Result] {
        results.filter { $0.probability >= 0.005 }
    }

    private var suggestedAnimals: [Animal] {
        shownResults.compactMap { animals[$0.taxonID] }
    }

    /// The photo above its suggestions, or beside them in a wide window.
    private var layout: AnyLayout {
        isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 8))
    }

    private struct Request: Equatable {
        let photo: Data?
        let context: PhotoIdentification.Context
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if let image {
                    // Stays in view for reference; only the suggestions scroll.
                    layout {
                        VStack(spacing: 8) {
                            photoHeader(image)
                            if photo != nil { contextBar }
                            if isWide { Spacer(minLength: 0) }
                        }
                        if photo != nil {
                            List { resultsSection }
                                .listStyle(.insetGrouped)
                                .contentMargins(.top, 0, for: .scrollContent)
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    Form { choosePhotoSection }
                }
            }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 680 } action: { isWide = $0 }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Identify Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                if photo != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Choose Another Photo", systemImage: "photo.on.rectangle") {
                            isPickingPhoto = true
                        }
                        .disabled(isLoadingPhoto)
                    }
                }
            }
            .libraryPhotoPicker(isPresented: $isPickingPhoto) { picked in
                if let first = picked.first { pickedPhoto = first }
            }
            .task(id: pickedPhoto) { await loadPhoto() }
            .task(id: Request(photo: photo?.imageData, context: context)) { await identify() }
            .task {
                await SpeciesClassifier.shared.prepare()
            }
            .task(id: point) {
                placeName = nil
                guard let point else { return }
                let place = await LocationLookup.place(at: point)
                placeName = [place?.name, place?.countryCode.flatMap { Locale.current.localizedString(forRegionCode: $0) }]
                    .compactMap { $0 }.joined(separator: ", ")
            }
            .sheet(item: $sightingAnimal, onDismiss: showAddedSighting) { animal in
                SightingEditorView(animal: animal, prefill: prefill, onSave: { addedAnimal = $0 })
                    .environment(\.kingdom, animal.group.kingdom)
                    .environment(libraries[animal.group.kingdom])
            }
            // A card, not a pushed page: swiping it down returns here instead of closing
            // photo identification.
            .sheet(item: $openedResult, onDismiss: showAddedSighting) { result in
                if let image {
                    PhotoIDSpeciesView(taxonID: result.taxonID, kingdom: result.kingdom, photo: image,
                                       suggestions: suggestedAnimals, catalogs: catalogs, prefill: prefill, onSave: { addedAnimal = $0 })
                }
            }
            .fullScreenCover(item: $comparedAnimal) { animal in
                if let image { PhotoCompareView(photo: image, animal: animal, animals: suggestedAnimals) }
            }
        }
    }

    /// After a sighting was added: close identification and open the animal in the life list.
    private func showAddedSighting() {
        guard let animal = addedAnimal else { return }
        addedAnimal = nil
        dismiss()
        showInLifeList?(animal)
    }

    // MARK: Sections

    private func photoHeader(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .clipShape(.rect(cornerRadius: 12))
            .frame(maxWidth: .infinity, maxHeight: isWide ? .infinity : 220)
            .overlay {
                if isLoadingPhoto { ProgressView() }
            }
            .padding(.horizontal, 16)
            .accessibilityLabel(Text("Your Photo"))
    }

    private var choosePhotoSection: some View {
        Section {
            Button {
                isPickingPhoto = true
            } label: {
                if isLoadingPhoto {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Label("Choose Photo", systemImage: "photo.on.rectangle")
                }
            }
        } footer: {
            Text("The photo is analyzed on your device. When and where it was taken help to tell similar species apart.")
        }
    }

    /// When and where, in one line: filled in from the photo where it has them.
    private var contextBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if hasDate {
                    DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                        .labelsHidden()
                        .fixedSize()
                    removeButton("Remove Date") { hasDate = false }
                } else {
                    Button("Add Date", systemImage: "calendar") {
                        date = .now
                        withAnimation { hasDate = true }
                    }
                    .fixedSize()
                }
                Spacer(minLength: 6)
                NavigationLink {
                    MapLocationPicker(point: $point)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.and.ellipse")
                        if let point {
                            Text(placeName.flatMap { $0.isEmpty ? nil : $0 } ?? point.formatted)
                        } else {
                            Text("Add Place")
                        }
                    }
                    .lineLimit(1)
                    .contentShape(.rect)
                }
                .accessibilityHint(Text("Where"))
                if point != nil {
                    removeButton("Remove Place") { point = nil }
                }
            }
            .font(.subheadline)
            if point == nil {
                Text("Without a place, species from anywhere in the world are suggested.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
    }

    private func removeButton(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation { action() }
        } label: {
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(title))
    }

    @ViewBuilder
    private var resultsSection: some View {
        Section {
            if isIdentifying && results.isEmpty {
                HStack {
                    ProgressView()
                    Text("Analyzing…").foregroundStyle(.secondary)
                }
            } else if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            } else if !results.isEmpty && !PhotoIdentification.isClearMatch(results) && !showsUnclearGuesses {
                VStack(alignment: .leading, spacing: 4) {
                    Label("No Clear Match", systemImage: "questionmark.circle")
                        .font(.headline)
                    Text("The photo may not show an animal or plant, or it is too small or blurry to tell.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button("Show Guesses Anyway") {
                    withAnimation { showsUnclearGuesses = true }
                }
            } else {
                ForEach(shownResults) { result in
                    resultRow(result)
                }
            }
        } header: {
            HStack {
                Text("Suggestions")
                if isIdentifying && !results.isEmpty {
                    Spacer()
                    ProgressView().controlSize(.mini)
                }
            }
        } footer: {
            if !results.isEmpty {
                Text("Suggestions can be wrong. Check the species page before adding a sighting.")
            }
        }
    }

    private func resultRow(_ result: PhotoIdentification.Result) -> some View {
        let animal = animals[result.taxonID]
        return HStack(spacing: 8) {
            Button {
                catalogs.prepare(point: point, appCatalog: catalog, appKingdom: activeKingdom)
                openedResult = result
            } label: {
                HStack(spacing: 12) {
                    TaxonPhotoView(taxonID: result.taxonID, group: animal?.group ?? .other, style: .thumbnail)
                        .frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(animal?.displayName ?? "…")
                            .font(.headline)
                            .lineLimit(2)
                        if let animal {
                            Text(animal.scientificName)
                                .font(.caption)
                                .italic()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        MatchPercent(probability: result.probability)
                        SeenReader(taxonID: result.taxonID) { isSeen in
                            if isSeen {
                                CompactLabel(String(localized: "On your life list"), systemImage: "checkmark.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                        }
                        Text(evidence(result))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 0)
                }
                .opacity(result.probability < 0.5 ? 0.6 : 1)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let animal {
                Button { comparedAnimal = animal } label: {
                    Image(systemName: PhotoCompareView.symbol)
                        .font(.title2)
                        .frame(width: 44, height: 52)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Compare with Photo"))
                Button { sightingAnimal = animal } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.system(size: 40))
                        .frame(width: 52, height: 52)
                        .contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Add Sighting"))
            }
        }
    }

    private func evidence(_ result: PhotoIdentification.Result) -> String {
        var parts: [String] = []
        switch (result.inRange, result.inCountry) {
        case (true, _): parts.append(String(localized: "Lives here"))
        case (false, true): parts.append(String(localized: "In this country, not mapped here"))
        case (_, false): parts.append(String(localized: "Not known from this country"))
        default: break
        }
        if let nearby = result.nearbyObservations {
            parts.append(hasDate ? String(localized: "\(nearby) observations nearby at this time of year")
                                 : String(localized: "\(nearby) observations nearby"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Loading

    private func loadPhoto() async {
        guard let pickedPhoto, pickedPhoto != loadedPhoto else { return }
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        // From the library picker, date and place come from the library (which also knows
        // them when the file's metadata doesn't).
        guard let processed = await pickedPhoto.processed() else {
            errorMessage = SpeciesClassifier.Failure.unreadableImage.localizedDescription
            return
        }
        results = []
        errorMessage = nil
        photo = processed
        image = UIImage(data: processed.imageData)
        if let takenAt = processed.takenAt {
            hasDate = true
            date = min(takenAt, .now)
        } else {
            hasDate = false
        }
        point = processed.location
        loadedPhoto = pickedPhoto
    }

    private func identify() async {
        guard let photo, let cgImage = UIImage(data: photo.imageData)?.cgImage else { return }
        showsUnclearGuesses = false
        // Let quick edits of the date or place settle before analyzing again.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        isIdentifying = true
        defer { isIdentifying = false }
        var searched: [AnimalLibrary] = []
        // Animals and plants alike, whichever side the switch shows: a photo can show either.
        for kingdom in Kingdom.allCases {
            guard let library = libraries[kingdom] else { continue }
            await library.load()
            if case .ready = library.state { searched.append(library) }
        }
        do {
            let found = try await PhotoIdentification.identify(cgImage, context: context, libraries: searched)
            guard !Task.isCancelled else { return }
            errorMessage = found.isEmpty ? String(localized: "No species found.") : nil
            var loaded: [Int: Animal] = [:]
            for result in found {
                if let known = animals[result.taxonID] {
                    loaded[result.taxonID] = known
                } else if let animal = try? await libraries[result.kingdom]?.animal(id: result.taxonID) {
                    loaded[result.taxonID] = animal
                }
            }
            animals.merge(loaded) { new, _ in new }
            withAnimation { results = found }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            results = []
        }
    }
}

/// Values a new sighting starts with (from photo identification).
struct SightingPrefill {
    var photo: SightingPhotoProcessing.Processed?
    var date: Date?
    /// Minutes since midnight.
    var minute: Int?
    var point: GeoPoint?
}

/// How sure a suggestion is, coloured from grey (unlikely) through yellow to green (certain).
private struct MatchPercent: View {
    let probability: Double

    private static let gray = Color(.systemGray)
    private static let yellow = Color(red: 0.9, green: 0.68, blue: 0)
    private static let green = Color(red: 0.15, green: 0.7, blue: 0.3)

    private var color: Color {
        let p = min(max(probability, 0), 1)
        return p < 0.5 ? Self.gray.mix(with: Self.yellow, by: p / 0.5)
                       : Self.yellow.mix(with: Self.green, by: (p - 0.5) / 0.5)
    }

    var body: some View {
        Text(probability, format: .percent.precision(.fractionLength(0)))
            .font(.subheadline.monospacedDigit().weight(.bold))
            .foregroundStyle(color)
    }
}
