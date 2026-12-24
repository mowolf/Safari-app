import PhotosUI
import SwiftUI

extension EnvironmentValues {
    /// Switches to the Life List tab.
    @Entry var showLifeList: (@MainActor () -> Void)?
    /// Counts taps on the tab that is already shown: back to its start, then to the top.
    @Entry var tabReselections = 0
}

struct RootView: View {
    enum TabID: Hashable { case explore, lifeList }

    /// The animal catalog, opened at launch.
    @Environment(AnimalLibrary.self) private var animalLibrary
    /// Plants and fungi, opened the first time the switch is set to them.
    @State private var plantLibrary = AnimalLibrary(kingdom: .plants)
    @AppStorage(Kingdom.storageKey) private var kingdom = Kingdom.animals
    #if SCREENSHOTS
    @Environment(\.modelContext) private var modelContext
    #endif
    @State private var selectedTab = TabID.explore
    @State private var pendingAnimalLink: AnimalLink?
    @State private var presentedAnimalLink: AnimalLink?
    /// Comma-separated ids of the regions chosen in Explore.
    @AppStorage("selectedRegionIDs") private var selectedRegionIDs = Region.worldID
    /// Animals (or plants) of the selected regions, shared by both tabs (animal pages in the
    /// life list link to related animals and similar ones in the selected regions too).
    /// One per kingdom, so switching back is instant.
    @State private var catalogs: [Kingdom: RegionCatalog] = [:]
    @State private var seenStore = SeenStore()
    @State private var lifeListNavigator = LifeListNavigator()
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var identifyTool: IdentifyTool?
    @State private var isPickingIdentifyPhoto = false
    @State private var isAddingSighting = false
    @Environment(\.scenePhase) private var scenePhase
    /// A photo opened from another app's share sheet, waiting to be identified.
    @State private var pendingPhoto: SharedPhoto?
    @State private var tabBarVisibility = TabBarVisibility()
    @State private var reselections: [TabID: Int] = [:]
    /// The device's bottom safe area (home indicator), to set the bar as low as it is wide.
    @State private var bottomSafeArea: CGFloat = 0

    /// Plants have no features to filter by yet.
    private var featureFilter: (@MainActor () -> Void)? {
        guard kingdom == .animals else { return nil }
        return { chooseIdentifyFeatures() }
    }

    private func chooseIdentifyFeatures() {
        if catalog == nil { selectedTab = .explore } else { identifyTool = .features }
    }

    private var library: AnimalLibrary { kingdom == .plants ? plantLibrary : animalLibrary }
    private var catalog: RegionCatalog? { catalogs[kingdom] }

    var body: some View {
        Group {
            switch library.state {
            case .loading:
                ProgressView(kingdom.key("Loading animals…", "Loading plants…"))
            case .failed(let message):
                ContentUnavailableView {
                    Label(kingdom.key("Animal Data Unavailable", "Plant Data Unavailable"),
                          systemImage: "externaldrive.badge.xmark")
                } description: {
                    Text(message)
                } actions: {
                    if kingdom == .plants {
                        Button("Show Animals") { kingdom = .animals }
                            .buttonStyle(.glassProminent)
                    }
                }
            case .ready:
                TabView(selection: $selectedTab) {
                    Tab("Explore", systemImage: "binoculars", value: TabID.explore) {
                        ExploreView()
                            .environment(\.showLifeList, { selectedTab = .lifeList })
                            .id(kingdom) // fresh navigation per catalog
                            .environment(\.tabReselections, reselections[.explore, default: 0])
                            .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
                    }
                    Tab("Life List", systemImage: "checklist", value: TabID.lifeList) {
                        LifeListView()
                            .id(kingdom)
                            .environment(\.tabReselections, reselections[.lifeList, default: 0])
                            .toolbar(sizeClass == .compact ? .hidden : .automatic, for: .tabBar)
                    }
                }
                // A sidebar on iPad and Mac (switchable to tabs), the tab bar on iPhone.
                .tabViewStyle(.sidebarAdaptable)
                // iPhone: our own glass bar (tabs on the left, Identify and Add on the right)
                // instead of the system tab bar. iPad keeps its sidebar and gets the two buttons.
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !tabBarVisibility.isHidden {
                        AppBottomBar(selection: $selectedTab, showsTabs: sizeClass == .compact,
                                     filter: featureFilter,
                                     identify: { isPickingIdentifyPhoto = true },
                                     add: { isAddingSighting = true },
                                     reselect: { reselections[$0, default: 0] += 1 })
                            // As far from the bottom edge as from the sides (the system tab bar
                            // sits over the home indicator too).
                            .offset(y: max(0, bottomSafeArea - AppBottomBar.margin))
                            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomSafeArea = $0 }
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy, value: tabBarVisibility.isHidden)
                .environment(tabBarVisibility)
                .modifier(IdentifyToolSheets(tool: $identifyTool, isPickingPhoto: $isPickingIdentifyPhoto,
                                             catalog: catalog))
                .sheet(isPresented: $isAddingSighting) {
                    SightingEditorView()
                }
                .sheet(item: $presentedAnimalLink, onDismiss: openPendingAnimal) { link in
                    LinkedAnimalView(link: link)
                }
                .task(id: pendingAnimalLink) { openPendingAnimal() }
                .task(id: PendingPhotoKey(photo: pendingPhoto?.id, isAddingSighting: isAddingSighting)) {
                    await openPendingPhoto()
                }
                .focusedSceneValue(\.appActions, AppActions(
                    explore: { selectedTab = .explore },
                    lifeList: { selectedTab = .lifeList },
                    addSighting: { isAddingSighting = true },
                    identifyPhoto: { isPickingIdentifyPhoto = true },
                    filterByFeatures: featureFilter))
                // A photo dragged here from Photos, Files or Finder.
                .dropDestination(for: DroppedPhoto.self) { photos, _ in
                    guard let dropped = photos.first else { return false }
                    pendingPhoto = dropped.photo
                    return true
                }
                .environment(catalog)
                .providesSeenStore(seenStore)
                .task(id: CatalogKey(regions: selectedRegionIDs, kingdom: kingdom)) { await updateCatalog() }
                .updatesWidgetSnapshot()
                .maintainsTags()
                .showsOnboardingOnFirstLaunch()
                #if SCREENSHOTS
                .task {
                    await ScreenshotMode.seed(modelContext, library: library)
                    selectedTab = switch ScreenshotMode.tab {
                    case "lifeList": .lifeList
                    default: .explore
                    }
                    if ScreenshotMode.finder != nil && catalog != nil { identifyTool = .features }
                }
                #endif
            }
        }
        .onOpenURL { url in
            if url.isFileURL {
                Task { pendingPhoto = await Task.detached { SharedPhoto(url: url) }.value }
            } else if url == SharedPhotoInbox.openURL {
                takeSharedPhoto()
            } else if let link = AnimalLink(url: url), link != presentedAnimalLink { pendingAnimalLink = link }
        }
        // Also without the link, in case the share extension could not open the app.
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active { takeSharedPhoto() }
        }
        .environment(library)
        .environment(\.kingdom, kingdom)
        .environment(\.catalogLibraries, [.animals: animalLibrary, .plants: plantLibrary])
        .environment(lifeListNavigator)
        .environment(\.showInLifeList, { animal in
            kingdom = animal.group.kingdom
            selectedTab = .lifeList
            lifeListNavigator.pending = .init(taxonID: animal.id, kingdom: animal.group.kingdom)
        })
        .task(id: kingdom) { await library.load() }
        .task {
            guard PhotoIdentificationSelfTest.isRequested else { return }
            await PhotoIdentificationSelfTest.run(libraries: [animalLibrary, plantLibrary])
        }
    }

    private struct CatalogKey: Equatable {
        let regions: String
        let kingdom: Kingdom
    }

    private struct PendingPhotoKey: Equatable {
        let photo: UUID?
        let isAddingSighting: Bool
    }

    /// Takes the photo the share extension left, if there is one.
    private func takeSharedPhoto() {
        if let photo = SharedPhotoInbox.waiting().flatMap(SharedPhoto.init(url:)) { pendingPhoto = photo }
    }

    /// Opens a shared photo in photo identification. Other cards make way for it, except a
    /// sighting being written: then the photo opens once that is closed.
    private func openPendingPhoto() async {
        guard let photo = pendingPhoto, !isAddingSighting else { return }
        isPickingIdentifyPhoto = false
        presentedAnimalLink = nil
        identifyTool = nil
        // A card can only open once the last one has gone.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        pendingPhoto = nil
        identifyTool = .photo(.shared(photo))
    }

    private func openPendingAnimal() {
        guard let pendingAnimalLink, presentedAnimalLink == nil else { return }
        presentedAnimalLink = pendingAnimalLink
        self.pendingAnimalLink = nil
    }

    /// A fresh catalog when the selection changes (and only then: filters and loaded
    /// traits survive switching tabs).
    private func updateCatalog() async {
        let library = library
        guard case .ready = library.state else { return }
        let kingdom = library.kingdom
        let regions = library.withoutNested(
            selectedRegionIDs.split(separator: ",").compactMap { library.regionsByID[String($0)] })
        guard regions.map(\.id) != catalogs[kingdom]?.regions.map(\.id) else { return }
        guard !regions.isEmpty else {
            catalogs[kingdom] = nil
            return
        }
        let new = RegionCatalog(regions: regions)
        catalogs[kingdom] = new
        await new.load(using: library)
    }
}

private struct LinkedAnimalView: View {
    let link: AnimalLink
    @Environment(\.dismiss) private var dismiss
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            AnimalLoaderView(taxonID: link.taxonID)
                .regionDestinations()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .providesCardGrid(path: $path)
    }
}

/// The animal finder as its own tab, for the regions selected in Explore.
/// A tool of the Identify tab, opened as a card.
enum IdentifyTool: Identifiable {
    case photo(PickedPhoto), features
    var id: String {
        switch self {
        case .photo(let photo): "photo-\(photo.id)"
        case .features: "features"
        }
    }
}

/// Which screens hide the bottom bar (animal pages, finder results): each registers while shown.
@Observable final class TabBarVisibility {
    var hiders: Set<UUID> = []
    var isHidden: Bool { !hiders.isEmpty }
}

private struct HidesTabBar: ViewModifier {
    let isActive: Bool
    @Environment(TabBarVisibility.self) private var visibility: TabBarVisibility?
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .toolbar(isActive ? .hidden : .automatic, for: .tabBar)
            .onAppear { if isActive { visibility?.hiders.insert(id) } }
            .onDisappear { visibility?.hiders.remove(id) }
    }
}

extension View {
    /// Hides the tab bar (and the app's own bottom bar) while this screen is shown.
    func hidesTabBar(_ isActive: Bool = true) -> some View {
        modifier(HidesTabBar(isActive: isActive))
    }
}

/// The bottom bar on iPhone: Explore and Life List (icons) on the left; filter by features,
/// identify a photo and add to the list on the right, all Liquid Glass. On iPad only the
/// buttons (the sidebar has the tabs).
private struct AppBottomBar: View {
    @Binding var selection: RootView.TabID
    let showsTabs: Bool
    let filter: (() -> Void)?
    let identify: () -> Void
    let add: () -> Void
    let reselect: (RootView.TabID) -> Void

    static let height: CGFloat = 58
    static let margin: CGFloat = 20

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                if showsTabs {
                    HStack(spacing: 0) {
                        tab(.explore, title: "Explore", symbol: "binoculars")
                        tab(.lifeList, title: "Life List", symbol: "checklist")
                    }
                    .padding(4)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
                Spacer(minLength: 0)
                // One glass capsule for the actions: find by features, identify a photo, add.
                HStack(spacing: 0) {
                    if let filter {
                        actionButton(label: "Filter by Features", action: filter) {
                            PawSearchIcon()
                        }
                        .transition(.scale.combined(with: .opacity))
                    }
                    actionButton(label: "Identify Photo", action: identify) {
                        Image(systemName: "camera.viewfinder")
                    }
                    actionButton(label: "Add to My List", action: add) {
                        Image(systemName: "plus")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: Self.height - 8, height: Self.height - 8)
                            .background(Color.accentColor.gradient, in: .circle)
                    }
                }
                .padding(4)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .padding(.horizontal, Self.margin)
        .sensoryFeedback(.selection, trigger: selection)
        .animation(.bouncy, value: filter == nil)
    }

    private func actionButton(label: LocalizedStringKey, action: @escaping () -> Void,
                              @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            icon()
                .font(.system(size: 21, weight: .semibold))
                .frame(width: 56, height: Self.height - 8)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }

    private func tab(_ id: RootView.TabID, title: LocalizedStringKey, symbol: String) -> some View {
        let isSelected = selection == id
        return Button {
            if isSelected { reselect(id) } else { selection = id }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
                .frame(width: 62, height: Self.height - 8)
            .background {
                if isSelected { Capsule().fill(.fill.tertiary) }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A paw print with a magnifying glass: finding an animal by its features. The glass is cut
/// out of the paw, so it reads on any background.
private struct PawSearchIcon: View {
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "pawprint.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .mask {
                    Rectangle()
                        .overlay(alignment: .bottomTrailing) {
                            Circle().frame(width: 19, height: 19).offset(x: 2, y: 2)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                }
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .bold))
        }
        .frame(width: 27, height: 27)
    }
}

/// Picks a photo from the library, then opens the photo or features card.
private struct IdentifyToolSheets: ViewModifier {
    @Binding var tool: IdentifyTool?
    @Binding var isPickingPhoto: Bool
    let catalog: RegionCatalog?
    /// The features card's pages.
    @State private var path = NavigationPath()

    func body(content: Content) -> some View {
        content
            // Only the photos of animals at first; plants, all photos and the system picker are
            // a tap away.
            .libraryPhotoPicker(isPresented: $isPickingPhoto) { picked in
                if let photo = picked.first { tool = .photo(photo) }
            }
            .sheet(item: $tool) { tool in
                switch tool {
                case .photo(let photo):
                    PhotoIdentifyView(photo: photo)
                        .presentationSizing(.page)
                case .features:
                    if let catalog {
                        NavigationStack(path: $path) {
                            finder
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("Close", systemImage: "xmark") { self.tool = nil }
                                    }
                                }
                        }
                        .providesCardGrid(path: $path)
                        .environment(catalog)
                        .presentationSizing(.page)
                        .onDisappear { path = NavigationPath() }
                    }
                }
            }
    }

    @ViewBuilder
    private var finder: some View {
        #if SCREENSHOTS
        AnimalFinderView(initialCriteria: ScreenshotMode.finderCriteria, isTab: true)
            .regionDestinations()
            .onAppear {
                guard ScreenshotMode.finder == "results", path.isEmpty else { return }
                path.append(FinderResultsDestination(criteria: ScreenshotMode.finderCriteria))
            }
        #else
        AnimalFinderView(isTab: true)
            .regionDestinations()
        #endif
    }
}

