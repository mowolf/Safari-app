import Foundation

/// The list filters: the same choices as the finder, but they show known matches only
/// (an animal without data for a filter is hidden). Several choices of one kind match
/// any of them; different kinds combine.
struct BrowseTraitFilters: Equatable {
    var size: SizeClass?
    var colors: Set<AnimalColor> = []
    var patterns: Set<AnimalPattern> = []
    var landscapes: Set<Landscape> = []
    var lifestyles: Set<Lifestyle> = []
    var activities: Set<Activity> = []

    var isEmpty: Bool { self == BrowseTraitFilters() }

    func matches(group: AnimalGroup, traits: AnimalTraits?) -> Bool {
        guard !isEmpty else { return true }
        guard let traits else { return false }
        if let size, traits.sizeClass(for: group) != size { return false }
        if !colors.isEmpty, colors.isDisjoint(with: traits.colors) { return false }
        if !patterns.isEmpty, patterns.isDisjoint(with: traits.patterns) { return false }
        if !landscapes.isEmpty, landscapes.isDisjoint(with: Landscape.landscapes(of: traits)) { return false }
        if !lifestyles.isEmpty,
           lifestyles.isDisjoint(with: Lifestyle.filterValues(of: traits, group: group)) { return false }
        if !activities.isEmpty, activities.isDisjoint(with: traits.activity) { return false }
        return true
    }
}
