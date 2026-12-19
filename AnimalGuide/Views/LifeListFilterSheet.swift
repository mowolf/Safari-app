import SwiftUI
import SwiftData

struct LifeListFilterSheet: View {
    @Environment(\.kingdom) private var kingdom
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
            Form {
                locationSection
                groupSection
                if catalog != nil {
                    taxonomySection
                    if kingdom == .animals { // plants have no features yet
                        TraitFilterSections(selection: $filters.traits, group: filters.group)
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
                            Text(kingdom.key("Show \(matches) Animals", "Show \(matches) Plants"))
                                .font(.headline)
                                .contentTransition(.numericText())
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 34)
                }
                .buttonStyle(.glassProminent)
                .frame(maxWidth: 520)
                .disabled(isMatchingPin)
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
        }
        .task(id: isLocating) {
            if isLocating { await useCurrentLocation() }
        }
        #if SCREENSHOTS
        .presentationDetents([.large])
        #else
        .presentationDetents([.medium, .large])
        #endif
        .presentationDragIndicator(.visible)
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
                FinderLocationCard(point: point, title: point.formatted) {
                    filters.location.point = nil
                }
            }
            Button("Use Current Location", systemImage: "location.fill") {
                isLocating = true
            }
            .disabled(isLocating)
            NavigationLink {
                MapLocationPicker(point: $filters.location.point)
            } label: {
                Label(filters.location.point == nil ? LocalizedStringKey("Select Place") : "Change Place",
                      systemImage: "map")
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
                Text(kingdom.key("Could Not Load Animals", "Could Not Load Plants"))
            } else {
                Text(kingdom.key("Location filters use the same animal ranges as Identify.", "Location filters use the plants' range maps."))
            }
        }
    }

    /// Chips with counts, like the other lists' filter sheet (`AnimalFilterSheet`).
    private var groupSection: some View {
        var others = filters
        others.selectGroup(nil)
        let counts: [AnimalGroup: Int] = items.reduce(into: [:]) { counts, item in
            guard others.matches(item, catalog: catalog, pinnedRange: pinnedRange) else { return }
            counts[catalog?.taxonomy(for: item.record).group ?? item.record.group, default: 0] += 1
        }
        let available = AnimalGroup.allCases.filter { counts[$0, default: 0] > 0 || filters.group == $0 }
        return Section(kingdom.key("Animal Group", "Plant Group")) {
            FlowLayout(spacing: 8) {
                ForEach(available) { group in
                    let isSelected = filters.group == group
                    FilterChip(title: group.title, symbol: group.symbol, count: counts[group, default: 0],
                               color: group.color, isSelected: isSelected) {
                        withAnimation(.snappy) { filters.selectGroup(isSelected ? nil : group) }
                    }
                }
            }
            .padding(.vertical, 4)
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
        var others = filters
        others.tagID = nil
        let counts: [PersistentIdentifier: Int] = items.reduce(into: [:]) { counts, item in
            guard others.matches(item, catalog: catalog, pinnedRange: pinnedRange) else { return }
            for id in item.tagIDs { counts[id, default: 0] += 1 }
        }
        return Section("Tag") {
            FlowLayout(spacing: 8) {
                ForEach(tags) { tag in
                    let isSelected = filters.tagID == tag.persistentModelID
                    FilterChip(title: tag.name, symbol: tag.symbol, count: counts[tag.persistentModelID, default: 0],
                               color: tag.color.color, isSelected: isSelected) {
                        withAnimation(.snappy) { filters.tagID = isSelected ? nil : tag.persistentModelID }
                    }
                }
            }
            .padding(.vertical, 4)
        }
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
