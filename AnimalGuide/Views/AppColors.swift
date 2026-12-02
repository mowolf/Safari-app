import SwiftUI

// What each colour means, so it means the same everywhere:
// - Accent (iOS blue, set in the asset catalog): links, buttons, selections and the
//   filters you set yourself (location, filter button).
// - Green: seen, your life list and its progress.
// - Purple: endemic, lives only in this region.
// - Teal: habitat.
// - Yellow: wishlist.
// - Red: only errors and destructive actions (and map pins, as in Maps).
// Animal groups and tags keep their own colours.
extension Color {
    static let seen = Color.green
    static let endemic = Color.purple
    static let habitat = Color.teal
    static let wishlist = Color.yellow
}
