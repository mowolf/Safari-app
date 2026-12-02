import SwiftUI

/// A Wikipedia article as plain text with its headings, readable offline once loaded.
/// The contents menu jumps to a section.
struct WikipediaArticleView: View {
    let article: WikipediaArticle

    @Environment(\.dismiss) private var dismiss

    private var sections: [(index: Int, section: WikipediaArticle.Section)] {
        Array(article.sections.enumerated()).map { ($0.offset, $0.element) }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if article.language != ContentLanguage.preferred {
                            Label("This article is not available in your language.", systemImage: "globe")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(sections, id: \.index) { item in
                            sectionView(item.section)
                                .id(item.index)
                        }
                        footer
                    }
                    .textSelection(.enabled)
                    .padding()
                    .frame(maxWidth: 700, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                    if contents.count > 1 {
                        ToolbarItem(placement: .topBarLeading) {
                            Menu {
                                ForEach(contents, id: \.index) { item in
                                    Button(item.section.title ?? "") {
                                        withAnimation { proxy.scrollTo(item.index, anchor: .top) }
                                    }
                                }
                            } label: {
                                Label("Contents", systemImage: "list.bullet")
                            }
                        }
                    }
                }
            }
            .navigationTitle(article.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// The main sections, for the contents menu.
    private var contents: [(index: Int, section: WikipediaArticle.Section)] {
        sections.filter { $0.section.title != nil && $0.section.level == 2 }
    }

    @ViewBuilder
    private func sectionView(_ section: WikipediaArticle.Section) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = section.title {
                Text(title)
                    .font(section.level <= 2 ? .title2.bold() : section.level == 3 ? .title3.bold() : .headline)
                    .padding(.top, section.level <= 2 ? 12 : 4)
                    .accessibilityAddTraits(.isHeader)
            }
            if !section.text.isEmpty {
                Text(section.text)
                    .font(.body)
                    .lineSpacing(3)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text("Text from Wikipedia, available under the Creative Commons Attribution-ShareAlike licence (CC BY-SA 4.0). Images, references and tables are left out.")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let url = article.url {
                Link("Open on Wikipedia", destination: url)
                    .font(.subheadline)
            }
        }
        .padding(.top, 16)
    }
}
