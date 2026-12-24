import SwiftUI
import SwiftData

/// How animal lists show their animals: compact rows, or full-width photo cards that make
/// visual identification easier. One setting shared by every list.
enum ListLayout: String {
    case list, cards

    static let storageKey = "listLayout"

    /// Until the user chooses: cards on iPad and Mac, where they form a grid, rows on iPhone.
    @MainActor static var standard: ListLayout {
        UIDevice.current.userInterfaceIdiom == .pad ? .cards : .list
    }
}

/// Toolbar button that switches every animal list between rows and cards.
struct ListLayoutButton: View {
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.standard

    var body: some View {
        Button(layout == .list ? LocalizedStringKey("Show as Cards") : LocalizedStringKey("Show as List"),
               systemImage: layout == .list ? "rectangle.grid.1x2" : "list.bullet") {
            withAnimation { layout = layout == .list ? .cards : .list }
        }
    }
}

/// A full-width photo card for an animal, so it can be recognised at a glance.
struct AnimalCard<Details: View>: View {
    let taxonID: Int
    let group: AnimalGroup
    let title: String
    /// The scientific name, shown under a common name.
    let subtitle: String?
    let isSeen: Bool
    /// The animal, when the list has it; otherwise the seen button loads it on demand.
    var animal: Animal?
    /// The user's own photo, shown instead of the iNaturalist one (life list).
    var ownPhoto: SightingPhoto? = nil
    /// Holding the speaker button stops the recording; off where the card's own long press
    /// opens a context menu (which offers Stop instead).
    var stopsSoundOnLongPress = false
    /// Extra lines under the names (group, badges, tags …).
    @ViewBuilder var details: Details

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Group {
                if let ownPhoto {
                    // A clear rectangle sets the size; the photo only fills it.
                    Color.clear.overlay { SightingPhotoImage(photo: ownPhoto, maxPixelSize: 1200) }
                } else {
                    TaxonPhotoView(taxonID: taxonID, group: group, style: .card)
                }
            }
                .aspectRatio(4 / 3, contentMode: .fit)
                .overlay(alignment: .topTrailing) {
                    CardSeenButton(taxonID: taxonID, animal: animal, isSeen: isSeen)
                        .padding(10)
                }
                .overlay(alignment: .bottomTrailing) {
                    ListSoundButton(taxonID: taxonID, style: .card, stopsOnLongPress: stopsSoundOnLongPress)
                        .padding(10)
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.title3.bold())
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                details
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(.rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .contain)
    }
}

extension AnimalCard {
    /// A card for a catalog animal, with the same details as `AnimalRow`.
    init(animal: Animal, isSeen: Bool, showsGroup: Bool = true, isEndemic: Bool = false,
         tags: [AnimalTag] = []) where Details == AnimalCardDetails {
        self.init(taxonID: animal.id, group: animal.group, title: animal.displayName,
                  subtitle: animal.hasCommonName ? animal.scientificName : nil,
                  isSeen: isSeen, animal: animal) {
            AnimalCardDetails(animal: animal, showsGroup: showsGroup, isEndemic: isEndemic, tags: tags)
        }
    }
}

struct AnimalCardDetails: View {
    let animal: Animal
    let showsGroup: Bool
    let isEndemic: Bool
    let tags: [AnimalTag]

    var body: some View {
        if showsGroup || isEndemic {
            HStack(spacing: 6) {
                if showsGroup {
                    CompactLabel(animal.group.title, systemImage: animal.group.symbol)
                        .foregroundStyle(animal.group.color)
                }
                if isEndemic {
                    EndemicBadge()
                }
            }
            .font(.caption)
        }
        TagBadges(tags: tags)
    }
}

/// The card's top-right button, with the animal page's seen icon. The first tap marks the
/// animal seen; once seen, a tap offers to record a sighting.
struct CardSeenButton: View {
    let taxonID: Int
    var animal: Animal?
    let isSeen: Bool

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Environment(\.photoIDFlow) private var photoIDFlow
    @State private var loadedAnimal: Animal?
    @State private var isOfferingSighting = false

    var body: some View {
        Button {
            Task {
                guard let animal = await resolvedAnimal() else { return }
                if let photoIDFlow {
                    photoIDFlow.choose(animal)
                } else if isSeen {
                    isOfferingSighting = true
                } else {
                    // No list-wide animation: it can make a long list jump away from the card.
                    modelContext.toggleSeen(animal)
                }
            }
        } label: {
            Image(systemName: isSeen ? "checkmark.circle.fill" : photoIDFlow != nil ? "plus" : "binoculars.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(isSeen ? .white : .primary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .glassEffect(isSeen ? .regular.tint(.seen).interactive() : .regular.interactive(), in: .circle)
                .animation(.default, value: isSeen)
                .contentShape(.circle)
        }
        .buttonStyle(.borderless) // tapping the button must not open the detail page
        .sensoryFeedback(.success, trigger: isSeen) { _, seen in seen }
        .accessibilityLabel(isSeen || photoIDFlow != nil ? Text("Add Sighting") : Text("Mark as Seen"))
        .sightingOptions(isPresented: $isOfferingSighting, animal: animal ?? loadedAnimal)
    }

    private func resolvedAnimal() async -> Animal? {
        if let animal = animal ?? loadedAnimal { return animal }
        loadedAnimal = try? await library.animal(id: taxonID)
        return loadedAnimal
    }
}

extension View {
    /// A list row showing an animal card: full width, without row background, separator or
    /// disclosure chevron, opening `value` when tapped.
    func animalCardRow<Value: Hashable>(value: Value) -> some View {
        // A hidden link: a visible one would add a chevron beside the card.
        background {
            NavigationLink(value: value) { EmptyView() }
                .opacity(0)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
    }

    /// Asks how to record a sighting: now and here, or with a chosen date and place.
    func sightingOptions(isPresented: Binding<Bool>, animal: Animal?) -> some View {
        modifier(SightingOptions(isPresented: isPresented, animal: animal))
    }
}

private struct SightingOptions: ViewModifier {
    @Binding var isPresented: Bool
    let animal: Animal?

    @Environment(\.modelContext) private var modelContext
    @State private var isEditing = false
    @State private var saveError: String?

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Add a sighting?", isPresented: $isPresented, titleVisibility: .visible) {
                if let animal {
                    Button("Add Current Date & Location") {
                        do {
                            try modelContext.addCurrentSighting(to: animal)
                        } catch {
                            saveError = error.localizedDescription
                        }
                    }
                    Button("Set Date & Location…") { isEditing = true }
                }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Could Not Save Sighting", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(saveError ?? "")
            }
            .sheet(isPresented: $isEditing) {
                if let animal {
                    SightingEditorView(animal: animal)
                }
            }
    }
}

extension ModelContext {
    /// Records today's date and the time at once, then the position and place once they are known
    /// (left empty if location access is off).
    @MainActor
    func addCurrentSighting(to animal: Animal) throws {
        let sighting = Sighting(date: Calendar.current.startOfDay(for: .now))
        if Sighting.savesTime { sighting.minuteOfDay = ClockTime.minutes(of: .now) }
        try saveSightingChanges { try insertSighting(sighting, for: animal) }
        Task {
            guard let point = try? await LocationLookup.currentPosition() else { return }
            let place = await LocationLookup.place(at: point)
            guard sighting.modelContext != nil, !sighting.isDeleted, sighting.point == nil else { return }
            // Location enrichment is optional. If it fails, the dated sighting is already saved.
            try? saveSightingChanges {
                sighting.latitude = point.latitude
                sighting.longitude = point.longitude
                if sighting.countryCode == nil, let code = place?.countryCode, code.count == 2 {
                    sighting.countryCode = code.uppercased()
                }
                if sighting.location == nil { sighting.location = place?.name }
            }
        }
    }
}
