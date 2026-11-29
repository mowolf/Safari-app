import SwiftUI

/// Highlighted entry to the animal finder on the region overview.
struct IdentifyAnimalRow: View {
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.black)
                .frame(width: 44, height: 44)
                .background(.orange, in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text("Identify an Animal")
                    .font(.headline)
                Text("What did you see? Size, colour, place …")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}
