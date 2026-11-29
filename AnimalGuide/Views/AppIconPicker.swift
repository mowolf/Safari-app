import SwiftUI
import UIKit

/// The home screen icons: photos of animals (CC0, from iNaturalist). The lion is the
/// primary icon; the others are alternate icon sets named `AppIcon-<Name>`.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case lion = "Lion"
    case elephant = "Elephant"
    case giraffe = "Giraffe"
    case zebra = "Zebra"
    case leopard = "Leopard"
    case cheetah = "Cheetah"
    case rhino = "Rhino"
    case tiger = "Tiger"
    case gorilla = "Gorilla"
    case roller = "Roller"
    case meerkat = "Meerkat"
    case hippo = "Hippo"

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
        case .elephant: String(localized: "Elephant")
        case .giraffe: String(localized: "Giraffe")
        case .zebra: String(localized: "Zebra")
        case .leopard: String(localized: "Leopard")
        case .cheetah: String(localized: "Cheetah")
        case .rhino: String(localized: "Rhino")
        case .tiger: String(localized: "Tiger")
        case .gorilla: String(localized: "Gorilla")
        case .roller: String(localized: "Lilac-breasted Roller")
        case .meerkat: String(localized: "Meerkat")
        case .hippo: String(localized: "Hippo")
        }
    }

    /// iNaturalist user who published the photo under CC0.
    var photographer: String {
        switch self {
        case .lion: "phiro"
        case .elephant, .rhino: "jeanpaulboerekamps"
        case .giraffe: "normherr"
        case .zebra: "raffaele48"
        case .leopard: "ninawenoli"
        case .cheetah: "ceeec"
        case .tiger: "wilmotsenaratne"
        case .gorilla, .roller: "aparrot1"
        case .meerkat: "prince_za"
        case .hippo: "marianread"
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

            Text("Icon photos from iNaturalist, dedicated to the public domain (CC0) by \(Self.photographers).")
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
        for choice in AppIconChoice.allCases where !names.contains(choice.photographer) {
            names.append(choice.photographer)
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
