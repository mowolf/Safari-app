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

/// Shown below the progress while the location filter is on, looking up, or failed.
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

/// Endemic and location filters, for the region overview's filter button and the species list's menu.
struct RegionFilterMenuItems: View {
    @Binding var isPickingLocation: Bool
    @Environment(RegionCatalog.self) private var catalog

    var body: some View {
        Toggle(isOn: Bindable(catalog).endemicOnly) {
            Label("Endemic to \(catalog.displayName)", systemImage: "star")
            Text(catalog.endemicCount == 0
                 ? String(localized: "No animals live only here")
                 : String(localized: "\(catalog.endemicCount) animals live nowhere else"))
        }
        .disabled(catalog.endemicCount == 0 && !catalog.endemicOnly)
        Menu {
            LocationFilterMenuItems(isPickingOnMap: $isPickingLocation)
        } label: {
            Label("Only Animals Living Here", systemImage: "mappin.and.ellipse")
            if let filter = catalog.locationFilter {
                Text(filter.title)
            }
        }
    }
}

/// Glass toolbar button with the region filters; filled while one is on.
struct RegionFilterMenu: View {
    @Binding var isPickingLocation: Bool
    var changeRegion: (() -> Void)?
    @Environment(RegionCatalog.self) private var catalog
    @Environment(OfflineDownloader.self) private var downloader
    @State private var isShowingOfflinePack = false

    private var isFiltering: Bool { catalog.endemicOnly || catalog.locationFilter != nil }

    var body: some View {
        Menu {
            if let changeRegion {
                Button("Change Region", systemImage: "globe.europe.africa", action: changeRegion)
                Divider()
            }
            RegionFilterMenuItems(isPickingLocation: $isPickingLocation)
            Divider()
            Button { isShowingOfflinePack = true } label: {
                Label("Download for Offline Use", systemImage: "arrow.down.circle")
                if downloader.isRunning {
                    Text("\(downloader.fraction.formatted(.percent.precision(.fractionLength(0)))) downloaded")
                }
            }
            .disabled(catalog.animals.isEmpty)
        } label: {
            Label("Filter", systemImage: isFiltering ? "line.3.horizontal.decrease.circle.fill"
                                                     : "line.3.horizontal.decrease")
        }
        .tint(isFiltering ? .orange : nil)
        .sheet(isPresented: $isShowingOfflinePack) {
            OfflinePackView()
        }
    }
}
