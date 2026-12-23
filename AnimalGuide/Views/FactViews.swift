import SwiftUI

/// One fact of an animal, plant or profile page: a small icon, its title and the content.
struct FactView<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: systemImage)
                .font(.caption)
                .foregroundStyle(color)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 1) { content }
                    .font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A stacked bar of shares with a legend.
struct ShareBar: View {
    struct Share: Identifiable {
        let id: String
        let title: String
        let color: Color
        let percent: Int
        var showsPercent = true
    }

    let shares: [Share]

    private var shown: [Share] { Array(shares.prefix(5)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                let total = max(1, shown.map(\.percent).reduce(0, +))
                HStack(spacing: 2) {
                    ForEach(shown) { share in
                        Rectangle()
                            .fill(share.color)
                            .frame(width: max(2, (proxy.size.width - CGFloat(shown.count - 1) * 2)
                                              * CGFloat(share.percent) / CGFloat(total)))
                    }
                }
                .clipShape(.capsule)
            }
            .frame(height: 10)
            .accessibilityHidden(true)

            FlowLayout(spacing: 10) {
                ForEach(shown) { share in
                    HStack(spacing: 4) {
                        Circle().fill(share.color).frame(width: 8, height: 8)
                        Text(share.title)
                        if share.showsPercent {
                            Text(share.percent, format: .percent)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}
