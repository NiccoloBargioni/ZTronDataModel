import Foundation
import XCTest
import SQLite
@testable import ZTronDataModel

/// `CRUD.readGalleryCompletionRanges`, with and without a root gallery.
///
/// A small hand-built tool pins the exact ranges. On `Tests/Dump/ztron_dump.sqlite3`, every tool and every gallery as root
/// are checked against `reference(...)`, an independent implementation of the definition: master medias (no variant) in
/// depth-first order by `position`, media `i` of `N` at progress `i / N`, each gallery spanning the medias of its subtree.
final class GalleryCompletionTests: XCTestCase {

    // MARK: - Hand-built tool

    /// tool:
    ///
    ///     a (0)            a1x, a1y in a1; a2x in a2
    ///       a1 (0)
    ///       a2 (1)
    ///     b (1)            b1, b2, b3, plus b1zoom, a variant of b1 (not a master media)
    ///     c (2)            no medias
    ///
    /// tool2 has a gallery named `a` too, with medias of its own, which must never count for tool.
    ///
    /// Master medias of tool in order: a1x, a1y, a2x, b1, b2, b3.
    private func withHandBuiltTool(_ body: (Connection) throws -> Void) throws {
        try TemporaryDBMSProvider.withFreshDatabase { _ in
            try TemporaryDBMSProvider.make()
            let db = try TemporaryDBMSProvider.openDB(caller: #function)

            try db.execute("""
                INSERT INTO STUDIO (name, position) VALUES ('studio', 0);
                INSERT INTO GAME (name, position, studio) VALUES ('game', 0, 'studio');
                INSERT INTO MAP (name, position, game) VALUES ('map', 0, 'game');
                INSERT INTO TAB (name, position, rating, game, map) VALUES ('tab', 0, 0, 'game', 'map');
                INSERT INTO TOOL (name, position, assetsImageName, isSolver, tab, game, map) VALUES
                    ('tool', 0, 'asset', 0, 'tab', 'game', 'map'),
                    ('tool2', 1, 'asset', 0, 'tab', 'game', 'map');
            """)

            for (name, position, tool) in [
                ("a", 0, "tool"), ("a1", 0, "tool"), ("a2", 1, "tool"), ("b", 1, "tool"), ("c", 2, "tool"), ("a", 0, "tool2"),
            ] {
                try db.run(
                    "INSERT INTO GALLERY (name, position, assetsImageName, game, map, tab, tool) VALUES (?, ?, NULL, 'game', 'map', 'tab', ?)",
                    name, position, tool
                )
            }
            for (master, slave) in [("a", "a1"), ("a", "a2")] {
                try db.run(
                    "INSERT INTO HAS_SUBGALLERY (master, slave, game, map, tab, tool) VALUES (?, ?, 'game', 'map', 'tab', 'tool')",
                    master, slave
                )
            }

            // Inserted out of position order, so that the order has to come from `position`.
            for (name, position, gallery, tool) in [
                ("a1y", 1, "a1", "tool"), ("a1x", 0, "a1", "tool"), ("a2x", 0, "a2", "tool"),
                ("b3", 2, "b", "tool"), ("b1", 0, "b", "tool"), ("b2", 1, "b", "tool"), ("b1zoom", 3, "b", "tool"),
                ("other1", 0, "a", "tool2"), ("other2", 1, "a", "tool2"),
            ] {
                try Self.insertMedia(name, position: position, gallery: gallery, tool: tool, in: db)
            }
            try db.run(
                """
                INSERT INTO IMAGE_VARIANT (master, slave, variant, bottomBarIcon, goBackBottombarIcon, boundingFrameOriginX,
                    boundingFrameoriginY, boundingFrameWidth, boundingFrameHeight, gallery, tab, tool, map, game)
                VALUES ('b1', 'b1zoom', 'zoom', 'icon', NULL, NULL, NULL, NULL, NULL, 'b', 'tab', 'tool', 'map', 'game')
                """
            )

            try body(db)
        }
    }


    func testWithoutRootEveryGalleryOfTheToolIsMappedOnTheToolsMedias() throws {
        try self.withHandBuiltTool { db in
            XCTAssertEqual(
                try Self.ranges(in: db, tool: "tool", root: nil),
                [
                    Range("a", 0, 1.0 / 6.0, 3.0 / 6.0),
                    Range("a1", 1, 1.0 / 6.0, 2.0 / 6.0),
                    Range("a2", 1, 3.0 / 6.0, 3.0 / 6.0),
                    Range("b", 0, 4.0 / 6.0, 6.0 / 6.0),
                    Range("c", 0, nil, nil),
                ]
            )
        }
    }


    func testRootGalleryIsMappedOnItsOwnSubtree() throws {
        try self.withHandBuiltTool { db in
            // Three medias under a: a spans the whole scale, and its subgalleries split it.
            XCTAssertEqual(
                try Self.ranges(in: db, tool: "tool", root: "a"),
                [
                    Range("a", 0, 1.0 / 3.0, 1.0),
                    Range("a1", 1, 1.0 / 3.0, 2.0 / 3.0),
                    Range("a2", 1, 1.0, 1.0),
                ]
            )

            // A subgallery as root: depth 0, and nothing of its parent or siblings.
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "a1"), [Range("a1", 0, 1.0 / 2.0, 1.0)])

            // A leaf with a variant: the variant is no master media, so N = 3.
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "b"), [Range("b", 0, 1.0 / 3.0, 1.0)])

            // A gallery with no medias.
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "c"), [Range("c", 0, nil, nil)])

            // The name is matched like the other arguments, lowercased.
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "A1"), [Range("a1", 0, 1.0 / 2.0, 1.0)])
        }
    }


    func testRootGalleryIsLookedUpInTheGivenToolOnly() throws {
        try self.withHandBuiltTool { db in
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "missing"), [])

            // tool2's `a` has two medias of its own and no subgalleries.
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool2", root: "a"), [Range("a", 0, 1.0 / 2.0, 1.0)])
            // a1 belongs to tool, not to tool2.
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool2", root: "a1"), [])
        }
    }


    /// No constraint forbids a cycle of master links. Without a root its galleries are unreachable, as before; as a root,
    /// the walk must end instead of recursing forever.
    func testRootGalleryOnACycleOfMasterLinks() throws {
        try self.withHandBuiltTool { db in
            for (name, position) in [("x", 3), ("y", 0)] {
                try db.run(
                    "INSERT INTO GALLERY (name, position, assetsImageName, game, map, tab, tool) VALUES (?, ?, NULL, 'game', 'map', 'tab', 'tool')",
                    name, position
                )
            }
            for (master, slave) in [("x", "y"), ("y", "x")] {
                try db.run(
                    "INSERT INTO HAS_SUBGALLERY (master, slave, game, map, tab, tool) VALUES (?, ?, 'game', 'map', 'tab', 'tool')",
                    master, slave
                )
            }

            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: nil).map(\.name), ["a", "a1", "a2", "b", "c"])
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "x"), [Range("x", 0, nil, nil), Range("y", 1, nil, nil)])
            XCTAssertEqual(try Self.ranges(in: db, tool: "tool", root: "y"), [Range("y", 0, nil, nil), Range("x", 1, nil, nil)])
        }
    }


    // MARK: - Production dump

    /// Without a root, the result is today's: checked on every tool of the dump.
    func testWithoutRootMatchesTheReferenceOnEveryToolOfTheDump() throws {
        let db = try Self.dump()
        let tools = try Self.tools(in: db)
        XCTAssertGreaterThan(tools.count, 300)

        var galleriesChecked = 0
        for tool in tools {
            let expected = try Self.reference(in: db, tool, root: nil)
            XCTAssertEqual(try Self.ranges(in: db, tool, root: nil), expected, "\(tool)")
            galleriesChecked += expected.count
        }

        XCTAssertEqual(galleriesChecked, try Self.count("SELECT COUNT(*) FROM GALLERY", in: db))
    }


    /// Every gallery of the dump as root: its subtree only, depth 0, and its own range spans the whole scale.
    func testEveryGalleryOfTheDumpAsRootMatchesTheReference() throws {
        let db = try Self.dump()
        let galleries = try Self.rawRows("SELECT name, tool, tab, map, game FROM GALLERY ORDER BY 2, 1", in: db)
        XCTAssertGreaterThan(galleries.count, 600)

        var withMedias = 0
        for row in galleries {
            let tool = Tool(name: row[1], tab: row[2], map: row[3], game: row[4])
            let actual = try Self.ranges(in: db, tool, root: row[0])
            XCTAssertEqual(actual, try Self.reference(in: db, tool, root: row[0]), "\(tool) / \(row[0])")

            guard let rootRange = actual.first else {
                XCTFail("\(tool) / \(row[0]): no row for the root")
                continue
            }
            XCTAssertEqual(rootRange.name, row[0])
            XCTAssertEqual(rootRange.depth, 0)
            XCTAssertEqual(actual.filter { $0.depth == 0 }.count, 1, "\(row[0]) should be the only root")

            if let min = rootRange.min, let max = rootRange.max {
                let mediaCount = (1.0 / min).rounded()
                XCTAssertEqual(min, 1.0 / mediaCount, "\(row[0])")
                XCTAssertEqual(max, 1.0, "\(row[0])")
                withMedias += 1
            }
        }

        XCTAssertGreaterThan(withMedias, 500)
    }


    /// The root's subtree comes out as the same slice of the tool, in the same order with the same relative depths, and
    /// its ranges are the tool's rescaled: media `k` of the tool, `offset + j`, is media `j` of the subtree.
    func testRootRangesAreTheToolRangesOfTheSubtreeRescaled() throws {
        let db = try Self.dump()
        var subtreesChecked = 0

        for tool in try Self.tools(in: db) {
            let whole = try Self.ranges(in: db, tool, root: nil)
            // The tool's first media is at 1/N.
            guard let firstMedia = whole.compactMap(\.min).min() else { continue }
            let toolN = (1.0 / firstMedia).rounded()

            for (index, root) in whole.enumerated() {
                let slice = [root] + whole[(index + 1)...].prefix { $0.depth > root.depth }
                let rooted = try Self.ranges(in: db, tool, root: root.name)

                XCTAssertEqual(rooted.map(\.name), slice.map(\.name), "\(tool) / \(root.name)")
                XCTAssertEqual(rooted.map(\.depth), slice.map { $0.depth - root.depth }, "\(tool) / \(root.name)")

                guard let rootMin = root.min, let rootMax = root.max else { continue }
                let offset = (rootMin * toolN).rounded() - 1
                let subtreeN = (rootMax * toolN).rounded() - offset

                for (inTool, inSubtree) in zip(slice, rooted) {
                    XCTAssertEqual(inTool.min.map { ($0 * toolN).rounded() - offset }, inSubtree.min.map { ($0 * subtreeN).rounded() })
                    XCTAssertEqual(inTool.max.map { ($0 * toolN).rounded() - offset }, inSubtree.max.map { ($0 * subtreeN).rounded() })
                }
                subtreesChecked += 1
            }
        }

        XCTAssertGreaterThan(subtreesChecked, 500)
    }


    // MARK: - Reference implementation

    private struct Tool: CustomStringConvertible {
        let name: String, tab: String, map: String, game: String
        var description: String { "\(game)/\(map)/\(tab)/\(name)" }
    }


    private struct Range: Equatable, CustomStringConvertible {
        let name: String
        let depth: Int
        let min: Double?
        let max: Double?

        init(_ name: String, _ depth: Int, _ min: Double?, _ max: Double?) {
            self.name = name
            self.depth = depth
            self.min = min
            self.max = max
        }

        var description: String { "\(name)@\(depth)[\(min.map { "\($0)" } ?? "nil"), \(max.map { "\($0)" } ?? "nil")]" }
    }


    /// The ranges by the definition, computed in Swift from the raw rows.
    private static func reference(in db: Connection, _ tool: Tool, root: String?) throws -> [Range] {
        let owner: [Binding?] = [tool.name, tool.tab, tool.map, tool.game]
        let inTool = "tool = ? AND tab = ? AND map = ? AND game = ?"

        var positionOf: [String: Int] = [:]
        for row in try Self.rawRows("SELECT name, position FROM GALLERY WHERE \(inTool)", in: db, owner) {
            positionOf[row[0]] = Int(row[1])!
        }

        var childrenOf: [String: [String]] = [:]
        var hasMaster: Set<String> = []
        for row in try Self.rawRows("SELECT master, slave FROM HAS_SUBGALLERY WHERE \(inTool)", in: db, owner) {
            childrenOf[row[0], default: []].append(row[1])
            hasMaster.insert(row[1])
        }

        var mediaPositionsOf: [String: [Int]] = [:]
        let masterMedias = """
            SELECT M.gallery, M.position FROM VISUAL_MEDIA M
            WHERE M.tool = ? AND M.tab = ? AND M.map = ? AND M.game = ? AND NOT EXISTS (
                SELECT 1 FROM IMAGE_VARIANT V
                WHERE V.slave = M.name AND V.gallery = M.gallery AND V.tool = M.tool AND V.tab = M.tab AND V.map = M.map AND V.game = M.game
            )
            """
        for row in try Self.rawRows(masterMedias, in: db, owner) {
            mediaPositionsOf[row[0], default: []].append(Int(row[1])!)
        }

        func key(_ position: Int) -> String { String(format: "%08d", position) }

        var galleries: [(sortKey: String, name: String, depth: Int)] = []
        var medias: [(gallerySortKey: String, sortKey: String)] = []

        func walk(_ gallery: String, sortKey: String, depth: Int) {
            galleries.append((sortKey, gallery, depth))
            for position in mediaPositionsOf[gallery] ?? [] {
                medias.append((sortKey, sortKey + "." + key(position)))
            }
            for child in childrenOf[gallery] ?? [] where child != root {
                walk(child, sortKey: sortKey + "." + key(positionOf[child]!), depth: depth + 1)
            }
        }

        let roots = root.map { name in positionOf[name] == nil ? [] : [name] }
            ?? positionOf.keys.filter { !hasMaster.contains($0) }
        for gallery in roots {
            walk(gallery, sortKey: key(positionOf[gallery]!), depth: 0)
        }

        medias.sort { $0.sortKey < $1.sortKey }
        let mediaCount = Double(medias.count)

        return galleries.sorted { $0.sortKey < $1.sortKey }.map { gallery in
            let numbers = medias.indices.filter { index in
                medias[index].gallerySortKey == gallery.sortKey || medias[index].gallerySortKey.hasPrefix(gallery.sortKey + ".")
            }
            return Range(
                gallery.name,
                gallery.depth,
                numbers.min().map { Double($0 + 1) / mediaCount },
                numbers.max().map { Double($0 + 1) / mediaCount }
            )
        }
    }


    // MARK: - Helpers

    private static func ranges(in db: Connection, tool: String, root: String?) throws -> [Range] {
        try Self.ranges(in: db, Tool(name: tool, tab: "tab", map: "map", game: "game"), root: root)
    }


    private static func ranges(in db: Connection, _ tool: Tool, root: String?) throws -> [Range] {
        try CRUD.readGalleryCompletionRanges(
            for: db, tool: tool.name, tab: tool.tab, map: tool.map, game: tool.game, gallery: root
        ).map { Range($0.getName(), $0.getDepth(), $0.getCompletionMin(), $0.getCompletionMax()) }
    }


    /// A read-only connection of its own to the dump, so that nothing here can write to it.
    private static func dump() throws -> Connection {
        guard let path = DBMSMockProvider.getDBPath() else {
            throw XCTSkip("Could not find ztron_dump.sqlite3 in the test bundle.")
        }
        return try Connection(path, readonly: true)
    }


    private static func tools(in db: Connection) throws -> [Tool] {
        try Self.rawRows("SELECT DISTINCT tool, tab, map, game FROM GALLERY ORDER BY 4, 3, 2, 1", in: db).map {
            Tool(name: $0[0], tab: $0[1], map: $0[2], game: $0[3])
        }
    }


    private static func insertMedia(_ name: String, position: Int, gallery: String, tool: String, in db: Connection) throws {
        try db.run(
            """
            INSERT INTO VISUAL_MEDIA (type, extension, name, description, position, searchLabel, gallery, tab, tool, map, game)
            VALUES ('image', NULL, ?, 'description', ?, NULL, ?, 'tab', ?, 'map', 'game')
            """,
            name, position, gallery, tool
        )
    }


    private static func count(_ query: String, in db: Connection, _ bindings: Binding?...) throws -> Int {
        Int(try Self.rawRows(query, in: db, bindings)[0][0])!
    }


    private static func rawRows(_ query: String, in db: Connection, _ bindings: [Binding?] = []) throws -> [[String]] {
        try db.prepare(query, bindings).map { row in
            row.map { value in value.map { "\($0)" } ?? "NULL" }
        }
    }
}
