import SwiftUI

/// Introduction shown on first launch (and from Settings): a few swipeable cards
/// explaining what the app does.
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    private struct Page: Identifiable {
        let id: Int
        let image: String
        let title: LocalizedStringKey
        let text: LocalizedStringKey
        let points: [(symbol: String, text: LocalizedStringKey)]
    }

    private let pages: [Page] = [
        Page(id: 0, image: "Onboarding-Lion",
             title: "Welcome to Animal Guide",
             text: "Your companion on safari and wherever you look for wildlife: which animals live where, which ones you have seen, and what you just saw.",
             points: []),
        Page(id: 1, image: "Onboarding-Elephant",
             title: "Explore Any Region",
             text: "Choose one or more countries or regions, e.g. Kenya and Tanzania for one trip.",
             points: [("square.grid.2x2.fill", "Browse mammals, birds, reptiles and more, the most observed first"),
                      ("star.fill", "Find endemic animals that live nowhere else"),
                      ("mappin.and.ellipse", "Show only the animals living where you are")]),
        Page(id: 2, image: "Onboarding-Cheetah",
             title: "What Was That?",
             text: "Identify an Animal narrows the region's animals down by what you remember.",
             points: [("location.fill", "Where you saw it"),
                      ("ruler.fill", "Size, colours and pattern"),
                      ("sun.max.fill", "Landscape and time of day")]),
        Page(id: 3, image: "Onboarding-Roller",
             title: "Your Life List",
             text: "One list of every animal you have ever seen.",
             points: [("checkmark.circle.fill", "Tap the circle next to an animal to mark it as seen"),
                      ("camera.fill", "Add date, place, notes and photos to each sighting"),
                      ("tag.fill", "Group animals with tags, like your wishlist")]),
        Page(id: 4, image: "Onboarding-Meerkat",
             title: "Ready for the Trip",
             text: "Animal lists, range maps and characteristics are on your phone and work without a connection.",
             points: [("arrow.down.circle.fill", "Download photos for offline use before you leave"),
                      ("icloud.fill", "Your life list syncs through iCloud"),
                      ("rectangle.grid.2x2.fill", "Add the widget to follow your progress")]),
    ]

    private var isLastPage: Bool { page == pages.count - 1 }

    var body: some View {
        TabView(selection: $page) {
            ForEach(pages) { item in
                card(item).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .ignoresSafeArea(edges: .top)
        .safeAreaInset(edge: .bottom) {
            Button {
                if isLastPage {
                    dismiss()
                } else {
                    withAnimation { page += 1 }
                }
            } label: {
                Text(isLastPage ? LocalizedStringKey("Get Started") : "Continue")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.glassProminent)
            .tint(.green)
            .padding(.horizontal, 24)
            .padding(.bottom, 8)
        }
        .overlay(alignment: .topTrailing) {
            if !isLastPage {
                Button("Skip") { dismiss() }
                    .buttonStyle(.glass)
                    .padding()
            }
        }
        .sensoryFeedback(.selection, trigger: page)
    }

    private func card(_ item: Page) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Color.clear
                    .aspectRatio(1.1, contentMode: .fit)
                    .overlay {
                        Image(item.image)
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.clear, Color(.systemBackground)], startPoint: .top, endPoint: .bottom)
                            .frame(height: 120)
                    }
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 14) {
                    Text(item.title)
                        .font(.largeTitle.bold())
                    Text(item.text)
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    if !item.points.isEmpty {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(item.points.enumerated()), id: \.offset) { _, point in
                                HStack(alignment: .top, spacing: 14) {
                                    Image(systemName: point.symbol)
                                        .font(.title3)
                                        .foregroundStyle(.green)
                                        .frame(width: 28)
                                    Text(point.text)
                                        .font(.body)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, -40)
            }
            .padding(.bottom, 80) // room for the page dots above the button
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

extension View {
    /// Shows the introduction once, on first launch.
    func showsOnboardingOnFirstLaunch() -> some View {
        modifier(FirstLaunchOnboarding())
    }
}

private struct FirstLaunchOnboarding: ViewModifier {
    @AppStorage("didShowOnboarding") private var didShowOnboarding = false

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: Binding(get: { !didShowOnboarding },
                                                  set: { if !$0 { didShowOnboarding = true } })) {
                OnboardingView()
            }
    }
}
