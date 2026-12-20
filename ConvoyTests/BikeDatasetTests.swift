// BikeDatasetTests.swift — team bike dataset: names, URLs and search.
import Foundation
import Testing
@testable import Convoy

@MainActor @Suite struct BikeDatasetTests {
    func bike(_ brand: String, _ file: String) -> Bike {
        let path = "bike/\(brand)/\(file).png"
        return Bike(path: path, name: file, category: brand, url: BikeDataset.rawURL(path)!)
    }

    @Test func modelAndYearComeFromTheFileName() {
        let b = bike("Royal Enfield", "Royal Enfield Hunter 350 2022")
        #expect(b.model == "Hunter 350 2022")
        #expect(b.year == 2022)
        #expect(bike("Honda", "Honda CB300R 2022 STD").year == 2022)
        #expect(bike("KTM", "KTM 390 Duke").year == nil)   // "390" is not a year
        #expect(bike("KTM", "KTM 390 Duke 2013-14").year == 2013)
    }

    @Test func imagesComeFromTheTeamDatasetBranch() {
        let u = BikeDataset.rawURL("bike/Royal Enfield/Royal Enfield Hunter 350 2022.png")!.absoluteString
        #expect(u == "https://raw.githubusercontent.com/emberwing-dash/Convoy/datasets/bike/Royal%20Enfield/Royal%20Enfield%20Hunter%20350%202022.png")
    }

    @Test func oldPersonalRepoLinksAreMovedToTheTeamBranch() {
        let old = "https://raw.githubusercontent.com/CodeBreakerYT/Convoy-dataset/HEAD/bike/Hero/Hero%20Xpulse%20200%202019.png"
        #expect(BikeDataset.migrate(old) == "https://raw.githubusercontent.com/emberwing-dash/Convoy/datasets/bike/Hero/Hero%20Xpulse%20200%202019.png")
        #expect(BikeDataset.migrate("https://example.com/a.png") == "https://example.com/a.png")
    }

    @Test func noCatalogEntryStillPointsAtThePersonalRepo() {
        #expect(popularBikesCatalog.allSatisfy { !($0.imageURL ?? "").contains("CodeBreakerYT") })
    }

    @Test func searchKeyIgnoresPunctuationAndCase() {
        #expect(BikeDatasetStore.key("Harley-Davidson  Fat Boy") == "harley davidson fat boy")
        #expect(BikeDatasetStore.key("YZF-R15 V3.0") == "yzf r15 v3 0")
    }

    @Test func bundledSpecsMatchTheDatasetForAKnownBike() throws {
        let s = try #require(BikeSpecs.lookup(path: "bike/KTM/KTM 390 Duke 2021.png"))
        #expect(s.cc == 373)
        #expect(s.tankL == 13.4)
        #expect(s.bhp.map { abs($0 - 43.5) < 0.1 } == true)
        #expect(BikeSpecs.lookup(path: "bike/Nope/Nope 1 2020.png") == nil)
    }

    @Test func specsFillOnlyEmptyFieldsOfASavedBike() {
        let link = "https://raw.githubusercontent.com/CodeBreakerYT/Convoy-dataset/HEAD/bike/KTM/KTM%20390%20Duke%202021.png"
        var b = GarageBike(make: "KTM", model: "390 Duke 2021", year: 2021, imageURL: link)
        b.tankL = 14   // rider's own value wins
        let f = b.fillingMissingSpecs()
        #expect(f.engineCC == 373)
        #expect(f.tankL == 14)
        let unknown = GarageBike(make: "X", model: "Y", year: 2020, imageURL: "https://example.com/y.png")
        #expect(unknown.fillingMissingSpecs() == unknown)
    }
}
