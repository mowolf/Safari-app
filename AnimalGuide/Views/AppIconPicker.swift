import SwiftUI
import UIKit

/// Illustrated home screen icons from the supplied contact sheet. The lion is the
/// primary icon; the others are alternate icon sets named `AppIcon-<Name>`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case lion = "Lion"
    case tiger = "Tiger"
    case leopard = "Leopard"
    case wolf = "Wolf"
    case fox = "Fox"
    case bear = "Bear"
    case polarBear = "PolarBear"
    case panda = "Panda"
    case elephant = "Elephant"
    case rhino = "Rhino"
    case giraffe = "Giraffe"
    case zebra = "Zebra"
    case hippo = "Hippo"
    case buffalo = "Buffalo"
    case moose = "Moose"
    case deer = "Deer"
    case orca = "Orca"
    case humpbackWhale = "HumpbackWhale"
    case blueWhale = "BlueWhale"
    case dolphin = "Dolphin"
    case manatee = "Manatee"
    case seaTurtle = "SeaTurtle"
    case shark = "Shark"
    case mantaRay = "MantaRay"
    case eagle = "Eagle"
    case owl = "Owl"
    case kingfisher = "Kingfisher"
    case toucan = "Toucan"
    case crane = "Crane"
    case flamingo = "Flamingo"
    case macaw = "Macaw"
    case penguin = "Penguin"
    case frog = "Frog"
    case chameleon = "Chameleon"
    case spider = "Spider"
    case stagBeetle = "StagBeetle"
    case butterfly = "Butterfly"
    case dragonfly = "Dragonfly"
    case seahorse = "Seahorse"
    case pufferfish = "Pufferfish"
    case cheetah = "Cheetah"
    case gorilla = "Gorilla"
    case roller = "Roller"
    case meerkat = "Meerkat"

    var id: String { rawValue }

    /// Name for `setAlternateIconName`; nil for the primary icon.
    var alternateIconName: String? { self == .lion ? nil : "AppIcon-\(rawValue)" }

    /// Small copy of the icon in the asset catalog (app icon sets can't be loaded as images).
    var previewImageName: String { "AppIconPreview-\(rawValue)" }

    init(alternateIconName: String?) {
        self = Self.allCases.first { $0.alternateIconName == alternateIconName } ?? .lion
    }

    var title: String {
        switch self {
        case .lion: String(localized: "Lion")
        case .tiger: String(localized: "Tiger")
        case .leopard: String(localized: "Leopard")
        case .wolf: String(localized: "Wolf")
        case .fox: String(localized: "Fox")
        case .bear: String(localized: "Bear")
        case .polarBear: String(localized: "Polar Bear")
        case .panda: String(localized: "Panda")
        case .elephant: String(localized: "Elephant")
        case .rhino: String(localized: "Rhino")
        case .giraffe: String(localized: "Giraffe")
        case .zebra: String(localized: "Zebra")
        case .hippo: String(localized: "Hippo")
        case .buffalo: String(localized: "Buffalo")
        case .moose: String(localized: "Moose")
        case .deer: String(localized: "Deer")
        case .orca: String(localized: "Orca")
        case .humpbackWhale: String(localized: "Humpback Whale")
        case .blueWhale: String(localized: "Blue Whale")
        case .dolphin: String(localized: "Dolphin")
        case .manatee: String(localized: "Manatee")
        case .seaTurtle: String(localized: "Sea Turtle")
        case .shark: String(localized: "Shark")
        case .mantaRay: String(localized: "Manta Ray")
        case .eagle: String(localized: "Eagle")
        case .owl: String(localized: "Owl")
        case .kingfisher: String(localized: "Kingfisher")
        case .toucan: String(localized: "Toucan")
        case .crane: String(localized: "Crane")
        case .flamingo: String(localized: "Flamingo")
        case .macaw: String(localized: "Macaw")
        case .penguin: String(localized: "Penguin")
        case .frog: String(localized: "Frog")
        case .chameleon: String(localized: "Chameleon")
        case .spider: String(localized: "Spider")
        case .stagBeetle: String(localized: "Stag Beetle")
        case .butterfly: String(localized: "Butterfly")
        case .dragonfly: String(localized: "Dragonfly")
        case .seahorse: String(localized: "Seahorse")
        case .pufferfish: String(localized: "Pufferfish")
        case .cheetah: String(localized: "Cheetah")
        case .gorilla: String(localized: "Gorilla")
        case .roller: String(localized: "Lilac-breasted Roller")
        case .meerkat: String(localized: "Meerkat")
        }
    }

    /// Credits apply only to the retained photographic choices.
    var photographer: String? {
        switch self {
        case .cheetah: "ceeec"
        case .gorilla, .roller: "aparrot1"
        case .meerkat: "prince_za"
        default: nil
        }
    }

}

/// Settings row showing the current icon; opens the icon grid.
struct AppIconRow: View {
    @State private var current = AppIconChoice.lion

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
        .onAppear { current = AppIconChoice(alternateIconName: UIApplication.shared.alternateIconName) }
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

            Text("Photo icons from iNaturalist, dedicated to the public domain (CC0) by \(Self.photographers).")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal)
                .frame(maxWidth: .infinity, alignment: .leading)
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

    private static var photographers: String {
        var names: [String] = []
        for choice in AppIconChoice.allCases {
            if let name = choice.photographer, !names.contains(name) {
                names.append(name)
            }
        }
        return names.formatted(.list(type: .and))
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
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
                    .strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}
