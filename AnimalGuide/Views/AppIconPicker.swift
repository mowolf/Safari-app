import SwiftUI
import UIKit

/// Home screen icons cropped from the owner's wildlife photos. The frog is the primary icon;
/// the others are alternate icon sets named `AppIcon-<Name>`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case frog = "Frog"
    case buffalo = "Buffalo"
    case lion = "Lion"
    case elephant = "Elephant"
    case bear = "Bear"
    case chimpanzee = "Chimpanzee"
    case steenbok = "Steenbok"
    case horse = "Horse"
    case chameleon = "Chameleon"
    case peacock = "Peacock"
    case shoebill = "Shoebill"
    case kingfisher = "Kingfisher"
    case hummingbird = "Hummingbird"
    case puffin = "Puffin"
    case grasshopper = "Grasshopper"

    var id: String { rawValue }

    /// Name for `setAlternateIconName`; nil for the primary icon.
    var alternateIconName: String? { self == .frog ? nil : "AppIcon-\(rawValue)" }

    /// Small copy of the icon in the asset catalog (app icon sets can't be loaded as images).
    var previewImageName: String { "AppIconPreview-\(rawValue)" }

    init(alternateIconName: String?) {
        self = Self.allCases.first { $0.alternateIconName == alternateIconName } ?? .frog
    }

    var title: String {
        switch self {
        case .frog: String(localized: "Frog")
        case .buffalo: String(localized: "Buffalo")
        case .lion: String(localized: "Lion")
        case .elephant: String(localized: "Elephant")
        case .bear: String(localized: "Bear")
        case .chimpanzee: String(localized: "Chimpanzee")
        case .steenbok: String(localized: "Steenbok")
        case .horse: String(localized: "Horse")
        case .chameleon: String(localized: "Chameleon")
        case .peacock: String(localized: "Peacock")
        case .shoebill: String(localized: "Shoebill")
        case .kingfisher: String(localized: "Kingfisher")
        case .hummingbird: String(localized: "Hummingbird")
        case .puffin: String(localized: "Puffin")
        case .grasshopper: String(localized: "Grasshopper")
        }
    }


}

/// Settings row showing the current icon; opens the icon grid.
struct AppIconRow: View {
    @State private var current = AppIconChoice.frog

    var body: some View {
        NavigationLink {
            AppIconPicker(current: $current)
        } label: {
            LabeledContent {
                Text(current.title)
            } label: {
                Label {
                    Text("App Icon")
                } icon: {
                    AppIconPreview(choice: current, size: 28)
                }
            }
        }
        .task {
            let name = UIApplication.shared.alternateIconName
            current = AppIconChoice(alternateIconName: name)
            // Removed icons fall back to the primary frog.
            if name != nil && !AppIconChoice.allCases.contains(where: { $0.alternateIconName == name }) {
                try? await UIApplication.shared.setAlternateIconName(nil)
            }
        }
    }
}

/// Grid of the available icons; tapping one switches the home screen icon.
struct AppIconPicker: View {
    @Binding var current: AppIconChoice
    @State private var errorMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 88), spacing: 16)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(AppIconChoice.allCases) { choice in
                    Button {
                        select(choice)
                    } label: {
                        VStack(spacing: 8) {
                            AppIconPreview(choice: choice, size: 72)
                                .overlay(alignment: .bottomTrailing) {
                                    if choice == current {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title2)
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .green)
                                            .offset(x: 6, y: 6)
                                    }
                                }
                            Text(choice.title)
                                .font(.caption)
                                .multilineTextAlignment(.center)
                                .lineLimit(2, reservesSpace: true)
                                .foregroundStyle(choice == current ? .primary : .secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.title)
                    .accessibilityAddTraits(choice == current ? .isSelected : [])
                }
            }
            .padding()


        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: current)
        .alert("Could Not Change Icon",
               isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func select(_ choice: AppIconChoice) {
        guard choice != current, UIApplication.shared.supportsAlternateIcons else { return }
        let previous = current
        current = choice
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(choice.alternateIconName)
            } catch {
                current = previous
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// An icon preview with the home screen's rounded corners.
struct AppIconPreview: View {
    let choice: AppIconChoice
    let size: CGFloat

    var body: some View {
        Image(choice.previewImageName)
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: size * 0.225, style: .continuous))
            .accessibilityHidden(true)
    }
}
