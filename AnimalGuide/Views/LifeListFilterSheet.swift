import SwiftUI
import SwiftData

struct LifeListFilterSheet: View {
    @Binding var filters: LifeListFilters
    @Binding var catalog: LifeListFilterCatalog?
    @Binding var pinnedRange: LifeListRangeResult?
    let items: [LifeListFilterItem]
    let tags: [AnimalTag]

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var isLocating = false
    @State private var locationError: String?

    var body: some View {
        let matches = count(filters)
        let isMatchingPin = filters.location.point != nil && pinnedRange?.point != filters.location.point
        NavigationStack {
            List {
                locationSection
                groupSection
                if catalog != nil {
                    taxonomySection
                    TraitFilterTiles(selection: $filters.traits) { traits in
                        var candidate = filters
                        candidate.traits = traits
                        return count(candidate)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                if !tags.isEmpty { tagSection }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        filters = LifeListFilters()
                        locationError = nil
                    }
                    .disabled(filters.isEmpty || isLocating)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Group {
                        if isMatchingPin {
                            ProgressView()
                        } else {
                            Text("Show \(matches) Animals")
                                .font(.headline)
                                .contentTransition(.numericText())
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .disabled(isMatchingPin)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        }
        .task(id: isLocating) {
            if isLocating { await useCurrentLocation() }
        }
    }

    private var locationSection: some View {
        let stored = Set(items.flatMap { catalog?.countriesByID[$0.record.taxonID] ?? [] })
        let countries = stored.union(filters.location.country.map { [$0] } ?? []).sorted {
            countryName($0).localizedStandardCompare(countryName($1)) == .orderedAscending
        }
        return Section {
            Picker(selection: $filters.location.country) {
                Text("Any").tag(nil as String?)
                ForEach(countries, id: \.self) { code in
                    Text(countryName(code)).tag(Optional(code))
                }
            } label: {
                Label("Country", systemImage: "flag")
            }
            if let point = filters.location.point {
                LabeledContent("Coordinates", value: point.formatted)
                Button("Remove Pin", systemImage: "mappin.slash") { filters.location.point = nil }
            }
            Button("Use Current Location", systemImage: "location.fill") {
                isLocating = true
            }
            .disabled(isLocating)
            NavigationLink {
                MapLocationPicker(point: $filters.location.point)
            } label: {
                Label("Choose on Map", systemImage: "map")
            }
            .disabled(isLocating)
            if isLocating { ProgressView() }
        } header: {
            Text("Location")
        } footer: {
            if let locationError {
                Text(locationError)
            } else if filters.location.point != nil, pinnedRange?.point == filters.location.point,
                      pinnedRange?.taxonIDs == nil {
                Text("Could Not Load Animals")
            } else {
                Text("Location filters use the same animal ranges as Identify.")
            }
        }
    }

    private var groupSection: some View {
        let groups = Set(items.map { $0.record.group })
        return Section("Animal Group") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(AnimalGroup.allCases.filter { groups.contains($0) || filters.group == $0 }) { group in
                    let isSelected = filters.group == group
                    let candidate = changingGroup(to: group)
                    FinderTile(title: group.title, symbol: group.symbol, tint: group.color, style: .large,
                               isSelected: isSelected, effect: effect(count(candidate), selected: isSelected)) {
                        filters = isSelected ? changingGroup(to: nil) : candidate
                    }
                }
            }
            .filterTileRow()
        }
    }

    private var taxonomySection: some View {
        let taxonomy = items.map { catalog?.taxonomy(for: $0.record) ?? AnimalTaxonomy(group: $0.record.group) }
        let inGroup = taxonomy.filter { filters.group == nil || $0.group == filters.group }
        let inClass = inGroup.filter { filters.className == nil || $0.className == filters.className }
        let inOrder = inClass.filter { filters.order == nil || $0.order == filters.order }
        return Section("Taxonomy") {
            rankPicker("Class", rank: .className, options: inGroup.map(\.className),
                       selection: Binding(get: { filters.className }, set: { filters.selectClass($0) }))
            rankPicker("Order", rank: .order, options: inClass.map(\.order),
                       selection: Binding(get: { filters.order }, set: { filters.selectOrder($0) }))
            rankPicker("Family", rank: .family, options: inOrder.map(\.family), selection: $filters.family)
        }
    }

    private func rankPicker(_ label: LocalizedStringKey, rank: TaxonRank, options: [String?],
                            selection: Binding<String?>) -> some View {
        let values = Set(options.compactMap { $0 }).union(selection.wrappedValue.map { [$0] } ?? []).sorted {
            let left = library.higherTaxon(rank, $0)?.displayName ?? $0
            let right = library.higherTaxon(rank, $1)?.displayName ?? $1
            return left.localizedStandardCompare(right) == .orderedAscending
        }
        return Picker(label, selection: selection) {
            Text("Any").tag(nil as String?)
            ForEach(values, id: \.self) { name in
                Text(library.higherTaxon(rank, name)?.displayName ?? name).tag(Optional(name))
            }
        }
        .disabled(values.isEmpty)
    }

    private var tagSection: some View {
        Section("Tag") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 138), spacing: 10)], spacing: 10) {
                ForEach(tags) { tag in
                    let selected = filters.tagID == tag.persistentModelID
                    let candidate = changingTag(to: tag.persistentModelID)
                    FinderTile(title: tag.name, symbol: tag.symbol, tint: tag.color.color,
                               isSelected: selected, effect: effect(count(candidate), selected: selected)) {
                        filters.tagID = selected ? nil : tag.persistentModelID
                    }
                }
            }
            .filterTileRow()
        }
    }

    private func effect(_ count: Int, selected: Bool) -> FinderPreview.Effect? {
        selected ? nil : FinderPreview.Effect(confirmed: count, isUseless: false)
    }

    private func changingGroup(to group: AnimalGroup?) -> LifeListFilters {
        var candidate = filters
        candidate.selectGroup(group)
        return candidate
    }

    private func changingTag(to id: PersistentIdentifier) -> LifeListFilters {
        var candidate = filters
        candidate.tagID = id
        return candidate
    }

    private func count(_ candidate: LifeListFilters) -> Int {
        items.lazy.filter {
            candidate.matches($0, catalog: catalog, pinnedRange: pinnedRange)
        }.count
    }

    private func countryName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    private func useCurrentLocation() async {
        locationError = nil
        defer { isLocating = false }
        do {
            let point = try await LocationLookup.currentPosition()
            try Task.checkCancellation()
            filters.location.point = point
        } catch {
            if !Task.isCancelled { locationError = error.localizedDescription }
        }
    }
}
