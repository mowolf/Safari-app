import SwiftUI
import SwiftData

/// Adds or edits one sighting: an optional date, country and place.
struct SightingEditorView: View {
    let animal: Animal
    /// The sighting to edit, or nil to add a new one.
    var sighting: Sighting?
    /// Countries where the animal lives, offered first in the country picker.
    var suggestedCountries: [Region] = []

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var hasDate = true
    @State private var date = Date.now
    @State private var countryCode: String?
    @State private var location = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Date", systemImage: "calendar", isOn: $hasDate.animation())
                    if hasDate {
                        DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                            .datePickerStyle(.graphical)
                    }
                }
                Section("Location") {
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
                }
                if let sighting {
                    Section {
                        Button("Delete Sighting", role: .destructive) {
                            modelContext.delete(sighting)
                            try? modelContext.save()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(sighting == nil ? Text("New Sighting") : Text("Edit Sighting"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func load() {
        guard let sighting else { return }
        hasDate = sighting.date != nil
        date = sighting.date ?? .now
        countryCode = sighting.countryCode
        location = sighting.location ?? ""
    }

    private func save() {
        let place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = sighting ?? Sighting()
        target.date = hasDate ? Calendar.current.startOfDay(for: date) : nil
        target.countryCode = countryCode
        target.location = place.isEmpty ? nil : place
        if sighting == nil {
            modelContext.addSighting(target, to: animal)
        } else {
            try? modelContext.save()
        }
        dismiss()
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
                Text(sighting.placeDescription ?? String(localized: "Unknown location"))
                    .font(.subheadline.weight(.semibold))
                Group {
                    if let date = sighting.date {
                        Text(date, format: .dateTime.day().month(.wide).year())
                    } else {
                        Text("No date")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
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
        content.confirmationDialog("Remove from your life list?",
                                   isPresented: Binding(get: { animal != nil },
                                                        set: { if !$0 { animal = nil } }),
                                   titleVisibility: .visible,
                                   presenting: animal) { animal in
            Button("Remove", role: .destructive) {
                withAnimation { modelContext.toggleSeen(animal) }
            }
        } message: { _ in
            Text("Its recorded sightings will be deleted too.")
        }
    }
}

extension ModelContext {
    /// Toggles "seen", but asks first (via `confirm`) when unmarking would
    /// delete recorded sightings.
    func toggleSeen(_ animal: Animal, confirm: (Animal) -> Void) {
        if let record = seenRecord(for: animal), !record.sightings.isEmpty {
            confirm(animal)
        } else {
            withAnimation { toggleSeen(animal) }
        }
    }
}
