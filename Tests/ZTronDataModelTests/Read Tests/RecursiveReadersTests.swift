import XCTest
import SQLite
@testable import ZTronDataModel

/// Pins the results of the six recursive readers on `ztron_dump.sqlite3` (taken from a snapshot of the code before
/// the migration to ZTronSQLiteSwift), and checks that the values they are given are only ever compared as values.
final class RecursiveReadersTests: XCTestCase {
    private static let game = "black ops 4"
    private static let map = "alpha omega"
    private static let tab = "side quests"
    private static let tool = "bo4.ao.side.quests.raygun.mk.ii.upgrade.tool.name"
    private static let galleryPrefix = "bo4.ao.side.quests.raygun.mk.ii.upgrade"

    /// Values that the readers used to write into their SQL as double-quoted tokens: a double quote ended the token
    /// early, and a column's name compared the column with itself.
    private static let adversarialValues = [
        "name", "game", "tool", "tab", "map", "master", "slave", "a\"b", "a'b", "\"", "'", "", "x\" OR 1=1 --"
    ]

    func testReadSubmapsTree() throws {
        try DBMSMockProvider.transaction { dbConnection in
            let submaps = try CRUD.readSubmapsTree(for: dbConnection, master: "zombies chronicles", game: "black ops 3")

            XCTAssertEqual(
                submaps.map { $0.getName() },
                ["zombies chronicles", "ascension", "kino der toten", "moon", "origins", "shangri-la"]
            )
            XCTAssertEqual(submaps.map { $0.getPosition() }, [6, 1, 0, 3, 4, 2])
            XCTAssertTrue(submaps.allSatisfy { $0.getGame() == "black ops 3" })

            // The inputs are lowercased.
            let uppercased = try CRUD.readSubmapsTree(for: dbConnection, master: "ZOMBIES CHRONICLES", game: "Black Ops 3")
            XCTAssertEqual(uppercased.map { $0.getName() }, submaps.map { $0.getName() })

            XCTAssertEqual(
                try CRUD.readSubmapsTree(for: dbConnection, master: "carrier", game: "advanced warfare").map { $0.getName() },
                ["carrier"]
            )
            XCTAssertTrue(try CRUD.readSubmapsTree(for: dbConnection, master: "black ops 3", game: "black ops 3").isEmpty)

            return .rollback
        }
    }


    func testReadGalleryCompletionRanges() throws {
        try DBMSMockProvider.transaction { dbConnection in
            let completions = try CRUD.readGalleryCompletionRanges(
                for: dbConnection,
                tool: Self.tool,
                tab: Self.tab,
                map: Self.map,
                game: Self.game
            )

            XCTAssertEqual(completions.count, 22)
            XCTAssertEqual(
                completions.prefix(5).map { $0.getName() },
                [
                    "\(Self.galleryPrefix).assembly.kit",
                    "\(Self.galleryPrefix).assembly.kit.apd.room",
                    "\(Self.galleryPrefix).assembly.kit.assembly.kit.storage",
                    "\(Self.galleryPrefix).assembly.kit.yellow.house",
                    "\(Self.galleryPrefix).frames"
                ]
            )
            XCTAssertEqual(completions.prefix(5).map { $0.getDepth() }, [0, 1, 1, 1, 0])

            XCTAssertEqual(completions[0].getCompletionMin(), 0.02127659574468085)
            XCTAssertEqual(completions[0].getCompletionMax(), 0.19148936170212766)

            let z = try XCTUnwrap(completions.first { $0.getName() == "\(Self.galleryPrefix).z" })
            XCTAssertEqual(z.getDepth(), 0)
            XCTAssertEqual(z.getCompletionMin(), 0.8297872340425532)
            XCTAssertEqual(z.getCompletionMax(), 1.0)

            let balcony = try XCTUnwrap(completions.first { $0.getName() == "\(Self.galleryPrefix).z.working.shots.greenhouse.balcony" })
            XCTAssertEqual(balcony.getDepth(), 2)
            XCTAssertEqual(balcony.getCompletionMin(), 0.8936170212765957)
            XCTAssertEqual(balcony.getCompletionMax(), 0.8936170212765957)

            XCTAssertEqual(completions.last?.getName(), "\(Self.galleryPrefix).z.working.shots.where.i.was.standing")
            XCTAssertEqual(completions.last?.getCompletionMax(), 1.0)

            // The inputs are lowercased.
            let uppercased = try CRUD.readGalleryCompletionRanges(
                for: dbConnection,
                tool: Self.tool.uppercased(),
                tab: Self.tab.uppercased(),
                map: Self.map.uppercased(),
                game: Self.game.uppercased()
            )
            XCTAssertEqual(uppercased.map { $0.getName() }, completions.map { $0.getName() })

            return .rollback
        }
    }


    func testReadMaxDepthOfGalleryForTool() throws {
        try DBMSMockProvider.transaction { dbConnection in
            XCTAssertEqual(
                try CRUD.readMaxDepthOfGalleryForTool(for: dbConnection, game: Self.game, map: Self.map, tab: Self.tab, tool: Self.tool),
                3
            )

            // A tool with one gallery.
            XCTAssertEqual(
                try CRUD.readMaxDepthOfGalleryForTool(
                    for: dbConnection,
                    game: "advanced warfare",
                    map: "carrier",
                    tab: "music",
                    tool: "aw.carrier.music.mars.the.bringer.of.war.tool.name"
                ),
                0
            )

            // A tool with several galleries and no subgallery.
            XCTAssertEqual(
                try CRUD.readMaxDepthOfGalleryForTool(
                    for: dbConnection,
                    game: "advanced warfare",
                    map: "infection",
                    tab: "easter egg",
                    tool: "aw.infection.easter.egg.infected.meat.tool.name"
                ),
                1
            )

            // A tool without galleries.
            XCTAssertNil(
                try CRUD.readMaxDepthOfGalleryForTool(
                    for: dbConnection,
                    game: "black ops",
                    map: "call of the dead",
                    tab: "easter egg",
                    tool: "bo.cotd.easter.egg.lighthouse.dials.tool.name"
                )
            )

            return .rollback
        }
    }


    func testReadGalleryNestingDepth() throws {
        try DBMSMockProvider.transaction { dbConnection in
            func depth(_ gallery: String) throws -> Int? {
                try CRUD.readGalleryNestingDepth(
                    for: dbConnection, game: Self.game, map: Self.map, tab: Self.tab, tool: Self.tool, gallery: gallery
                )
            }

            XCTAssertEqual(try depth("\(Self.galleryPrefix).z"), 0)
            XCTAssertEqual(try depth("\(Self.galleryPrefix).z.fuses"), 1)
            XCTAssertEqual(try depth("\(Self.galleryPrefix).z.working.shots.greenhouse.balcony"), 2)
            XCTAssertNil(try depth("\(Self.galleryPrefix).no.such.gallery"))

            // The inputs are not lowercased.
            XCTAssertNil(try depth("\(Self.galleryPrefix).z.fuses".uppercased()))

            return .rollback
        }
    }


    func testReadMaxDepthOfSubgalleryRootedInGallery() throws {
        try DBMSMockProvider.transaction { dbConnection in
            func maxDepth(_ master: String) throws -> Int? {
                try CRUD.readMaxDepthOfSubgalleryRootedInGallery(
                    for: dbConnection, master: master, game: Self.game, map: Self.map, tab: Self.tab, tool: Self.tool
                )
            }

            XCTAssertEqual(try maxDepth("\(Self.galleryPrefix).z"), 2)
            XCTAssertEqual(try maxDepth("\(Self.galleryPrefix).z.working.shots"), 1)
            XCTAssertEqual(try maxDepth("\(Self.galleryPrefix).assembly.kit"), 1)
            XCTAssertEqual(try maxDepth("\(Self.galleryPrefix).z.fuses"), 0)
            XCTAssertNil(try maxDepth("\(Self.galleryPrefix).no.such.gallery"))

            return .rollback
        }
    }


    func testReadSubgalleryTree() throws {
        try DBMSMockProvider.transaction { dbConnection in
            let tree = try CRUD.readSubgalleryTree(
                for: dbConnection,
                master: "\(Self.galleryPrefix).z",
                game: Self.game,
                map: Self.map,
                tab: Self.tab,
                tool: Self.tool
            )

            XCTAssertEqual(
                tree.map { $0.getName() },
                [
                    "\(Self.galleryPrefix).z",
                    "\(Self.galleryPrefix).z.fuses",
                    "\(Self.galleryPrefix).z.working.shots",
                    "\(Self.galleryPrefix).z.working.shots.greenhouse.balcony",
                    "\(Self.galleryPrefix).z.working.shots.operations.rushmore",
                    "\(Self.galleryPrefix).z.working.shots.where.i.was.standing",
                    "\(Self.galleryPrefix).z.working.shots.yellow.house"
                ]
            )
            XCTAssertEqual(tree.map { $0.getPosition() }, [5, 0, 1, 0, 1, 3, 2])
            XCTAssertEqual(tree.map { $0.getAssetsImageName() }, tree.map { "\($0.getName()).icon" })
            XCTAssertTrue(tree.allSatisfy {
                $0.getTool() == Self.tool && $0.getTab() == Self.tab && $0.getMap() == Self.map && $0.getGame() == Self.game
            })

            // The inputs are lowercased.
            let uppercased = try CRUD.readSubgalleryTree(
                for: dbConnection,
                master: "\(Self.galleryPrefix).z".uppercased(),
                game: Self.game.uppercased(),
                map: Self.map.uppercased(),
                tab: Self.tab.uppercased(),
                tool: Self.tool.uppercased()
            )
            XCTAssertEqual(uppercased.map { $0.getName() }, tree.map { $0.getName() })

            return .rollback
        }
    }


    /// A value that holds quotes, or that is the name of a column, matches only the rows that hold that value.
    /// Before the migration the first kind failed the statement and the second matched every row.
    func testAdversarialInputsAreComparedAsValues() throws {
        try DBMSMockProvider.transaction { dbConnection in
            let gallery = "\(Self.galleryPrefix).z"

            for value in Self.adversarialValues {
                XCTAssertTrue(try CRUD.readSubmapsTree(for: dbConnection, master: value, game: "black ops 3").isEmpty, value)
                XCTAssertTrue(try CRUD.readSubmapsTree(for: dbConnection, master: "zombies chronicles", game: value).isEmpty, value)

                XCTAssertTrue(
                    try CRUD.readGalleryCompletionRanges(for: dbConnection, tool: value, tab: Self.tab, map: Self.map, game: Self.game).isEmpty,
                    value
                )
                XCTAssertTrue(
                    try CRUD.readGalleryCompletionRanges(for: dbConnection, tool: Self.tool, tab: Self.tab, map: Self.map, game: value).isEmpty,
                    value
                )

                XCTAssertNil(
                    try CRUD.readMaxDepthOfGalleryForTool(for: dbConnection, game: Self.game, map: Self.map, tab: Self.tab, tool: value),
                    value
                )
                XCTAssertNil(
                    try CRUD.readMaxDepthOfGalleryForTool(for: dbConnection, game: value, map: Self.map, tab: Self.tab, tool: Self.tool),
                    value
                )

                XCTAssertNil(
                    try CRUD.readGalleryNestingDepth(
                        for: dbConnection, game: Self.game, map: Self.map, tab: Self.tab, tool: Self.tool, gallery: value
                    ),
                    value
                )
                XCTAssertNil(
                    try CRUD.readGalleryNestingDepth(
                        for: dbConnection, game: Self.game, map: Self.map, tab: value, tool: Self.tool, gallery: gallery
                    ),
                    value
                )

                XCTAssertNil(
                    try CRUD.readMaxDepthOfSubgalleryRootedInGallery(
                        for: dbConnection, master: value, game: Self.game, map: Self.map, tab: Self.tab, tool: Self.tool
                    ),
                    value
                )
                XCTAssertNil(
                    try CRUD.readMaxDepthOfSubgalleryRootedInGallery(
                        for: dbConnection, master: gallery, game: Self.game, map: value, tab: Self.tab, tool: Self.tool
                    ),
                    value
                )

                XCTAssertTrue(
                    try CRUD.readSubgalleryTree(
                        for: dbConnection, master: value, game: Self.game, map: Self.map, tab: Self.tab, tool: Self.tool
                    ).isEmpty,
                    value
                )
                XCTAssertTrue(
                    try CRUD.readSubgalleryTree(
                        for: dbConnection, master: gallery, game: Self.game, map: Self.map, tab: Self.tab, tool: value
                    ).isEmpty,
                    value
                )
            }

            return .rollback
        }
    }
}
