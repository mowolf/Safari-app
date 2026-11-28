import SwiftUI

struct AboutView: View {
    @Environment(AnimalLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Catalog") {
                    LabeledContent("Animals", value: library.info["taxa"] ?? "–")
                    LabeledContent("Regions", value: library.info["regions"] ?? "–")
                    LabeledContent("Range map version", value: library.info["geomodel_version"] ?? "–")
                    if let built = library.info["built_at"] {
                        LabeledContent("Built", value: built)
                    }
                }

                Section {
                    Link("iNaturalist Taxonomy", destination: URL(string: "https://www.inaturalist.org/taxa/inaturalist-taxonomy.dwca.zip")!)
                    Link("iNaturalist Open Range Maps", destination: URL(string: "https://www.inaturalist.org/pages/range_maps")!)
                    Link("Natural Earth country borders", destination: URL(string: "https://www.naturalearthdata.com")!)
                } header: {
                    Text("Data Sources")
                } footer: {
                    Text("Animal names and taxonomy come from the iNaturalist taxonomy export. Which animals live in a region is derived from the iNaturalist Open Range Maps (CC BY 4.0), intersected with Natural Earth country borders. Small spill-overs of a range across a border are ignored. Range maps are model estimates, so lists may include vagrants or miss rare species. Photos are loaded from iNaturalist and belong to their credited authors.")
                }
            }
            .navigationTitle("About Animal Guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
