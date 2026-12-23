import SwiftUI
import SwiftData

/// Adds or edits one sighting: an optional date, GPS position, country and place.
struct SightingEditorView: View {
    var animal: Animal? = nil
    /// The sighting to edit, or nil to add a new one.
    var sighting: Sighting?
    /// Countries where the animal lives, offered first in the country picker.
    var suggestedCountries: [Region] = []
    /// Photo, date and place a new sighting starts with (from photo identification).
    var prefill: SightingPrefill? = nil
    /// Called with the animal after a new sighting was saved (photo identification
    /// then opens it in the life list).
    var onSave: ((Animal) -> Void)? = nil

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(\.kingdom) private var kingdom
    @State private var identifiedAnimal: Animal?
    @State private var didLoad = false
    @State private var hasDate = true
    @State private var date = Date.now
    /// Minutes since midnight; nil without a time.
    @State private var minute: Int?
    /// The time is still the current one a new sighting starts with, not chosen or from a photo.
    @State private var isDefaultMinute = false
    @State private var countryCode: String?
    @State private var location = ""
    @State private var point: GeoPoint?
    /// Set to start a position lookup; nil when none is running. The lookup is tied to the
    /// sheet, so closing it stops the lookup.
    @State private var locationRequest: UUID?
    @State private var locationError: String?
    /// Place name last filled in from the pin, so a new pin may replace it.
    @State private var autoFilledPlace: String?
    /// Pin set from a searched or earlier place, which already brings its name and country.
    @State private var pickedPoint: GeoPoint?
    @State private var notes = ""
    @State private var photos: [EditorPhoto] = []
    @State private var didUsePhotoMetadata = false
    @State private var saveError: String?
    @State private var isConfirmingDeletion = false
    @State private var isConfirmingDiscard = false
    /// The form as it was opened, to tell whether closing would lose anything.
    @State private var initialDraft: Draft?

    /// Everything the form can change, for detecting unsaved edits.
    private struct Draft: Equatable {
        var animalID: Int?
        var date: Date?
        var minute: Int?
        var countryCode: String?
        var location: String
        var point: GeoPoint?
        var notes: String
        var photoIDs: [UUID]
    }

    private var draft: Draft {
        Draft(animalID: identifiedAnimal?.id,
              date: hasDate ? Calendar.current.startOfDay(for: date) : nil,
              minute: hasDate ? minute : nil,
              countryCode: countryCode,
              location: location.trimmingCharacters(in: .whitespacesAndNewlines),
              point: point,
              notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
              photoIDs: photos.map(\.id))
    }

    private var hasChanges: Bool { initialDraft.map { $0 != draft } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if animal == nil {
                    Section {
                        NavigationLink {
                            SightingAnimalPicker(selection: $identifiedAnimal)
                        } label: {
                            LabeledContent("Animal") {
                                Text(identifiedAnimal?.displayName ?? String(localized: "Unidentified"))
                            }
                        }
                        if identifiedAnimal != nil {
                            Button("Clear Identification", systemImage: "xmark.circle") {
                                identifiedAnimal = nil
                            }
                        }
                    } footer: {
                        Text(kingdom.key("Leave the animal unidentified to finish identifying it later in your life list.", "Leave the plant unidentified to finish identifying it later in your life list."))
                    }
                }
                Section {
                    Toggle("Date", systemImage: "calendar", isOn: $hasDate.animation())
                    if hasDate {
                        // Compact keeps location, notes and photos within reach; the calendar opens on tap.
                        DatePicker("Seen on", selection: $date, in: ...Date.now, displayedComponents: .date)
                            .onChange(of: date) {
                                // The current time says nothing about another day.
                                if isDefaultMinute, !Calendar.current.isDateInToday(date) { minute = nil }
                            }
                        if Sighting.savesTime { timeRow }
                    }
                }
                SightingPhotosSection(photos: $photos, day: hasDate ? date : nil, onPicked: usePhotoMetadata)
                Section {
                    if let point {
                        SightingMapPreview(point: point)
                            .frame(height: 160)
                            .listRowInsets(EdgeInsets())
                        LabeledContent("Coordinates") {
                            Text(point.formatted).monospacedDigit()
                        }
                    }
                    Button {
                        locationError = nil
                        locationRequest = UUID()
                    } label: {
                        Label {
                            Text(isLocating ? LocalizedStringKey("Locating…") : "Use Current Location")
                        } icon: {
                            if isLocating {
                                ProgressView()
                            } else {
                                Image(systemName: "location.fill")
                            }
                        }
                    }
                    .disabled(isLocating)
                    NavigationLink {
                        MapLocationPicker(point: $point, onPickPlace: usePickedPlace)
                    } label: {
                        Label("Select Place", systemImage: "map")
                    }
                    if point != nil {
                        Button("Remove Pin", systemImage: "mappin.slash", role: .destructive) {
                            withAnimation { point = nil }
                        }
                    }
                    NavigationLink {
                        CountryPickerView(selection: $countryCode, suggested: suggestedCountries)
                    } label: {
                        LabeledContent {
                            if let countryCode {
                                Text("\(Region.flag(forISOCode: countryCode) ?? "") \(Locale.current.localizedString(forRegionCode: countryCode) ?? countryCode)")
                            } else {
                                Text("None")
                            }
                        } label: {
                            Label("Country", systemImage: "flag")
                        }
                    }
                    TextField("Place, e.g. Masai Mara", text: $location)
                } header: {
                    Text("Location")
                } footer: {
                    if let locationError {
                        Text(locationError)
                    }
                }
                Section("Notes") {
                    TextField("What did you see? e.g. two cubs crossing the road at dawn",
                              text: $notes, axis: .vertical)
                        .lineLimit(3...10)
                }
                if sighting != nil {
                    Section {
                        Button("Delete Sighting", role: .destructive) {
                            isConfirmingDeletion = true
                        }
                    }
                }
            }
            .navigationTitle(sighting == nil ? Text("New Sighting") : Text("Edit Sighting"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") {
                        if hasChanges { isConfirmingDiscard = true } else { dismiss() }
                    }
                    .confirmationDialog("Discard this sighting?", isPresented: $isConfirmingDiscard,
                                        titleVisibility: .visible) {
                        Button("Discard Changes", role: .destructive) { dismiss() }
                        Button("Keep Editing", role: .cancel) {}
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
            .confirmationDialog("Delete this sighting?", isPresented: $isConfirmingDeletion, titleVisibility: .visible) {
                Button("Delete Sighting", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Could Not Save Sighting", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .interactiveDismissDisabled(hasChanges)
            .onAppear(perform: load)
            .onChange(of: point) {
                // A pin chosen on the map, or removed, replaces a lookup still running.
                locationRequest = nil
                locationError = nil
            }
        }
        // On the stack, not the form: pushing the map or country picker must not cancel these.
        .task(id: locationRequest) { await useCurrentLocation() }
        .task(id: point) {
            guard let point, point != sighting?.point, point != pickedPoint else { return }
            await fillPlace(from: point)
        }
    }

    /// The time of day, or a button to add one.
    @ViewBuilder
    private var timeRow: some View {
        if let minute {
            HStack {
                DatePicker("Time", selection: Binding(
                    get: { ClockTime.date(minute) },
                    set: { self.minute = ClockTime.minutes(of: $0); isDefaultMinute = false }
                ), displayedComponents: .hourAndMinute)
                Button {
                    withAnimation { self.minute = nil }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("Remove Time"))
            }
        } else {
            Button("Add Time") {
                withAnimation { minute = ClockTime.minutes(of: .now) }
                isDefaultMinute = false
            }
        }
    }

    private var isLocating: Bool { locationRequest != nil }

    private func load() {
        guard !didLoad else { return }
        didLoad = true
        defer { initialDraft = draft }
        guard let sighting else {
            minute = ClockTime.minutes(of: .now)
            isDefaultMinute = true
            if let prefill {
                if let photo = prefill.photo {
                    photos = [EditorPhoto(source: .new(photo), thumbnail: photo.thumbnailData.flatMap(UIImage.init(data:)))]
                }
                if let day = prefill.date {
                    hasDate = true
                    date = day
                }
                minute = prefill.minute
                isDefaultMinute = false
                point = prefill.point
                didUsePhotoMetadata = true
            }
            return
        }
        hasDate = sighting.date != nil
        date = sighting.date ?? .now
        minute = sighting.minuteOfDay
        countryCode = sighting.countryCode
        location = sighting.location ?? ""
        point = sighting.point
        notes = sighting.notes ?? ""
        photos = sighting.sortedPhotos.map { EditorPhoto(source: .saved($0)) }
    }

    /// The first newly added photo with a position sets the sighting's position. The first
    /// with a date fills in a new sighting's date while it is still the default (today).
    private func usePhotoMetadata(_ added: [SightingPhotoProcessing.Processed]) {
        if let location = added.lazy.compactMap(\.location).first {
            withAnimation { point = location }
        }
        guard sighting == nil, !didUsePhotoMetadata,
              let dated = added.first(where: { $0.takenAt != nil }), let takenAt = dated.takenAt else { return }
        didUsePhotoMetadata = true
        if Calendar.current.isDateInToday(date), takenAt <= .now {
            hasDate = true
            date = takenAt
            minute = dated.takenMinute ?? ClockTime.minutes(of: takenAt)
            isDefaultMinute = false
        }
    }

    /// Deletes removed photos and adds newly picked ones.
    private func savePhotos(to target: Sighting) {
        let kept = Set(photos.compactMap { photo -> PersistentIdentifier? in
            if case .saved(let saved) = photo.source { saved.persistentModelID } else { nil }
        })
        for saved in target.photos ?? [] where !kept.contains(saved.persistentModelID) {
            modelContext.delete(saved)
        }
        for photo in photos {
            guard case .new(let processed) = photo.source else { continue }
            let new = SightingPhoto(imageData: processed.imageData, thumbnailData: processed.thumbnailData)
            modelContext.insert(new)
            new.sighting = target
        }
    }

    private func useCurrentLocation() async {
        guard locationRequest != nil else { return }
        do {
            let current = try await LocationLookup.currentPosition()
            try Task.checkCancellation()
            withAnimation { point = current }
            locationRequest = nil  // also when the position equals the current pin
        } catch {
            guard !Task.isCancelled else { return }
            locationRequest = nil
            locationError = error.localizedDescription
        }
    }

    /// Takes over a place from the search or an earlier sighting. Its name replaces an empty or
    /// filled-in place name, like a pin's, so a later pin may replace it again.
    private func usePickedPlace(_ place: PickedPlace) {
        let current = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name = place.name, current.isEmpty || current == autoFilledPlace {
            location = name
            autoFilledPlace = name
        }
        if let code = place.countryCode {
            countryCode = code
        }
        if let newPoint = place.point {
            // Look up what the place lacks, as for a pin.
            pickedPoint = place.name != nil && place.countryCode != nil ? newPoint : nil
            withAnimation { point = newPoint }
        }
    }

    /// Sets the country (and an empty place) from a newly placed pin.
    private func fillPlace(from newPoint: GeoPoint) async {
        guard let place = await LocationLookup.place(at: newPoint), !Task.isCancelled,
              point == newPoint else { return }
        if let code = place.countryCode, code.count == 2 {
            countryCode = code.uppercased()
        }
        let current = location.trimmingCharacters(in: .whitespacesAndNewlines)
        if let name = place.name, current.isEmpty || current == autoFilledPlace {
            location = name
            autoFilledPlace = name
        }
    }

    private func save() {
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = sighting ?? Sighting()
        do {
            try modelContext.saveSightingChanges {
                if let selected = animal ?? identifiedAnimal {
                    if sighting == nil || target.needsIdentification {
                        try modelContext.insertSighting(target, for: selected)
                    }
                } else if sighting == nil {
                    target.needsIdentification = true
                    modelContext.insert(target)
                }
                target.date = hasDate ? Calendar.current.startOfDay(for: date) : nil
                if Sighting.savesTime { target.minuteOfDay = hasDate ? minute : nil }
                target.countryCode = countryCode
                target.location = place.isEmpty ? nil : place
                target.latitude = point?.latitude
                target.longitude = point?.longitude
                let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                target.notes = trimmedNotes.isEmpty ? nil : trimmedNotes
                savePhotos(to: target)
            }
            if sighting == nil, let selected = animal ?? identifiedAnimal { onSave?(selected) }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func delete() {
        guard let sighting else { return }
        do {
            try modelContext.saveSightingChanges { modelContext.delete(sighting) }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// Searchable list of countries; the animal's range countries come first.
struct CountryPickerView: View {
    @Binding var selection: String?
    var suggested: [Region] = []

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var allCountries: [Region] {
        library.regions
            .filter { $0.kind == .country && $0.isoCode?.count == 2 }
            .sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    var body: some View {
        let query = searchText.trimmingCharacters(in: .whitespaces)
        List {
            if query.isEmpty {
                Section {
                    row(code: nil, title: String(localized: "None"))
                }
                let suggestions = suggested.filter { $0.kind == .country && $0.isoCode?.count == 2 }
                if !suggestions.isEmpty {
                    Section("Where It Lives") {
                        ForEach(suggestions) { row(for: $0) }
                    }
                }
                Section("All Countries") {
                    ForEach(allCountries) { row(for: $0) }
                }
            } else {
                ForEach(allCountries.filter {
                    $0.displayName.localizedStandardContains(query)
                        || $0.name.localizedStandardContains(query)
                        || $0.isoCode?.caseInsensitiveCompare(query) == .orderedSame
                }) { row(for: $0) }
            }
        }
        .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Country")
        .navigationTitle("Country")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(for country: Region) -> some View {
        row(code: country.isoCode, title: "\(country.flag ?? "") \(country.displayName)")
    }

    private func row(code: String?, title: String) -> some View {
        Button {
            selection = code
            dismiss()
        } label: {
            HStack {
                Text(title)
                Spacer()
                if selection == code {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .tint(.primary)
    }
}

/// One sighting in the detail page's seen card.
struct SightingRow: View {
    let sighting: Sighting

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let flag = sighting.flag {
                    Text(flag)
                } else {
                    Image(systemName: "mappin.and.ellipse")
                        .foregroundStyle(.green)
                }
            }
            .font(.title2)
            .frame(width: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(sighting.placeDescription ?? sighting.point?.formatted ?? String(localized: "Unknown location"))
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 6) {
                    if let date = sighting.date {
                        Text(date, format: .dateTime.day().month(.wide).year())
                        if let time = sighting.timeDescription { Text(verbatim: time) }
                    } else {
                        Text("No date")
                    }
                    if sighting.point != nil {
                        Image(systemName: "location.fill")
                            .imageScale(.small)
                            .accessibilityLabel("GPS position")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let notes = sighting.trimmedNotes {
                    Text(notes)
                        .font(.caption)
                        .lineLimit(2)
                        .padding(.top, 2)
                }
                let photos = sighting.sortedPhotos
                if !photos.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(photos.prefix(4)) { photo in
                            SightingPhotoThumbnail(photo: photo, size: 44, cornerRadius: 8)
                        }
                        if photos.count > 4 {
                            Text("+\(photos.count - 4)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}

extension View {
    /// Asks before unmarking an animal whose recorded sightings would be deleted.
    func unmarkSeenConfirmation(_ animal: Binding<Animal?>) -> some View {
        modifier(UnmarkSeenConfirmation(animal: animal))
    }
}

private struct UnmarkSeenConfirmation: ViewModifier {
    @Binding var animal: Animal?
    @Environment(\.modelContext) private var modelContext

    func body(content: Content) -> some View {
        content.alert("Remove from your life list?",
                      isPresented: Binding(get: { animal != nil },
                                           set: { if !$0 { animal = nil } }),
                      presenting: animal) { animal in
            Button("Remove", role: .destructive) {
                withAnimation { modelContext.toggleSeen(animal) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its recorded sightings will be deleted too.")
        }
    }
}

extension ModelContext {
    /// Toggles "seen", but asks first (via `confirm`) when unmarking would
    /// delete recorded sightings.
    func toggleSeen(_ animal: Animal, confirm: (Animal) -> Void) {
        if let record = seenRecord(for: animal), !record.allSightings.isEmpty {
            confirm(animal)
        } else {
            // No list-wide animation: it can make a long list jump away from the row.
            toggleSeen(animal)
        }
    }
}
