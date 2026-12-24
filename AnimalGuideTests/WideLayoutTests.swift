import Testing
@testable import AnimalGuide

@Suite("Wide layouts")
struct WideLayoutTests {
    @Test("An iPhone keeps one column", arguments: [320.0, 393, 440])
    func phone(width: Double) {
        #expect(WideLayout.columns(width: width) == 1)
        #expect(!WideLayout.hasTwoColumns(width: width))
        #expect(WideLayout.heroHeight(width: width) == 300)
    }

    @Test("Cards fill an iPad's width", arguments: [(744.0, 2), (834, 2), (1032, 3), (1376, 4)])
    func grid(width: Double, columns: Int) {
        #expect(WideLayout.columns(width: width) == columns)
    }

    @Test("A page not measured yet looks like on iPhone")
    func unmeasured() {
        #expect(WideLayout.columns(width: 0) == 1)
        #expect(WideLayout.heroHeight(width: 0) == 300)
    }
}
