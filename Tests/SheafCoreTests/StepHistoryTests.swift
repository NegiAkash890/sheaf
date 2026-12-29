import Testing
@testable import SheafCore

/// A small app: it goes places, and Back and Forward move it.
private struct Walk {
    var now = "Overview", steps = StepHistory<String>()
    mutating func go(_ p: String) { steps.went(from: now, to: p); now = p }
    mutating func back(fix: (String) -> String = { $0 }) { if let p = steps.goBack(from: now, fix: fix) { now = p } }
    mutating func forward() { if let p = steps.goForward(from: now) { now = p } }
}

@Test func backAndForwardRetraceEveryStep() {
    var w = Walk()
    let trip = ["Collections", "Collections/Pottery", "Graph/Pottery", "Library", "Library/Archives"]
    trip.forEach { w.go($0) }
    var seen: [String] = []
    for _ in trip { w.back(); seen.append(w.now) }
    #expect(seen == ["Library", "Graph/Pottery", "Collections/Pottery", "Collections", "Overview"])
    #expect(w.steps.back.isEmpty)
    w.back()
    #expect(w.now == "Overview")
    seen = []
    for _ in trip { w.forward(); seen.append(w.now) }
    #expect(seen == trip && w.steps.forward.isEmpty)
}

@Test func goingSomewhereNewDropsWhatWasAhead() {
    var w = Walk()
    w.go("Collections"); w.go("Collections/Pottery"); w.back(); w.go("Radar")
    #expect(w.steps.forward.isEmpty)
    w.back(); #expect(w.now == "Collections")
    w.back(); #expect(w.now == "Overview")
}

@Test func aPressNeverLeadsNowhere() {
    var w = Walk()
    w.go("Collections"); w.go("Collections/Gone"); w.go("Collections/Pottery"); w.go("Collections")
    // The first book was merged away: its step is now the shelf we stand on, so Back passes over it.
    w.back { $0 == "Collections/Gone" ? "Collections" : $0 }
    #expect(w.now == "Collections/Pottery")
    w.back { $0 == "Collections/Gone" ? "Collections" : $0 }
    #expect(w.now == "Collections")
    w.back()
    #expect(w.now == "Overview")
}

@Test func placesFollowACollectionMadeAgain() {
    var w = Walk()
    w.go("book 1"); w.go("Radar"); w.back(); w.forward()
    w.steps.update { $0 == "book 1" ? "book 9" : $0 }
    w.back()
    #expect(w.now == "book 9")
}
