import SwiftUI

/// Menu entries that set or clear the catalog's location filter.
struct LocationFilterMenuItems: View {
    @Binding var isPickingOnMap: Bool
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        Button("Use Current Location", systemImage: "location.fill") {
            catalog.filterByCurrentLocation()
        }
        Button("Choose on Map", systemImage: "map") {
            isPickingOnMap = true
        }
        if catalog.locationFilter != nil || catalog.isUpdatingLocation {
            Divider()
            Button("Remove Location Filter", systemImage: "xmark.circle", role: .destructive) {
                catalog.clearLocationFilter()
            }
        }
    }
}

extension View {
    /// Presents the map to choose the point for the location filter.
    func locationFilterMapSheet(isPresented: Binding<Bool>) -> some View {
        modifier(LocationFilterMapSheet(isPresented: isPresented))
    }
}

private struct LocationFilterMapSheet: ViewModifier {
    @Binding var isPresented: Bool
    @Environment(RegionCatalog.self) private var catalog

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            NavigationStack {
                MapLocationPicker(point: Binding(
                    get: { catalog.locationFilter?.point },
                    set: { if let point = $0 { catalog.filter(at: point) } }
                ))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close", systemImage: "xmark") { isPresented = false }
                    }
                }
            }
        }
    }
}

/// Row on the region overview, next to the endemic toggle.
struct LocationFilterRow: View {
    @Environment(RegionCatalog.self) private var catalog
    @State private var isPickingOnMap = false

    var body: some View {
        Menu {
            LocationFilterMenuItems(isPickingOnMap: $isPickingOnMap)
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .foregroundStyle(.primary)
                    subtitle
                        .font(.caption)
                        .foregroundStyle(catalog.locationError == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .trailing) {
                    if catalog.isUpdatingLocation {
                        ProgressView()
                    } else if catalog.locationFilter != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                }
            } icon: {
                Image(systemName: "mappin.and.ellipse").foregroundStyle(.red)
            }
        }
        // A menu label takes the accent tint; keep the row's text like the toggle above.
        .tint(.primary)
        .locationFilterMapSheet(isPresented: $isPickingOnMap)
    }

    private var title: String {
        if let filter = catalog.locationFilter {
            String(localized: "Only animals living near \(filter.title)")
        } else {
            String(localized: "Only Animals Living Here")
        }
    }

    @ViewBuilder
    private var subtitle: some View {
        if let error = catalog.locationError {
            Text(error)
        } else if catalog.isUpdatingLocation {
            Text("Finding animals…")
        } else if catalog.locationFilter != nil {
            let count = catalog.animals(in: .root).count
            Text(count == 0 ? String(localized: "No animals here")
                            : String(localized: "\(count) animals live here"))
        } else {
            Text("Use your location or pick a spot on the map")
        }
    }
}

/// Shown on deeper levels while the location filter is on.
struct LocationFilterBanner: View {
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        if let filter = catalog.locationFilter {
            HStack {
                CompactLabel(String(localized: "Only animals living near \(filter.title)"), systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .lineLimit(2)
                Spacer()
                Button("Show All") { catalog.clearLocationFilter() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        } else if catalog.isUpdatingLocation {
            HStack {
                Text("Finding animals…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                ProgressView()
            }
        }
    }
}
