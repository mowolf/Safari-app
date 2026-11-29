import SwiftUI
import SwiftData

/// One level of the hierarchy. The root lists the animal groups (Mammals,
/// Birds, …); below that come classes, orders and families. The search bar
/// searches every animal and group inside the node.
struct BrowseView: View {
    let node: BrowseNode
    var changeRegion: (() -> Void)?

    @Environment(AnimalLibrary.self) private var library
    @Environment(RegionCatalog.self) private var catalog
    @Environment(\.modelContext) private var modelContext
    @Query private var seenRecords: [SeenAnimal]
    @State private var searchText = ""
    @State private var pendingUnmark: Animal?

    private static let searchLimit = 150

    private var isRoot: Bool { node == .root }
    private var title: String { isRoot ? catalog.displayName : library.title(for: node) }

    var body: some View {
        let seen = Set(seenRecords.map(\.taxonID))
        let animals = catalog.animals(in: node)
        let query = searchText.trimmingCharacters(in: .whitespaces)

        List {
            if query.isEmpty {
                if !animals.isEmpty {
                    Section {
                        NavigationLink(value: SpeciesList(node: node)) {
                            Label("All \(animals.count) species", systemImage: "list.bullet")
                        }
                    }
                }
                Section {
                    if !animals.isEmpty {
                        RegionProgressView(seen: animals.lazy.filter { seen.contains($0.id) }.count,
                                           total: animals.count,
                                           label: isRoot ? String(localized: "seen here") : String(localized: "seen"))
                    }
                    if isRoot {
                        endemicToggle
                        LocationFilterRow()
                    } else {
                        if catalog.endemicOnly {
                            endemicBanner
                        }
                        if catalog.locationFilter != nil || catalog.isUpdatingLocation {
                            LocationFilterBanner()
                        }
                    }
                }
                if isRoot && !catalog.animals.isEmpty {
                    Section {
                        NavigationLink(value: FinderDestination()) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Identify an Animal")
                                    Text("Narrow down by size, colour, landscape and more")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: "sparkle.magnifyingglass")
                            }
                        }
                    }
                }
                if isRoot {
                    groupsSection(animals: animals, seen: seen)
                } else if let level = node.nextLevel(for: animals) {
                    levelSection(level, seen: seen)
                }
            } else {
                searchResults(query: query, animals: animals, seen: seen)
            }
        }
        .overlay {
            if catalog.isLoading {
                ProgressView()
            } else if animals.isEmpty && catalog.locationFilter != nil && query.isEmpty && !isRoot {
                ContentUnavailableView("No Animals Here", systemImage: "mappin.slash",
                                       description: Text("None of these animals live at this place."))
            } else if animals.isEmpty && catalog.endemicOnly && query.isEmpty && !isRoot {
                ContentUnavailableView("No Endemic Animals", systemImage: "star.slash",
                                       description: Text("None of these animals live only in \(catalog.displayName)."))
            } else if let error = catalog.loadError {
                ContentUnavailableView("Could Not Load Animals", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            }
        }
        .unmarkSeenConfirmation($pendingUnmark)
        .searchable(text: $searchText,
                    prompt: isRoot ? Text("Search all animals in \(title)") : Text("Search \(title)"))
        .navigationTitle(title)
        .toolbar {
            if let changeRegion {
                ToolbarItem(placement: .topBarLeading) {
                    SettingsButton()
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Change Region", systemImage: "globe.europe.africa", action: changeRegion)
                }
            }
        }
    }

    // MARK: Endemic filter

    private var endemicToggle: some View {
        Toggle(isOn: Bindable(catalog).endemicOnly) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Endemic to \(catalog.displayName)")
                    Text(catalog.endemicCount == 0
                         ? String(localized: "No animals live only here")
                         : String(localized: "\(catalog.endemicCount) animals live nowhere else"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: "star.fill").foregroundStyle(.orange)
            }
        }
        .tint(.orange)
        .disabled(catalog.endemicCount == 0 && !catalog.endemicOnly)
    }

    private var endemicBanner: some View {
        HStack {
            Label("Only animals endemic to \(catalog.displayName)", systemImage: "star.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
            Spacer()
            Button("Show All") { catalog.endemicOnly = false }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.borderless)
        }
    }

    // MARK: Levels

    private func groupsSection(animals: [Animal], seen: Set<Int>) -> some View {
        let byGroup = Dictionary(grouping: animals, by: \.group)
        return Section("Animal Groups") {
            ForEach(AnimalGroup.allCases.filter { byGroup[$0] != nil }) { group in
                let members = byGroup[group] ?? []
                NavigationLink(value: BrowseNode(group: group)) {
                    TaxonNodeRow(title: group.title,
                                 subtitle: nil,
                                 icon: .group(group),
                                 count: members.count,
                                 seenCount: members.lazy.filter { seen.contains($0.id) }.count)
                }
            }
        }
    }

    private func levelSection(_ level: BrowseNode.Level, seen: Set<Int>) -> some View {
        Section(level.rank.pluralTitle) {
            ForEach(level.children) { child in
                let taxon = library.higherTaxon(level.rank, child.value)
                NavigationLink(value: node.child(rank: level.rank, value: child.value)) {
                    TaxonNodeRow(title: taxon?.displayName ?? child.value ?? String(localized: "Unclassified"),
                                 subtitle: taxon?.commonName != nil ? taxon?.scientificName : nil,
                                 icon: .taxon(child.animals.first?.id ?? taxon?.id,
                                              node.group ?? child.animals.first?.group ?? .other),
                                 count: child.animals.count,
                                 seenCount: child.animals.lazy.filter { seen.contains($0.id) }.count)
                }
            }
        }
    }

    // MARK: Search

    private struct GroupMatch: Identifiable {
        let rank: TaxonRank
        let value: String
        let taxon: HigherTaxon?
        let group: AnimalGroup
        let count: Int
        /// Most observed animal of the group in the selected regions, shown as its photo.
        let representativeID: Int
        var id: String { HigherTaxon.key(rank, value) }
    }

    @ViewBuilder
    private func searchResults(query: String, animals: [Animal], seen: Set<Int>) -> some View {
        let groups = matchingGroups(query: query, animals: animals)
        let matches = animals.filter { $0.searchKey.localizedStandardContains(query) }

        if !groups.isEmpty {
            Section("Groups") {
                ForEach(groups.prefix(20)) { match in
                    NavigationLink(value: searchNode(for: match)) {
                        TaxonNodeRow(title: match.taxon?.displayName ?? match.value,
                                     subtitle: match.taxon?.commonName != nil ? match.value : nil,
                                     icon: .taxon(match.representativeID, match.group),
                                     count: match.count,
                                     seenCount: nil)
                    }
                }
            }
        }
        Section {
            ForEach(matches.prefix(Self.searchLimit)) { animal in
                NavigationLink(value: animal) {
                    AnimalRow(animal: animal,
                              isSeen: seen.contains(animal.id),
                              showsGroup: node.group == nil,
                              isEndemic: catalog.isEndemic(animal),
                              onToggleSeen: { modelContext.toggleSeen(animal) { pendingUnmark = $0 } })
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        modelContext.toggleSeen(animal) { pendingUnmark = $0 }
                    } label: {
                        seen.contains(animal.id)
                            ? Label("Unmark Seen", systemImage: "eye.slash")
                            : Label("Mark Seen", systemImage: "checkmark.circle")
                    }
                    .tint(seen.contains(animal.id) ? .gray : .green)
                }
            }
        } header: {
            if !matches.isEmpty { Text("Animals") }
        } footer: {
            if matches.count > Self.searchLimit {
                Text("Showing \(Self.searchLimit) of \(matches.count) matches. Refine your search to see more.")
            }
        }
        if groups.isEmpty && matches.isEmpty {
            ContentUnavailableView.search(text: query)
                .listRowBackground(Color.clear)
        }
    }

    /// Classes, orders and families inside the node whose common or scientific name matches.
    private func matchingGroups(query: String, animals: [Animal]) -> [GroupMatch] {
        let constrained = Set(node.constraints.map(\.rank))
        // `animals` is sorted most observed first, so the first animal seen for a
        // group is its most observed member in the selected regions.
        var counts: [String: (rank: TaxonRank, value: String, group: AnimalGroup, count: Int, representativeID: Int)] = [:]
        for animal in animals {
            for rank in TaxonRank.allCases where !constrained.contains(rank) {
                guard let value = rank.value(of: animal) else { continue }
                let key = HigherTaxon.key(rank, value)
                counts[key, default: (rank, value, animal.group, 0, animal.id)].count += 1
            }
        }
        return counts.values.compactMap { entry -> GroupMatch? in
            let taxon = library.higherTaxon(entry.rank, entry.value)
            let names = [entry.value, taxon?.localName, taxon?.englishName].compactMap { $0 }
            guard names.contains(where: { $0.localizedStandardContains(query) }) else { return nil }
            return GroupMatch(rank: entry.rank, value: entry.value, taxon: taxon, group: entry.group, count: entry.count,
                              representativeID: entry.representativeID)
        }
        .sorted { $0.count > $1.count }
    }

    private func searchNode(for match: GroupMatch) -> BrowseNode {
        var base = node
        if base.group == nil { base.group = match.group }
        return base.child(rank: match.rank, value: match.value)
    }
}

/// A row for an animal group, class, order or family.
struct TaxonNodeRow: View {
    enum Icon {
        case group(AnimalGroup)
        case taxon(Int?, AnimalGroup)
    }

    let title: String
    let subtitle: String?
    let icon: Icon
    let count: Int
    let seenCount: Int?

    var body: some View {
        HStack(spacing: 12) {
            iconView
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .lineLimit(2)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 4) {
                    Text("\(count) species")
                        .foregroundStyle(.secondary)
                    if let seenCount, seenCount > 0 {
                        Text("·").foregroundStyle(.tertiary)
                        CompactLabel(Text("\(seenCount) seen"), systemImage: "checkmark.circle.fill", spacing: 3)
                            .foregroundStyle(.green)
                    }
                }
                .font(.caption)
                .monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let seenCount, count > 0, seenCount == count {
                Image(systemName: "checkmark.seal.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                    .accessibilityLabel("All seen")
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var iconView: some View {
        switch icon {
        case .group(let group):
            RoundedRectangle(cornerRadius: 12)
                .fill(group.color.gradient)
                .overlay {
                    Image(systemName: group.symbol)
                        .font(.title2)
                        .foregroundStyle(.white)
                }
        case .taxon(let id, let group):
            if let id {
                TaxonPhotoView(taxonID: id, group: group, style: .thumbnail)
            } else {
                RoundedRectangle(cornerRadius: 12)
                    .fill(group.color.gradient.opacity(0.25))
                    .overlay {
                        Image(systemName: group.symbol).foregroundStyle(group.color)
                    }
            }
        }
    }
}
