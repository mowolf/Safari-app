import Observation
import SwiftUI

/// Opens an animal in the Life List tab from elsewhere, e.g. right after a sighting was
/// added from photo identification: the sheets close and its page shows the new sighting.
@MainActor
@Observable
final class LifeListNavigator {
    struct Request: Equatable {
        let taxonID: Int
        /// The life list of this side (animals, or plants and fungi) opens it.
        let kingdom: Kingdom
    }

    /// The animal to open next time the life list of its side appears or is shown.
    var pending: Request?
}

extension EnvironmentValues {
    /// Switches to the Life List tab (and the animal's catalog) and opens the animal there.
    @Entry var showInLifeList: (@MainActor (Animal) -> Void)?
}
