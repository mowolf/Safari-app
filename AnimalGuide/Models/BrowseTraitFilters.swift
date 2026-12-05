import Foundation

/// Browse filters show known matches. They combine with one another at every taxonomy level.
struct BrowseTraitFilters: Equatable {
    var habitat: HabitatFilter?
    var biome: Biome?
    var activity: Activity?
    var colour: AnimalColor?
    var pattern: AnimalPattern?
    var lifestyle: Lifestyle?
    var size: SizeClass?

    var isEmpty: Bool { self == BrowseTraitFilters() }

    func matches(_ animal: Animal, traits: AnimalTraits?) -> Bool {
        guard !isEmpty else { return true }
        guard let traits else { return false }
        if let habitat, !habitat.matches(traits) { return false }
        if let biome, !traits.biomes(minimumShare: HabitatFilter.biomeShare).contains(biome) { return false }
        if let activity, !traits.activity.contains(activity) { return false }
        if let colour, !traits.colors.contains(colour) { return false }
        if let pattern, !traits.patterns.contains(pattern) { return false }
        if let lifestyle, !traits.lifestyle.contains(lifestyle),
           !(lifestyle == .air && animal.group == .birds) { return false }
        if let size, traits.sizeClass(for: animal.group) != size { return false }
        return true
    }
}
