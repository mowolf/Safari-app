import SwiftUI

/// Marks a domestic animal (cat, cattle, chicken …) on its page.
struct DomesticBadge: View {
    var font: Font = .subheadline.weight(.semibold)

    var body: some View {
        CompactLabel(String(localized: "Domestic Animal"), systemImage: "house.fill")
            .font(font)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.secondary.opacity(0.15), in: .capsule)
    }
}
