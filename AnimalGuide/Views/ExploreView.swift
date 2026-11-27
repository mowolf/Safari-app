import SwiftUI

/// The selected region's animals, with a button to switch region.
struct ExploreView: View {
    @Environment(AnimalLibrary.self) private var library
    @AppStorage("selectedRegionID") private var selectedRegionID = ""
    @State private var isPickingRegion = false

    private var region: Region? { library.regionsByID[selectedRegionID] }

    var body: some View {
        NavigationStack {
            Group {
                if let region {
                    RegionAnimalsView(region: region)
                        .id(region.id)
                } else {
                    ContentUnavailableView {
                        Label("Where are you exploring?", systemImage: "map")
                    } description: {
                        Text("Choose a country or region to see the animals that live there.")
                    } actions: {
                        Button("Choose Region") { isPickingRegion = true }
                            .buttonStyle(.glassProminent)
                    }
                    .navigationTitle("Animal Guide")
                }
            }
            .navigationDestination(for: Animal.self) { animal in
                AnimalDetailView(animal: animal)
            }
            .toolbar {
                if region != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Change Region", systemImage: "globe.europe.africa") {
                            isPickingRegion = true
                        }
                    }
                }
            }
            .sheet(isPresented: $isPickingRegion) {
                RegionPickerView(selection: $selectedRegionID)
            }
        }
    }
}
