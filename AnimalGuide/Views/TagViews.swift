import SwiftUI
import SwiftData

/// A tag's symbol and name in a coloured capsule.
struct TagChip: View {
    let tag: AnimalTag

    var body: some View {
        CompactLabel(tag.name, systemImage: tag.symbol)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tag.color.color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tag.color.color.opacity(0.15), in: .capsule)
    }
}

/// An SF Symbol, or an emoji (tags can use either as their icon).
struct SymbolImage: View {
    let name: String

    init(_ name: String) { self.name = name }

    /// SF Symbol names are plain ASCII; anything else is an emoji.
    static func isEmoji(_ name: String) -> Bool { !name.isEmpty && !name.allSatisfy(\.isASCII) }

    var body: some View {
        if Self.isEmoji(name) {
            Text(name)
        } else {
            Image(systemName: name)
        }
    }
}

/// The tag's symbol on a coloured rounded square, like a list icon in Reminders.
struct TagIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 36

    var body: some View {
        SymbolImage(symbol)
            .font(.system(size: size * (SymbolImage.isEmoji(symbol) ? 0.6 : 0.45), weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }
}

// MARK: - Animal page

/// The animal's tags on its page as chips (tap to change them; the toolbar adds new ones).
struct AnimalTagsRow: View {
    let animal: Animal

    @Query(sort: \AnimalTag.createdAt) private var tags: [AnimalTag]
    @State private var isPicking = false

    var body: some View {
        let mine = tags.filter { $0.contains(animal.id) }
        Group {
            if !mine.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(mine) { tag in
                        Button { isPicking = true } label: { TagChip(tag: tag) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .sheet(isPresented: $isPicking) {
            TagPickerView(animal: animal)
        }
    }
}

/// Toolbar / menu button that puts the animal on the wishlist or takes it off.
struct WishlistToggleButton: View {
    let animal: Animal

    @Environment(\.modelContext) private var modelContext
    @Query(filter: #Predicate<AnimalTag> { $0.isWishlist }, sort: \AnimalTag.createdAt)
    private var wishlists: [AnimalTag]

    private var isOnWishlist: Bool { wishlists.first?.contains(animal.id) ?? false }

    var body: some View {
        Button {
            withAnimation { modelContext.toggle(animal, in: wishlists.first ?? modelContext.wishlist()) }
        } label: {
            if isOnWishlist {
                Label("Remove from Wishlist", systemImage: "star.fill")
            } else {
                Label("Add to Wishlist", systemImage: "star")
            }
        }
        .sensoryFeedback(.selection, trigger: isOnWishlist)
    }
}

/// Checklist of all tags for one animal, with a button to create a new tag.
struct TagPickerView: View {
    @Environment(\.kingdom) private var kingdom
    let animal: Animal

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \AnimalTag.createdAt) private var tags: [AnimalTag]
    @State private var isCreating = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(sortedTags) { tag in
                        Button {
                            withAnimation { modelContext.toggle(animal, in: tag) }
                        } label: {
                            HStack(spacing: 12) {
                                TagIcon(symbol: tag.symbol, color: tag.color.color, size: 30)
                                Text(tag.name).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: tag.contains(animal.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(tag.contains(animal.id) ? AnyShapeStyle(tag.color.color)
                                                                              : AnyShapeStyle(.tertiary))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(tag.contains(animal.id) ? .isSelected : [])
                    }
                } footer: {
                    Text(kingdom.key("Tags group any animals, seen or not: plan a trip, collect favourites or keep a list for a friend.", "Tags group any plants, seen or not: plan a trip, collect favourites or keep a list for a friend."))
                }
                Section {
                    Button("New Tag", systemImage: "plus") { isCreating = true }
                }
            }
            .navigationTitle(animal.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $isCreating) {
                TagEditorView(tag: nil, addingAnimal: animal)
            }
            .onAppear { modelContext.wishlist() }
        }
        .presentationDetents([.medium, .large])
    }

    /// The wishlist first, then the other tags in the order they were made.
    private var sortedTags: [AnimalTag] {
        Array(tags.filter(\.isWishlist).prefix(1)) + tags.filter { !$0.isWishlist }
    }
}

/// Creates a tag, or renames and recolours an existing one.
struct TagEditorView: View {
    @Environment(\.kingdom) private var kingdom
    let tag: AnimalTag?
    /// Put into the new tag right away (when creating it from an animal page).
    var addingAnimal: Animal?
    var onDelete: @MainActor () -> Void = {}

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var color = TagColor.blue
    @State private var symbol = "tag.fill"
    @State private var isConfirmingDelete = false

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(spacing: 14) {
                        TagIcon(symbol: symbol, color: color.color, size: 72)
                        TextField("Tag Name", text: $name)
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.center)
                            .padding(10)
                            .background(.fill.tertiary, in: .rect(cornerRadius: 10))
                    }
                    .padding(.vertical, 8)
                }
                Section("Colour") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(TagColor.allCases) { option in
                            Button { color = option } label: {
                                Circle()
                                    .fill(option.color.gradient)
                                    .frame(width: 34, height: 34)
                                    .padding(3)
                                    .overlay(Circle().strokeBorder(color == option ? Color.primary.opacity(0.5) : .clear,
                                                                   lineWidth: 2.5))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(option.title))
                            .accessibilityAddTraits(color == option ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Symbol") {
                    HStack {
                        Label("Emoji", systemImage: "face.smiling")
                        Spacer()
                        EmojiField(emoji: Binding(
                            get: { SymbolImage.isEmoji(symbol) ? symbol : "" },
                            set: { if !$0.isEmpty { symbol = $0 } }
                        ))
                        .frame(width: 44, height: 44)
                        .background(SymbolImage.isEmoji(symbol) ? AnyShapeStyle(color.color) : AnyShapeStyle(.fill.tertiary),
                                    in: .circle)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(TagSymbol.all, id: \.self) { option in
                            Button { symbol = option } label: {
                                Image(systemName: option)
                                    .font(.title3)
                                    .foregroundStyle(symbol == option ? .white : .secondary)
                                    .frame(width: 40, height: 40)
                                    .background(symbol == option ? AnyShapeStyle(color.color) : AnyShapeStyle(.fill.tertiary),
                                                in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(symbol == option ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
                if let tag, !tag.isWishlist {
                    Section {
                        Button("Delete Tag", role: .destructive) { isConfirmingDelete = true }
                    }
                }
            }
            .navigationTitle(tag == nil ? Text("New Tag") : Text("Edit Tag"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(trimmedName.isEmpty)
                }
            }
            .alert("Delete this tag?", isPresented: $isConfirmingDelete) {
                Button("Delete", role: .destructive) {
                    if let tag {
                        modelContext.delete(tag)
                        try? modelContext.save()
                    }
                    dismiss()
                    onDelete()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(kingdom.key("The animals stay on your life list; only the tag is removed.", "The plants stay on your life list; only the tag is removed."))
            }
            .onAppear {
                guard let tag else { return }
                name = tag.name
                color = tag.color
                symbol = tag.symbol
            }
        }
    }

    private func save() {
        let target: AnimalTag
        if let tag {
            target = tag
            target.name = trimmedName
            target.color = color
            target.symbol = symbol
        } else {
            target = AnimalTag(name: trimmedName, symbol: symbol, color: color)
            modelContext.insert(target)
        }
        if let addingAnimal, !target.contains(addingAnimal.id) {
            modelContext.toggle(addingAnimal, in: target)
        }
        try? modelContext.save()
        dismiss()
    }
}

// MARK: - Life list

/// The tags at the top of the life list: one small icon each, and a + to make a new one.
struct TagsOverview: View {
    let tags: [AnimalTag]
    @State private var isCreating = false

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(tags) { tag in
                    NavigationLink(value: tag) {
                        TagIcon(symbol: tag.symbol, color: tag.color.color, size: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(tag.name))
                }
                Button { isCreating = true } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 40, height: 40)
                        .background(.fill.tertiary, in: .rect(cornerRadius: 11))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("New Tag"))
            }
            .padding(.horizontal)
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
        .sheet(isPresented: $isCreating) {
            TagEditorView(tag: nil)
        }
    }
}

/// A text field that opens the emoji keyboard and keeps only the last emoji typed.
struct EmojiField: UIViewRepresentable {
    @Binding var emoji: String

    final class Field: UITextField {
        override var textInputMode: UITextInputMode? {
            UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
        }
        override func caretRect(for position: UITextPosition) -> CGRect { .zero }
    }

    func makeUIView(context: Context) -> Field {
        let field = Field()
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 26)
        field.tintColor = .clear
        field.placeholder = "＋"
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.required, for: .horizontal)
        return field
    }

    func updateUIView(_ field: Field, context: Context) {
        if field.text != emoji { field.text = emoji }
    }

    func makeCoordinator() -> Coordinator { Coordinator(emoji: $emoji) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        let emoji: Binding<String>
        init(emoji: Binding<String>) { self.emoji = emoji }

        @objc func changed(_ field: UITextField) {
            let picked = (field.text ?? "").last { $0.unicodeScalars.contains { $0.properties.isEmojiPresentation }
                || $0.unicodeScalars.count > 1 && $0.unicodeScalars.first!.properties.isEmoji }
            let value = picked.map(String.init) ?? ""
            field.text = value
            emoji.wrappedValue = value
            if !value.isEmpty { field.resignFirstResponder() }
        }
    }
}

/// The animals of one tag.
struct TagDetailView: View {
    enum SortOrder: String, SortOption {
        case recent, name, taxonomy
        var id: String { rawValue }
        var title: String {
            switch self {
            case .recent: String(localized: "Recently Added")
            case .name: String(localized: "Name")
            case .taxonomy: String(localized: "Taxonomy")
            }
        }
    }

    let tag: AnimalTag

    @Environment(AnimalLibrary.self) private var library
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @Environment(SeenStore.self) private var seenStore
    @Environment(\.kingdom) private var kingdom
    @State private var isEditing = false
    @State private var searchText = ""
    @AppStorage("tagHideSeen") private var hideSeen = false
    @AppStorage("tagSortOrder") private var sortOrder = SortOrder.recent
    @State private var groupFilter: AnimalGroup?
    @State private var isShowingFilters = false
    @AppStorage(ListLayout.storageKey) private var layout = ListLayout.standard
    /// Animals seen when the list appeared (see `AnimalListView`).
    @State private var hiddenSeen: Set<Int>?
    @State private var taxonomyByID: [Int: AnimalTaxonomy] = [:]
    /// The members as catalog animals, for the seen button and swipe actions.
    @State private var animalsByID: [Int: Animal] = [:]
    @State private var traitsByID: [Int: AnimalTraits] = [:]
    @State private var traitFilters = BrowseTraitFilters()
    @State private var pendingUnmark: Animal?

    var body: some View {
        let seen = seenStore.ids
        let all = tag.sortedMemberships.filter { $0.group.kingdom == kingdom }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        let matching = query.isEmpty ? all : all.filter {
            $0.displayName.localizedStandardContains(query) || $0.scientificName.localizedStandardContains(query)
        }
        let unseen = hideSeen ? matching.filter { !(hiddenSeen ?? seen).contains($0.taxonID) } : matching
        let matchingTraits = traitFilters.isEmpty ? unseen
            : unseen.filter { traitFilters.matches(group: $0.group, traits: traitsByID[$0.taxonID]) }
        let groupCounts: [AnimalGroup: Int] = matchingTraits.reduce(into: [:]) { $0[$1.group, default: 0] += 1 }
        let filtered = groupFilter.map { group in matchingTraits.filter { $0.group == group } } ?? matchingTraits
        let visible = sortOrder != .recent
            ? filtered.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
            : filtered
        let isFiltering = hideSeen || groupFilter != nil || !traitFilters.isEmpty
        let taxonomySections = sortOrder == .taxonomy
            ? TaxonomySection.sections(visible) { taxonomyByID[$0.taxonID] ?? AnimalTaxonomy(group: $0.group) } : nil
        // Animal pages swipe through the list in the order shown.
        let sequence = AnimalSequence(taxonIDs: (taxonomySections?.flatMap(\.items) ?? visible).map(\.taxonID))
        List {
            if !all.isEmpty {
                Section {
                    RegionProgressView(seen: all.lazy.filter { seen.contains($0.taxonID) }.count,
                                       total: all.count, label: String(localized: "seen"))
                }
                if groupCounts.count > 1 || isFiltering {
                    Section {
                        VStack(spacing: 0) {
                            if groupCounts.count > 1 || groupFilter != nil {
                                GroupFilterBar(selection: $groupFilter, counts: groupCounts)
                            }
                            ActiveFiltersRow(filters: (hideSeen ? [ActiveFilter.hideSeen { hideSeen = false }] : [])
                                                + ActiveFilter.traits($traitFilters),
                                             alwaysShowsClearAll: groupFilter != nil, clearAll: clearFilters)
                                .padding(.bottom, 2)
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                }
            }
            if let taxonomySections {
                TaxonomyListSections(sections: taxonomySections) { members in
                    memberRows(members, seen: seen, sequence: sequence)
                }
            } else {
                Section { memberRows(visible, seen: seen, sequence: sequence) }
            }
        }
        .overlay {
            if all.isEmpty {
                ContentUnavailableView {
                    Label {
                        Text(kingdom.key("No Animals", "No Plants"))
                    } icon: {
                        SymbolImage(tag.symbol)
                    }
                } description: {
                    Text(kingdom.key("Add animals from their page with the Tags button, or with a long press on an animal in a list.", "Add plants from their page with the Tags button, or with a long press on a plant in a list."))
                }
            } else if visible.isEmpty && !query.isEmpty {
                ContentUnavailableView.search(text: query)
            } else if visible.isEmpty && hideSeen && unseen.isEmpty {
                ContentUnavailableView("All Seen", systemImage: "checkmark.seal.fill",
                                       description: Text(kingdom.key("You have seen every animal with this tag.", "You have seen every plant with this tag.")))
            } else if visible.isEmpty {
                ContentUnavailableView {
                    Label(kingdom.key("No Animals", "No Plants"), systemImage: kingdom == .plants ? "leaf" : "pawprint")
                } description: {
                    Text(kingdom.key("No animals match the current filters.", "No plants match the current filters."))
                } actions: {
                    Button("Clear All Filters", action: clearFilters)
                }
            }
        }
        .navigationTitle(tag.name)
        .searchable(text: $searchText, prompt: "Search \(tag.name)")
        .task(id: sortOrder == .taxonomy ? all.map(\.taxonID).sorted() : []) {
            guard sortOrder == .taxonomy else { return }
            let loaded = (try? await library.taxonomy(for: all.map(\.taxonID))) ?? [:]
            if !Task.isCancelled { taxonomyByID = loaded }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ListLayoutButton()
            }
            ToolbarItem(placement: .topBarTrailing) {
                SortMenu(selection: $sortOrder)
            }
            ToolbarItem(placement: .topBarTrailing) {
                FilterButton(isFiltering: isFiltering) { isShowingFilters = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit Tag", systemImage: "pencil") { isEditing = true }
            }
        }
        .task(id: all.map(\.taxonID)) {
            // Catalog animals and their characteristics, for the seen button and the filters.
            let ids = all.map(\.taxonID)
            var loaded: [Int: Animal] = [:]
            for id in ids {
                if let known = animalsByID[id] {
                    loaded[id] = known
                } else if let animal = try? await library.animal(id: id) {
                    loaded[id] = animal
                }
            }
            let traits = kingdom == .animals ? ((try? await library.traits(for: ids)) ?? [:]) : [:]
            guard !Task.isCancelled else { return }
            animalsByID = loaded
            traitsByID = traits
        }
        .unmarkSeenConfirmation($pendingUnmark)
        .onAppear { hiddenSeen = seenStore.ids }
        .onChange(of: hideSeen) { hiddenSeen = seenStore.ids }
        .sheet(isPresented: $isShowingFilters) {
            AnimalFilterSheet(groups: (counts: groupCounts, selection: $groupFilter),
                              traitFilters: $traitFilters,
                              hideSeen: $hideSeen,
                              resultCount: visible.count,
                              isFiltering: isFiltering,
                              clearAll: clearFilters)
        }
        .sheet(isPresented: $isEditing) {
            TagEditorView(tag: tag, onDelete: { dismiss() })
        }
    }

    private func memberRows(_ members: [TagMembership], seen: Set<Int>, sequence: AnimalSequence) -> some View {
        AdaptiveRows(items: members, usesGrid: layout == .cards, onDelete: { offsets in
            remove(offsets.map { members[$0] })
        }) { membership in
            let page = AnimalPage(sequence: sequence, taxonID: membership.taxonID)
            if let animal = animalsByID[membership.taxonID] {
                SeenReader(taxonID: animal.id) { isSeen in
                    AnimalCard(animal: animal, isSeen: isSeen)
                        .opensInStack(page)
                        .seenMenu(for: animal, isSeen: isSeen,
                                  toggle: { modelContext.toggleSeen(animal) { pendingUnmark = $0 } },
                                  remove: { remove([membership]) })
                }
            } else {
                storedCard(membership, seen: seen)
                    .opensInStack(page)
                    .contextMenu {
                        StopSoundMenuButton(taxonID: membership.taxonID)
                        Button("Remove", systemImage: "trash", role: .destructive) { remove([membership]) }
                    }
            }
        } row: { membership in
            let page = AnimalPage(sequence: sequence, taxonID: membership.taxonID)
            if let animal = animalsByID[membership.taxonID] {
                // Like the other animal lists: seen button, swipe and context menu actions.
                let toggle = { modelContext.toggleSeen(animal) { pendingUnmark = $0 } }
                SeenReader(taxonID: animal.id) { isSeen in
                    if layout == .cards {
                        AnimalCard(animal: animal, isSeen: isSeen)
                            .animalCardRow(value: page)
                            .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                    } else {
                        NavigationLink(value: page) {
                            AnimalRow(animal: animal, isSeen: isSeen, onToggleSeen: toggle)
                        }
                        .seenActions(for: animal, isSeen: isSeen, toggle: toggle)
                    }
                }
            } else if layout == .cards {
                storedCard(membership, seen: seen)
                    .animalCardRow(value: page)
            } else {
                NavigationLink(value: page) {
                    TagMemberRow(membership: membership, isSeen: seen.contains(membership.taxonID))
                }
            }
        }
    }

    /// A card from what the tag stores, until the catalog animal is loaded.
    private func storedCard(_ membership: TagMembership, seen: Set<Int>) -> some View {
        AnimalCard(taxonID: membership.taxonID, group: membership.group,
                   title: membership.displayName,
                   subtitle: membership.commonName != nil ? membership.scientificName : nil,
                   isSeen: seen.contains(membership.taxonID), stopsSoundOnLongPress: true) {
            EmptyView()
        }
    }

    private func remove(_ members: [TagMembership]) {
        withAnimation {
            for membership in members { modelContext.delete(membership) }
            try? modelContext.save()
        }
    }

    private func clearFilters() {
        withAnimation {
            hideSeen = false
            groupFilter = nil
            traitFilters = BrowseTraitFilters()
        }
    }
}

private struct TagMemberRow: View {
    let membership: TagMembership
    let isSeen: Bool

    var body: some View {
        HStack(spacing: 12) {
            TaxonPhotoView(taxonID: membership.taxonID, group: membership.group, style: .thumbnail)
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(membership.displayName)
                    .font(.headline)
                    .lineLimit(2)
                if membership.commonName != nil {
                    Text(membership.scientificName)
                        .font(.subheadline)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isSeen {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.green)
                    .accessibilityLabel(Text("Seen"))
            }
        }
        .padding(.vertical, 2)
    }
}
