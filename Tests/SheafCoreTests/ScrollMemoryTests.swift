import Testing
import Foundation
@testable import SheafCore

/// Coming back to a list shows what was there when it was left.
@Suite struct ScrollMemoryTests {
    let window = CGSize(width: 800, height: 600)

    @Test func aListComesBackToWhereItWas() {
        var m = ScrollMemory()
        #expect(m.place("groups") == nil)
        m.left("groups", at: CGPoint(x: 0, y: 1200))
        #expect(m.place("groups") == CGPoint(x: 0, y: 1200))
        let t = ScrollMemory.target(CGPoint(x: 0, y: 1200), content: CGSize(width: 800, height: 4000), window: window)
        #expect(t.point.y == 1200 && t.reached)
    }

    @Test func openedAnewItStartsAtTheTop() {
        var m = ScrollMemory()
        m.left("book-7", at: CGPoint(x: 0, y: 300))
        m.forget("book-7")
        #expect(m.place("book-7") == nil)
    }

    @Test func aCollectionKeepsItsPlaceUnderItsNewNumber() {
        var m = ScrollMemory()
        m.left("book-7", at: CGPoint(x: 0, y: 300))
        m.rename("book-7", to: "book-31")
        #expect(m.place("book-7") == nil && m.place("book-31")?.y == 300)
        m.rename("book-8", to: "book-31")      // nothing known about 8, so nothing is lost
        #expect(m.place("book-31")?.y == 300)
    }

    /// A long list is measured a part at a time. It goes as far as it can and says it is not there yet.
    @Test func aListThatIsStillGrowingIsFollowedToItsPlace() {
        let wanted = CGPoint(x: 0, y: 1200)
        let early = ScrollMemory.target(wanted, content: CGSize(width: 800, height: 900), window: window)
        #expect(early.point.y == 300 && !early.reached)
        let later = ScrollMemory.target(wanted, content: CGSize(width: 800, height: 2500), window: window)
        #expect(later.point.y == 1200 && later.reached)
    }

    @Test func aShortListStaysAtItsTop() {
        #expect(ScrollMemory.target(CGPoint(x: 0, y: 50), content: CGSize(width: 800, height: 200), window: window).point.y == 0)
        // Under a see-through toolbar the top is above zero.
        #expect(ScrollMemory.target(CGPoint(x: 0, y: -52), content: CGSize(width: 800, height: 200), window: window, top: 52).point.y == -52)
        #expect(ScrollMemory.target(CGPoint(x: 0, y: -52), content: CGSize(width: 800, height: 200), window: window, top: 52).reached)
    }

    @Test func aListTakenOffTheScreenDidNotScrollItself() {
        #expect(ScrollMemory.onlyShrank(from: CGPoint(x: 0, y: 1200), content: CGSize(width: 800, height: 0), window: window))
        #expect(!ScrollMemory.onlyShrank(from: CGPoint(x: 0, y: 1200), content: CGSize(width: 800, height: 4000), window: window))
        #expect(!ScrollMemory.onlyShrank(from: .zero, content: CGSize(width: 800, height: 0), window: window))
    }
}
