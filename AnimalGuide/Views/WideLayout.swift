import SwiftUI
import UniformTypeIdentifiers

// Layouts and controls for wide windows: iPad, and the Mac, which runs the iPad app.

/// Appends pages to the navigation stack around a view. Grid cells use it because a list row
/// with several navigation links opens all of them at once.
@MainActor
final class StackOpener {
    fileprivate var path: Binding<NavigationPath>?

    func open(_ value: some Hashable) {
        path?.wrappedValue.append(value)
    }
}

extension EnvironmentValues {
    @Entry var stackOpener: StackOpener?
    /// How many cards fit side by side in the surrounding navigation stack; 1 on iPhone.
    @Entry var gridColumns = 1
}

extension View {
    /// Lets the lists in this navigation stack lay their cards out as a grid when it is wide enough.
    func providesCardGrid(path: Binding<NavigationPath>) -> some View {
        modifier(CardGridProvider(path: path))
    }
}

/// Sizes for wide windows.
enum WideLayout {
    static let gridSpacing: CGFloat = 12
    private static let minimumCellWidth: CGFloat = 300
    /// The list's own margins on both sides.
    private static let listMargins: CGFloat = 40

    static func columns(width: CGFloat) -> Int {
        max(1, Int((width - listMargins + gridSpacing) / (minimumCellWidth + gridSpacing)))
    }

    /// From this width on an animal page has two columns.
    static func hasTwoColumns(width: CGFloat) -> Bool { width >= 900 }

    /// The photo at the top of a page: higher on a wide page, or little of it would show.
    static func heroHeight(width: CGFloat) -> CGFloat {
        width < 650 ? 300 : min(520, width * 0.46)
    }
}

private struct CardGridProvider: ViewModifier {
    let path: Binding<NavigationPath>
    @State private var opener = StackOpener()
    @State private var columns = 1

    func body(content: Content) -> some View {
        content
            .environment(\.stackOpener, opener)
            .environment(\.gridColumns, columns)
            .onGeometryChange(for: Int.self) { WideLayout.columns(width: $0.size.width) } action: { columns = $0 }
            .onAppear { opener.path = path }
    }
}

/// The rows of a list section: one `row` per item, or several `cell`s side by side where the
/// window is wide enough and the list shows cards.
struct AdaptiveRows<Item: Identifiable, Cell: View, Row: View>: View {
    let items: [Item]
    var usesGrid = true
    var onDelete: ((IndexSet) -> Void)?
    @ViewBuilder let cell: (Item) -> Cell
    @ViewBuilder let row: (Item) -> Row

    @Environment(\.gridColumns) private var columns
    @Environment(\.stackOpener) private var opener

    private struct CellRow: Identifiable {
        let items: [Item]
        var id: Item.ID { items[0].id }
    }

    private var cellRows: [CellRow] {
        stride(from: 0, to: items.count, by: columns).map {
            CellRow(items: Array(items[$0..<min($0 + columns, items.count)]))
        }
    }

    var body: some View {
        if usesGrid && columns > 1 && opener != nil {
            ForEach(cellRows) { cellRow in
                HStack(alignment: .top, spacing: WideLayout.gridSpacing) {
                    ForEach(cellRow.items) { item in
                        cell(item).frame(maxWidth: .infinity)
                    }
                    // Keeps the cells of an incomplete last row as wide as the others.
                    ForEach(cellRow.items.count..<max(columns, cellRow.items.count), id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                    }
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
        } else {
            ForEach(items) { item in row(item) }
                .onDelete(perform: onDelete)
        }
    }
}

extension View {
    /// A cell of `AdaptiveRows` that opens `value` when tapped or clicked.
    func opensInStack(_ value: some Hashable) -> some View {
        modifier(OpensInStack(value: value))
    }
}

private struct OpensInStack<Value: Hashable>: ViewModifier {
    let value: Value
    @Environment(\.stackOpener) private var opener

    func body(content: Content) -> some View {
        content
            .contentShape(.rect(cornerRadius: 16))
            .contentShape(.hoverEffect, .rect(cornerRadius: 16))
            .hoverEffect(.highlight)
            // Not a button: the card has buttons of its own, which take their taps first.
            .onTapGesture { opener?.open(value) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { opener?.open(value) }
    }
}

// MARK: - Menu commands

/// What the menu bar and keyboard shortcuts can do in the front window.
///
/// Equal unless the menus change: the root view makes new closures on every update, and each value
/// that differs would update the menus again. The closures only use the view's state storage, so
/// older ones do the same.
struct AppActions: Equatable {
    let explore: @MainActor () -> Void
    let lifeList: @MainActor () -> Void
    let addSighting: @MainActor () -> Void
    let identifyPhoto: @MainActor () -> Void
    /// Nil for plants.
    let filterByFeatures: (@MainActor () -> Void)?

    static func == (a: AppActions, b: AppActions) -> Bool {
        (a.filterByFeatures == nil) == (b.filterByFeatures == nil)
    }
}

extension FocusedValues {
    @Entry var appActions: AppActions?
}

/// Menus on the Mac and iPad, with their shortcuts.
struct AppCommands: Commands {
    @FocusedValue(\.appActions) private var actions

    /// Runs a command, unless a card is open in the front window: a second one can't open over it,
    /// and what the command changes would be hidden behind it.
    private func run(_ command: (@MainActor () -> Void)?) {
        guard let command, !Self.isShowingCard else { return }
        command()
    }

    private static var isShowingCard: Bool {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.compactMap(\.keyWindow).first { $0.isKeyWindow }
        guard let card = window?.rootViewController?.presentedViewController else { return false }
        return !(card is UISearchController)
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Add Sighting") { run(actions?.addSighting) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(actions == nil)
            Button("Identify Photo") { run(actions?.identifyPhoto) }
                .keyboardShortcut("i")
                .disabled(actions == nil)
        }
        CommandGroup(before: .sidebar) {
            Button("Explore") { run(actions?.explore) }
                .keyboardShortcut("1")
                .disabled(actions == nil)
            Button("Life List") { run(actions?.lifeList) }
                .keyboardShortcut("2")
                .disabled(actions == nil)
            Button("Filter by Features") { run(actions?.filterByFeatures) }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(actions?.filterByFeatures == nil)
            Divider()
        }
    }
}

// MARK: - Dropped photos

/// A photo dragged onto the app, from Photos, Files or Finder.
struct DroppedPhoto: Transferable {
    let photo: SharedPhoto

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            guard let photo = SharedPhoto(url: received.file) else { throw CocoaError(.fileReadUnknown) }
            return DroppedPhoto(photo: photo)
        }
    }
}
