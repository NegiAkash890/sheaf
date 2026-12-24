import Foundation
import Testing
@testable import SheafCore

@Test func aNewLibraryStartsAtTheFirstStepAndHoldsOrganiseBack() throws {
    let store = makeStore()
    #expect(store.firstSteps() == FirstSteps())
    #expect(store.firstSteps().next == .folder)
    #expect(!store.firstSteps().offersOrganise && !store.firstSteps().offersWholeFolder)
    #expect(store.finish(.folder)); #expect(!store.finish(.folder))
    #expect(store.firstSteps().next == .find)
    store.finish(.find)
    #expect(!store.firstSteps().offersOrganise)
    store.finish(.collection)
    #expect(store.firstSteps().offersOrganise && !store.firstSteps().offersWholeFolder)
    #expect(store.firstSteps().next == .fix)
    store.finish(.organise)                      // out of order is fine: the one left is still offered
    #expect(store.firstSteps().offersWholeFolder && store.firstSteps().next == .fix)
    store.finish(.fix)
    #expect(store.firstSteps().next == nil && store.firstSteps().count == 5)
}

@Test func aNewLibraryStaysNewOnceItHasCollections() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    #expect(!sb.store.firstSteps().established)  // asked when the app opens, before anything is read
    try sb.store.createGroup(label: "Letters", fileIDs: [try sb.id("a.txt"), try sb.id("b.txt")])
    #expect(!sb.store.firstSteps().established)
}

@Test func anExistingLibraryLosesNothing() throws {
    let sb = try Sandbox(["a.txt", "b.txt", "c.txt"])
    try sb.store.createGroup(label: "Letters", fileIDs: [try sb.id("a.txt"), try sb.id("b.txt")])
    let s = sb.store.firstSteps()
    #expect(s.established && s.offersOrganise && s.offersWholeFolder)
    #expect(s.done.isSuperset(of: [.folder, .collection, .fix]) && !s.done.contains(.organise))
    _ = try FileOperator(store: sb.store).apply(planID: try sb.plan([("a.txt", "Letters/a.txt")]))
    #expect(sb.store.finish(.organise))
    #expect(sb.store.firstSteps().established)
}

@Test func theFirstCollectionToOrganiseIsSmallNamedAndScattered() throws {
    func c(_ id: Int64, _ label: String, _ files: ClosedRange<Int64>) -> Cluster {
        Cluster(id: id, label: label, description: "", rationale: "", memberIDs: Array(files))
    }
    var paths: [Int64: String] = [:]
    for i in Int64(1)...100 { paths[i] = "/x/one/\(i).pdf" }
    paths[21] = "/x/two/21.pdf"; paths[41] = "/x/two/41.pdf"
    let all = [c(1, "Together", 1...6), c(2, "Scattered", 21...28), c(3, "", 41...46), c(4, "Pair", 41...42), c(5, "Huge", 41...90)]
    #expect(FirstSteps.easyToOrganise(all, paths: paths).map(\.id) == [2, 1])
}
