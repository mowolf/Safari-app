import SwiftUI

/// Menu entries that set or clear the catalog's location filter.
struct LocationFilterMenuItems: View {
    @Binding var isPickingOnMap: Bool
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        Button("Use Current Location", systemImage: "location.fill") {
            catalog.filterByCurrentLocation()
        }
        Button("Select Place", systemImage: "map") {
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

/// "Only Animals Living Here": a menu row to set the catalog's location filter (current
/// position or a point on the map), with the lookup's progress and errors.
struct LocationFilterRow: View {
    @Environment(\.kingdom) private var kingdom
    @Environment(RegionCatalog.self) private var catalog
    @State private var isPickingOnMap = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                LocationFilterMenuItems(isPickingOnMap: $isPickingOnMap)
            } label: {
                LabeledContent {
                    if catalog.isUpdatingLocation {
                        ProgressView()
                    } else {
                        Text(catalog.locationFilter?.title ?? String(localized: "Anywhere"))
                            .lineLimit(1)
                    }
                } label: {
                    Label(kingdom.key("Only Animals Living Here", "Only Plants Living Here"), systemImage: "mappin.and.ellipse")
                }
            }
            .foregroundStyle(.primary)
            if let error = catalog.locationError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .locationFilterMapSheet(isPresented: $isPickingOnMap)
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

/// Shown below the progress while the location filter is on, looking up, or failed.
struct LocationFilterBanner: View {
    @Environment(\.kingdom) private var kingdom
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        if let filter = catalog.locationFilter {
            HStack {
                CompactLabel(kingdom.string("Only animals living near \(filter.title)", "Only plants living near \(filter.title)"), systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                    .foregroundStyle(.tint)
                    .lineLimit(2)
                Spacer()
                Button("Show All") { catalog.clearLocationFilter() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        } else if catalog.isUpdatingLocation {
            HStack {
                Text(kingdom.key("Finding animals…", "Finding plants…"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                ProgressView()
            }
        } else if let error = catalog.locationError {
            HStack {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                Spacer()
                Button("OK") { catalog.clearLocationFilter() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        }
    }
}
