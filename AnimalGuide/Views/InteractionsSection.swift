import SwiftUI

/// What an animal eats and what eats it, which flowers it visits, what it lives on and what
/// lives on it (GloBI), as rows of partner photos. A partner opens its own page, also across
/// catalogs: a caterpillar's food plant opens on the plant side.
struct InteractionsSection: View {
    let animal: Animal
    let interactions: [TaxonInteraction]

    @Environment(\.catalogLibraries) private var libraries
    @Environment(RegionCatalog.self) private var catalog: RegionCatalog?
    @State private var partners: [Int: Animal] = [:]
    @State private var loadedFor: Int?

    /// Partners shown per relation.
    static let limit = 10

    private var rows: [(InteractionRelation, [(TaxonInteraction, Animal)])] {
        InteractionRelation.allCases.compactMap { relation in
            let items = interactions.filter { $0.relation == relation }
                .compactMap { item in partners[item.partnerID].map { (item, $0) } }
                .prefix(Self.limit)
            return items.isEmpty ? nil : (relation, Array(items))
        }
    }

    var body: some View {
        let rows = rows
        Group {
            if rows.isEmpty {
                Color.clear.frame(height: 0)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(rows, id: \.0) { relation, items in
                        VStack(alignment: .leading, spacing: 6) {
                            Label(relation.title(for: animal.group.kingdom), systemImage: relation.symbol)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            ScrollView(.horizontal) {
                                HStack(alignment: .top, spacing: 10) {
                                    ForEach(items, id: \.0.id) { item, partner in
                                        link(to: partner, kingdom: item.partnerKingdom)
                                    }
                                }
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                    Text("Food web from Global Biotic Interactions (GloBI): diet studies, museum records and iNaturalist observations.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.fill.quinary, in: .rect(cornerRadius: 16))
            }
        }
        .task(id: animal.id) {
            guard loadedFor != animal.id else { return }
            var loaded: [Int: Animal] = [:]
            var shown: [InteractionRelation: Int] = [:]
            for item in interactions where shown[item.relation, default: 0] < Self.limit {
                guard loaded[item.partnerID] == nil,
                      let partner = try? await libraries[item.partnerKingdom]?.animal(id: item.partnerID) else { continue }
                loaded[item.partnerID] = partner
                shown[item.relation, default: 0] += 1
            }
            partners = loaded
            loadedFor = animal.id
        }
    }

    private func link(to partner: Animal, kingdom: Kingdom) -> some View {
        NavigationLink {
            AnimalDetailView(animal: partner)
                .environment(libraries[kingdom])
                .environment(\.kingdom, kingdom)
                .environment(kingdom == animal.group.kingdom ? catalog : nil)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                TaxonPhotoView(taxonID: partner.id, group: partner.group)
                    .frame(width: 72, height: 72)
                Text(partner.displayName)
                    .font(.caption)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
            }
            .frame(width: 72, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
