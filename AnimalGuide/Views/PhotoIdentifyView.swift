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

    @State private var pickerItem: PhotosPickerItem?
    @State private var isPickingPhoto = false
    @State private var photo: SightingPhotoProcessing.Processed?
    @State private var image: UIImage?
    @State private var isLoadingPhoto = false
    @State private var hasDate = false
    @State private var date = Date.now
    @State private var point: GeoPoint?
    @State private var placeName: String?
    @State private var scope: Kingdom?
    @State private var results: [PhotoIdentification.Result] = []
    @State private var animals: [Int: Animal] = [:]
    @State private var isIdentifying = false
    @State private var errorMessage: String?
    @State private var sightingAnimal: Animal?

    private var context: PhotoIdentification.Context {
        PhotoIdentification.Context(point: point, date: hasDate ? date : nil)
    }

    private struct Request: Equatable {
        let photo: Data?
        let context: PhotoIdentification.Context
        let scope: Kingdom?
    }

    var body: some View {
        NavigationStack {
            Form {
                photoSection
                if photo != nil {
                    contextSection
                    resultsSection
                }
            }
            .navigationTitle("Identify Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .photosPicker(isPresented: $isPickingPhoto, selection: $pickerItem, matching: .images,
                          preferredItemEncoding: .current)
            .task(id: pickerItem) { await loadPhoto() }
            .task(id: Request(photo: photo?.imageData, context: context, scope: scope)) { await identify() }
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
            .sheet(item: $sightingAnimal) { animal in
                SightingEditorView(animal: animal, prefill: SightingPrefill(
                    photo: photo, date: hasDate ? date : nil, point: point))
                    .environment(\.kingdom, animal.group.kingdom)
                    .environment(libraries[animal.group.kingdom])
            }
            .navigationDestination(for: PhotoIdentification.Result.self) { result in
                let sameSide = result.kingdom == activeKingdom
                AnimalLoaderView(taxonID: result.taxonID)
                    .environment(libraries[result.kingdom])
                    .environment(\.kingdom, result.kingdom)
                    .environment(sameSide ? catalog : nil)
            }
        }
    }

    // MARK: Sections

    private var photoSection: some View {
        Section {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 320)
                    .clipShape(.rect(cornerRadius: 12))
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
            }
            Button {
                isPickingPhoto = true
            } label: {
                if isLoadingPhoto {
                    ProgressView().frame(maxWidth: .infinity)
                } else {
                    Label(photo == nil ? "Choose Photo" : "Choose Another Photo", systemImage: "photo.on.rectangle")
                }
            }
        } footer: {
            if photo == nil {
                Text("The photo is analyzed on your device. When and where it was taken help to tell similar species apart.")
            }
        }
    }

    private var contextSection: some View {
        Section {
            Toggle("Date Known", systemImage: "calendar", isOn: $hasDate.animation())
            if hasDate {
                DatePicker("Taken", selection: $date, in: ...Date.now, displayedComponents: .date)
            }
            NavigationLink {
                MapLocationPicker(point: $point)
            } label: {
                LabeledContent {
                    Text(point == nil ? String(localized: "Not Set") : (placeName ?? point!.formatted))
                        .lineLimit(1)
                } label: {
                    Label("Where", systemImage: "mappin.and.ellipse")
                }
            }
            if point != nil {
                Button("Remove Place", role: .destructive) { point = nil }
            }
            if libraries[.plants] != nil {
                Picker("Look For", selection: $scope) {
                    Text("Animals & Plants").tag(Kingdom?.none)
                    ForEach(Kingdom.allCases) { Text($0.title).tag(Kingdom?.some($0)) }
                }
            }
        } header: {
            Text("When and Where")
        } footer: {
            if point == nil {
                Text("Without a place, species from anywhere in the world are suggested.")
            }
        }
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
            } else {
                ForEach(results) { result in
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

    @ViewBuilder
    private func resultRow(_ result: PhotoIdentification.Result) -> some View {
        if let domestic = DomesticAnimal.named(result.taxonID) {
            domesticRow(domestic, result)
        } else {
            speciesRow(result)
        }
    }

    /// A domestic animal: not in the catalog, so no species page and no sighting.
    private func domesticRow(_ domestic: DomesticAnimal, _ result: PhotoIdentification.Result) -> some View {
        HStack(spacing: 12) {
            TaxonPhotoView(taxonID: result.taxonID, group: domestic.group, style: .thumbnail)
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(domestic.name)
                    .font(.headline)
                    .lineLimit(1)
                Text(domestic.scientificName)
                    .font(.caption)
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text("Domestic animal · not in the guide")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Text(result.probability, format: .percent.precision(.fractionLength(0)))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(result.probability > 0.5 ? Color.accentColor : .secondary)
        }
    }

    private func speciesRow(_ result: PhotoIdentification.Result) -> some View {
        let animal = animals[result.taxonID]
        return HStack(spacing: 12) {
            NavigationLink(value: result) {
                HStack(spacing: 12) {
                    TaxonPhotoView(taxonID: result.taxonID, group: animal?.group ?? .other, style: .thumbnail)
                        .frame(width: 56, height: 56)
                        .clipShape(.rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(animal?.displayName ?? "…")
                            .font(.headline)
                            .lineLimit(1)
                        if let animal {
                            Text(animal.scientificName)
                                .font(.caption)
                                .italic()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Text(evidence(result))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Text(result.probability, format: .percent.precision(.fractionLength(0)))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                        .foregroundStyle(result.probability > 0.5 ? Color.accentColor : .secondary)
                }
            }
            if let animal {
                Button {
                    sightingAnimal = animal
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title2)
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
        guard let pickerItem else { return }
        isLoadingPhoto = true
        defer { isLoadingPhoto = false }
        guard let data = try? await pickerItem.loadTransferable(type: Data.self) else {
            errorMessage = SpeciesClassifier.Failure.unreadableImage.localizedDescription
            return
        }
        let processed = await Task.detached { SightingPhotoProcessing.process(data) }.value
        guard let processed else {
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
    }

    private func identify() async {
        guard let photo, let cgImage = UIImage(data: photo.imageData)?.cgImage else { return }
        // Let quick edits of the date or place settle before analyzing again.
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        isIdentifying = true
        defer { isIdentifying = false }
        var searched: [AnimalLibrary] = []
        for kingdom in Kingdom.allCases where scope == nil || scope == kingdom {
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
                if DomesticAnimal.named(result.taxonID) != nil {
                    continue
                } else if let known = animals[result.taxonID] {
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

extension PhotoIdentification.Result: Hashable {
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.taxonID == rhs.taxonID }
    func hash(into hasher: inout Hasher) { hasher.combine(taxonID) }
}

/// Values a new sighting starts with (from photo identification).
struct SightingPrefill {
    var photo: SightingPhotoProcessing.Processed?
    var date: Date?
    var point: GeoPoint?
}

/// Opens photo identification.
struct IdentifyPhotoButton: View {
    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label("Identify Photo", systemImage: "camera.viewfinder")
        }
        .sheet(isPresented: $isPresented) {
            PhotoIdentifyView()
        }
    }
}
