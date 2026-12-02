import Testing
@testable import SheafCore

@Test func folderTrailDropsSortNumbersAndUsesArrows() {
    #expect(FolderTrail.tidy("archives/[03] Reference Docs/[99] Archived") == "archives › Reference Docs › Archived")
    #expect(FolderTrail.tidy("archives/cat") == "archives › cat")
    #expect(FolderTrail.tidy("") == "")
}

@Test func folderTrailKeepsNamesThatWouldBecomeEmptyOrAreRealNumbers() {
    #expect(FolderTrail.tidy("[03]") == "[03]")          // nothing left after the tag: keep it
    #expect(FolderTrail.tidy("Taxes/2018") == "Taxes › 2018")   // a year is a name, not a sort number
    #expect(FolderTrail.tidy("~/Desktop/(12) Notes") == "~ › Desktop › Notes")
}
