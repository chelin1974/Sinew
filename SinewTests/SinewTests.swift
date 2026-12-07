import Testing
@testable import Sinew

@Suite("App smoke tests")
@MainActor
struct SinewTests {
    @Test func rootViewHasFiveTabs() {
        #expect(RootView.Tab.allCases.count == 5)
    }
}
