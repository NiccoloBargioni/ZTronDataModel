# Plan: fork SQLite.swift and close the gaps that keep ZTronDataModel on the raw SQLite3 C API

Target executor: Claude Opus 5.5 running with Ultracode (multi-agent workflow).
Author of this plan: generated from an audit of `ZTronDataModel` and of the SQLite.swift
sources resolved by this package (upstream `master`, commit `fa0763a`, 2026-10-25).

---

## 0. Why

`ZTronDataModel` already uses SQLite.swift's typed DSL for ~95% of its CRUD code. The
remaining raw `sqlite3_*` usage exists only because the library lacks six things:

| # | Gap in SQLite.swift | Where ZTron is forced to raw SQL |
|---|---|---|
| G1 | `TableBuilder.primaryKey` caps at 4 columns, composite `foreignKey` at 3 | all 14 `Tables/*.swift` (PKs of 5, FKs of 4 to 8 columns) |
| G2 | No `CREATE TRIGGER` / `RAISE()` / `NEW` / `OLD` support | all 13 `Tables/Triggers/**/*.swift` |
| G3 | Window functions take only `ORDER BY`; no `PARTITION BY`, no aggregate-over-window (`COUNT(*) OVER ()`) | `readGalleryCompletionRanges` in `DBMS.CRUD + READ.swift` |
| G4 | No `CASE WHEN ... END` / `iif()` expression builder | `toggleOutlineActive`, `toggleBoundingCircleActive` in `DBMS.CRUD + UPDATE.swift` and trigger bodies |
| G5 | No row-value / tuple `IN (SELECT ...)` | `cascade_master_delete_*` triggers |
| G6 | No `recursive_triggers` pragma accessor, no `printf()` wrapper | `DBMSService + openDB.swift`, `readGalleryCompletionRanges` |

Everything else ZTron needs already exists upstream: recursive CTEs (`Query+with.swift`),
`union(all:)`, `CREATE VIEW` (`Table.create(_ query:)`), `transaction(.exclusive)`,
`changes`, `prepare(String, bindings)`, `execute(String)`.

Once G1 to G6 land, the C API path (`openSQLite3DB`, `performSQLStatement`,
`performCountStatement`, `OpaquePointer` in `DBTableCreator` and `DBMSService`,
the six hand-rolled readers) can be deleted from ZTronDataModel.

---

## 1. Ground rules for every agent

1. **Fork, do not vendor.** Work happens in a git fork of `stephencelis/SQLite.swift`.
   ZTronDataModel consumes it as a normal SwiftPM dependency pinned to a revision.
2. **Source compatible.** Nothing public that exists upstream may change signature or
   behaviour. New API is additive. Existing upstream tests must keep passing untouched.
3. **Swift 6 strict concurrency.** The package builds with `swiftLanguageModes: [.v6]`.
   New types must be `Sendable` where the surrounding types are.
4. **No new dependencies.** No changes to `Package.swift` traits, products or deps.
5. **All traits still compile.** At minimum verify `SystemSQLite` (default on macOS) and
   `SQLiteSwiftCSQLite`. Do not break the `SQLCipher` or Android conditional paths.
6. **Tests in the upstream style.** Use `Tests/SQLiteTests/TestHelpers.swift`
   (`assertSQL`, `db`, fixtures). Unit tests assert the generated SQL string; integration
   tests run it against an in-memory connection.
7. **One work package per agent, one worktree per agent.** An agent edits only the files
   listed in its package. Cross-package needs are resolved by the integrator, not by
   reaching into another package's files.
8. **Lint.** Run the repository's SwiftLint configuration (`.swiftlint.yml` at the fork
   root) before declaring done. Zero new warnings.
9. **Upstreamable.** Each package ends as one squashed commit with a CHANGELOG entry and
   a Documentation snippet, so it can later be opened as an upstream PR.

---

## 2. Phase A: fork setup (1 agent, sequential, blocks everything)

1. Fork `https://github.com/stephencelis/SQLite.swift` to the user's GitHub account.
2. Clone, add `upstream` remote, create branch `ztron/extensions` from current `master`.
   Record the base SHA in this file under "Base commit".
3. Baseline: run the test suite and record pass count.
   ```sh
   swift test 2>&1 | tail -n 5
   xcodebuild test -scheme "SQLite iOS" -destination 'platform=iOS Simulator,name=iPhone 16' | tail -n 20
   ```
4. Create the per-package branches off `ztron/extensions`:
   `ztron/g1-composite-keys`, `ztron/g2-triggers`, `ztron/g3-window-spec`,
   `ztron/g4-case`, `ztron/g5-row-values`, `ztron/g6-pragmas-printf`.
5. Point ZTronDataModel at the fork for later phases. In `ZTronDataModel/Package.swift`
   replace the `branch: "master"` dependency with the fork URL and `branch: "ztron/extensions"`
   for development; switch to `revision:` before merging to ZTron `main`.

Deliverable: fork URL, base SHA, baseline numbers appended to the "Log" section below.

---

## 3. Phase B: library work packages (6 agents in parallel, isolated worktrees)

Each package lists: files it may touch, the API to add, the SQL it must produce, and the
tests that prove it. Signatures are proposals; agents may refine names but must keep the
shape.

### G1. Arbitrary-arity composite keys

**Files:** `Sources/SQLite/Typed/Schema.swift`, `Tests/SQLiteTests/Typed/SchemaTests.swift`.

**Add to `TableBuilder`:**
```swift
public func primaryKey(_ columns: [Expressible])
public func primaryKey(_ columns: Expressible...)          // 5+ columns
public func foreignKey(_ columns: [Expressible],
                       references table: QueryType, _ other: [Expressible],
                       update: Dependency? = nil, delete: Dependency? = nil)
```
The existing `fileprivate func primaryKey(_ composite: [Expressible])` becomes the public
array entry point. `foreignKey` with arrays must `precondition(columns.count == other.count)`
and reuse the existing `fileprivate foreignKey(_:_:_:_:)` with `", ".join(...)`.

Also add 4-tuple overloads of `foreignKey` for symmetry with `primaryKey`.

**Expected SQL (test with `assertSQL`):**
```sql
CREATE TABLE "GALLERY" ("name" TEXT NOT NULL, ..., PRIMARY KEY ("name", "tool", "tab", "map", "game"), FOREIGN KEY ("tool", "tab", "map", "game") REFERENCES "TOOL" ("name", "tab", "map", "game") ON UPDATE CASCADE ON DELETE CASCADE)
```
Also an integration test: create two tables with a 5-column FK on an in-memory db with
`foreignKeys = true`, insert a violating row, expect `SQLITE_CONSTRAINT`.

### G2. Triggers

**Files:** new `Sources/SQLite/Typed/Trigger.swift`, new
`Tests/SQLiteTests/Typed/TriggerTests.swift`, one paragraph in `Documentation/Index.md`.

**Model:**
```swift
public enum TriggerTiming: String, Sendable { case before = "BEFORE", after = "AFTER", insteadOf = "INSTEAD OF" }
public enum TriggerEvent: Sendable { case insert, delete, update(of: [Expressible] = []) }
public enum RaiseAction: String, Sendable { case ignore = "IGNORE", rollback = "ROLLBACK", abort = "ABORT", fail = "FAIL" }

/// Pseudo-tables usable inside trigger bodies and WHEN clauses.
public let NEW = Table("NEW")
public let OLD = Table("OLD")

/// `RAISE(ABORT, 'message')` usable as a statement (`SELECT RAISE(...)`) or inside CASE.
public func raise(_ action: RaiseAction, _ message: String) -> Expression<Void>

/// Any statement allowed in a trigger body.
public protocol TriggerStatement: Expressible {}
extension Insert: TriggerStatement {}
extension Update: TriggerStatement {}
extension Delete: TriggerStatement {}
extension Select: TriggerStatement {}     // e.g. Table.select(raise(.abort, "x")) without FROM is NOT valid; see helper below

/// `SELECT RAISE(action, msg) WHERE <condition>;` helper that needs no FROM table.
public func raiseWhen(_ condition: Expression<Bool>, _ action: RaiseAction, _ message: String) -> some TriggerStatement

extension Table {
    public func createTrigger(_ name: String,
                              temporary: Bool = false, ifNotExists: Bool = false,
                              _ timing: TriggerTiming, _ event: TriggerEvent,
                              when: Expression<Bool>? = nil,
                              @TriggerBodyBuilder body: () -> [any TriggerStatement]) -> String
    public func dropTrigger(_ name: String, ifExists: Bool = false) -> String
}
extension View { /* same two, INSTEAD OF only */ }
```
`FOR EACH ROW` is always emitted (SQLite only supports row triggers). `NEW` and `OLD`
work through the existing `Table` namespace subscript, so `NEW[col]` renders `"NEW"."col"`.
`WHEN` may contain `exists` subqueries, which the existing `QueryType.exists` already
builds.

**Expected SQL:**
```sql
CREATE TRIGGER IF NOT EXISTS "forbid_label_on_video" BEFORE INSERT ON "LABEL" FOR EACH ROW WHEN EXISTS (SELECT * FROM "VISUAL_MEDIA" WHERE ("VISUAL_MEDIA"."type" = 'video' AND "VISUAL_MEDIA"."name" = "NEW"."image")) BEGIN SELECT RAISE(ABORT, 'cannot attach a label to a video'); END
```
Strings inside `RAISE` must be escaped by the library's quoting (single quotes doubled),
never interpolated raw.

**Tests:** `assertSQL` for each timing/event combination, `UPDATE OF col1, col2`,
`INSTEAD OF` on a view, `WHEN` with `exists`, multi-statement bodies. Integration:
create trigger on in-memory db, insert violating row, assert the thrown
`Result.error` message equals the RAISE text; assert `dropTrigger` removes it from
`sqlite_master`.

### G3. Window specification (PARTITION BY, frames, aggregates over windows)

**Files:** `Sources/SQLite/Typed/WindowFunctions.swift`,
`Tests/SQLiteTests/Typed/WindowFunctionsTests.swift`.

**Add:**
```swift
public struct WindowSpec: Sendable, Expressible {
    public init(partitionBy: [Expressible] = [], orderBy: [Expressible] = [], frame: WindowFrame? = nil)
    // renders "PARTITION BY a, b ORDER BY c ROWS BETWEEN ..." or empty string for `OVER ()`
}
public struct WindowFrame: Sendable { /* rows/range/groups, unbounded/current/n preceding/following */ }

extension ExpressionType where UnderlyingType: Value {
    /// `<self> OVER (<spec>)`, for aggregate expressions such as count(*), sum, avg, min, max
    public func over(_ spec: WindowSpec = WindowSpec()) -> Expression<UnderlyingType>
}
// Overloads of existing free functions that accept a spec:
public func rowNumber(_ spec: WindowSpec) -> Expression<Int>
public func rank(_ spec: WindowSpec) -> Expression<Int>
// ... denseRank, percentRank, cumeDist, ntile, and the lag/lead/firstValue/lastValue/value instance methods
```
Keep every existing `orderBy`-only signature; implement them by delegating to the spec
variant. Replace the `private enum WindowFunction.over(...)` string building with a
single path that renders a `WindowSpec`.

**Expected SQL:**
```sql
count(*) OVER ()
row_number() OVER (PARTITION BY "gallery" ORDER BY "position")
sum("x") OVER (ORDER BY "d" ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
```
Integration test: a table with 6 rows and 2 partitions, check `rowNumber` and
`count(*).over()` values returned by `prepare`.

### G4. CASE and iif

**Files:** new `Sources/SQLite/Typed/CaseExpression.swift`,
new `Tests/SQLiteTests/Typed/CaseExpressionTests.swift`.

**Add:**
```swift
/// Searched CASE
public func caseWhen<T: Value>(_ condition: Expression<Bool>, then: Expression<T>) -> CaseBuilder<T>
public func caseWhen<T: Value>(_ condition: Expression<Bool>, then: T) -> CaseBuilder<T>
public struct CaseBuilder<T: Value>: Sendable {
    public func when(_ condition: Expression<Bool>, then: Expression<T>) -> CaseBuilder<T>
    public func when(_ condition: Expression<Bool>, then: T) -> CaseBuilder<T>
    public func `else`(_ value: Expression<T>) -> Expression<T>
    public func `else`(_ value: T) -> Expression<T>
    public var end: Expression<T?>          // no ELSE, result is nullable
}
/// Simple CASE: CASE <expr> WHEN v THEN r ... END
public func `case`<E: Value, T: Value>(_ subject: Expression<E>) -> SimpleCaseBuilder<E, T>
/// iif(cond, a, b)  (SQLite >= 3.32)
public func iif<T: Value>(_ condition: Expression<Bool>, _ then: Expression<T>, _ else: Expression<T>) -> Expression<T>
```
Nullable (`Expression<Bool?>`) condition overloads must exist too, matching how
`CoreFunctions.swift` handles optionals. `RAISE` from G2 must be usable as a `then`
branch: provide `then: Expression<Void>` overloads returning `Expression<Void>` so that
`SELECT CASE WHEN ... THEN RAISE(ABORT, '...') END;` can be a trigger statement. The
integrator wires that overload once both packages land; G4 ships the plain version.

**Expected SQL:**
```sql
CASE WHEN ("isActive" = 0) THEN 1 ELSE 0 END
CASE "type" WHEN 'image' THEN 1 WHEN 'video' THEN 2 END
iif(("x" > 1), 'big', 'small')
```
Bindings must flow through in the correct order (conditions interleaved with results).
Test with parameters in both `WHEN` and `THEN` positions.

### G5. Row values and tuple IN

**Files:** new `Sources/SQLite/Typed/RowValue.swift`, `Tests/SQLiteTests/Typed/RowValueTests.swift`.

**Add:**
```swift
public struct RowValue: Expressible, Sendable { public init(_ columns: [Expressible]); public init(_ columns: Expressible...) }
extension RowValue {
    public func `in`(_ query: QueryType) -> Expression<Bool>          // (a, b) IN (SELECT ...)
    public func `in`(_ rows: [RowValue]) -> Expression<Bool>          // (a, b) IN ((1, 2), (3, 4))
    public static func == (lhs: RowValue, rhs: RowValue) -> Expression<Bool>
    public static func == (lhs: RowValue, rhs: QueryType) -> Expression<Bool>  // (a, b) = (SELECT ...)
}
```
Precondition: the subquery's selected column count is not checkable at compile time;
document that SQLite reports the mismatch at prepare time.

**Expected SQL:**
```sql
("name", "tool") IN (SELECT "slave", "tool" FROM "HAS_SUBGALLERY" WHERE ("master" = "OLD"."name"))
```

### G6. Pragmas and printf

**Files:** `Sources/SQLite/Core/Connection+Pragmas.swift`,
`Sources/SQLite/Typed/CoreFunctions.swift`, matching tests under `Tests/SQLiteTests/Core`
and `Tests/SQLiteTests/Typed`.

**Add:**
```swift
public extension Connection {
    var recursiveTriggers: Bool { get set }     // PRAGMA recursive_triggers
    var synchronous: Synchronous { get set }    // OFF / NORMAL / FULL / EXTRA, if not already present
}
public func printf(_ format: String, _ args: Expressible...) -> Expression<String>
public func format(_ format: String, _ args: Expressible...) -> Expression<String>   // SQLite >= 3.38 alias
```
Follow the existing `getBoolPragma` / `setBoolPragma` helpers. `printf` must bind the
format string as a parameter, not interpolate it.

---

## 4. Phase C: adversarial review and integration (sequential after B)

1. **Per-package review agents (parallel, read-only).** For each of G1 to G6 one agent
   verifies: generated SQL matches the plan, bindings order is correct, strict
   concurrency compiles, no upstream test changed, lint clean. Output: list of concrete
   defects with file and line, or an explicit "no findings".
2. **Fix round.** Original package agents fix their own findings.
3. **Integrator (1 agent).** Merge G1 to G6 into `ztron/extensions` in the order
   G1, G6, G4, G5, G3, G2 (G2 depends on G4 for `CASE ... THEN RAISE` and on G5 for
   tuple IN in bodies). Add the G2+G4 bridge overload. Run the full suite on macOS and
   iOS Simulator, plus `swift build --traits SQLiteSwiftCSQLite`. Update `CHANGELOG.md`
   under an "Unreleased (ztron fork)" heading. Tag `ztron-extensions-0.1.0`.

Exit criteria for Phase C: upstream test count unchanged and green, new tests green,
tag pushed to the fork.

---

## 5. Phase D: migrate ZTronDataModel (3 agents in parallel, then 1 verifier)

Pin `ZTronDataModel/Package.swift` to the tag's revision first.

### D1. Schema and triggers
- `Protocols/DBTableCreator.swift`: `makeTable(for dbConnection: Connection)`; drop `import SQLite3`.
- Each `Tables/*.swift`: rebuild `CREATE TABLE` with `table.create(ifNotExists: true) { t in ... }`
  using G1 for the composite keys and `check:` for the range constraints.
- Each `Tables/Triggers/**`: rebuild with G2 (+G4, G5). Keep the same trigger names so
  existing databases created by the old code are unaffected.
- `DBMSService.make()`: open a `Connection`, `transaction(.exclusive)`, call creators.
- Delete `openSQLite3DB` (both overloads), `performSQLStatement`, `performCountStatement`,
  the `openSQLite3DB` requirement in the `DBMSService` protocol, and its mock in
  `Tests/.../Shared/DBMSMockProvider.swift`.
- **Schema equivalence gate (mandatory):** create a fresh database with the old code
  (from git `main`) and with the new code, dump `SELECT type, name, sql FROM sqlite_master
  ORDER BY type, name`, normalize whitespace and identifier quoting, and diff. Column
  order, constraint semantics, trigger names and bodies must be semantically identical.
  Differences in quoting style are acceptable; differences in behaviour are not.

### D2. Raw readers and counts
- `DBMS.CRUD + READ.swift`: rewrite `readSubmapsTree`, `readSubgalleryTree`,
  `readGalleryNestingDepth`, `readMaxDepthOfGalleryForTool`,
  `readMaxDepthOfSubgalleryRootedInGallery` with `Table.with(recursive: true, ...)` and
  typed row access. `readGalleryCompletionRanges` additionally uses G3 (`rowNumber`,
  `count(*).over()`) and G6 (`printf`). If a query is clearer as SQL text, it may stay
  text but must go through `connection.prepare(sql, bindings)` with `?` placeholders,
  never string interpolation of values.
- `DBMS.CRUD + COUNT.swift` `countOverlaysForImage`: three typed counts summed in Swift,
  or one `union(all:)` query; drop the CTE.
- `DBMS.CRUD + UPDATE.swift` toggles: `update(isActiveColumn <- !isActiveColumn)`,
  return `dbConnection.changes`.
- Remove every remaining `import SQLite3` in `Sources/`.

### D3. Connection setup
- `DBMSService + openDB.swift`: replace the two `run("PRAGMA ...")` calls with
  `foreignKeys = true` and `recursiveTriggers = true` (G6). Delete the SQLite3 overloads.
- `DBMSService.transaction`: keep behaviour, but implement with
  `dbConnection.transaction(.exclusive) { ... }` and map `.rollback` to a thrown
  sentinel so the library performs the rollback.

### D4. Verification (1 agent after D1 to D3)
- `grep -rn "sqlite3_\|OpaquePointer\|import SQLite3" Sources/` returns nothing.
- `grep -rn '= "\\(' Sources/` returns nothing (no interpolated values in SQL text).
- Full ZTronDataModel test suite passes against `Tests/Dump/ztron_dump.sqlite3`
  using `BuildProject` and `RunAllTests` from Xcode.
- Schema equivalence gate from D1 passes.
- `Package.swift` depends on the fork by `revision:`.

---

## 6. Ultracode orchestration sketch

```text
Phase "Setup"      : 1 agent      -> fork, branches, baseline            (Phase A)
Phase "Implement"  : 6 agents  || -> G1..G6, each in its own worktree     (Phase B)
Phase "Review"     : 6 agents  || -> adversarial verify per package       (Phase C.1)
Phase "Fix"        : up to 6   || -> only packages with findings          (Phase C.2)
Phase "Integrate"  : 1 agent      -> merge order G1,G6,G4,G5,G3,G2, tag   (Phase C.3)
Phase "Migrate"    : 3 agents  || -> D1, D2, D3 in ZTronDataModel         (Phase D)
Phase "Verify"     : 1 agent      -> D4 gates                             (Phase D.4)
```
Pipeline hint: a package's Review may start as soon as its Implement finishes; do not
wait for all six. Integrate waits for all six reviews. Agents in Implement and Migrate
must use `isolation: worktree`.

Each Implement agent prompt should include: this file's section for its package, the
ground rules in section 1, the path of the fork worktree, and the instruction to finish
with `swift test --filter <ItsTestClass>` output pasted into its final message.

---

## 7. Risks and decisions already made

- **Quoted identifiers.** The DSL emits `"NEW"."col"`; the current ZTron SQL emits
  `NEW.col`. SQLite treats both as identifiers. Accepted.
- **Trigger names must not change** in D1, otherwise databases created by older app
  versions would end up with duplicate triggers. `IF NOT EXISTS` only protects by name.
- **`recursive_triggers`** is per connection, not persisted. D3 must set it on every
  `Connection` the package opens, exactly as today.
- **Upstream drift.** The fork branches from `master`, not from a release. Rebase
  `ztron/extensions` onto upstream `master` only at tagged points, re-running the full
  suite each time.
- **Window `COUNT(*) OVER ()`** requires SQLite >= 3.25. iOS 14 ships 3.32. Fine.
- **`iif`** requires SQLite >= 3.32. Guard with `connection.sqliteVersion` in tests only.
- **Minimum platform mismatch.** The fork declares iOS 15; ZTronDataModel declares
  iOS 14. SwiftPM resolves this already today with upstream, so no change is needed, but
  do not lower the fork's platforms.

---

## 8. Log

- Base commit: _to be filled by Phase A_
- Baseline test count (macOS / iOS): _to be filled by Phase A_
- Fork URL: _to be filled by Phase A_
- Tag used by ZTronDataModel: _to be filled by Phase C_
- Upstream baseline measured on 2026-11-14 while writing section 9 (`fa0763a`, macOS
  arm64, Swift 6.4, default traits): 503 tests, 5 skipped, 0 failures; line coverage
  92.26% (5,256 lines, 407 missed). Phase A should reproduce these numbers.

---

## 9. Extension for ZTronMigrations (added 2026-11-14)

`ZTRON_MIGRATIONS_DESIGN.md` describes a migration package that sits on this fork. It
needs three more packages, G7 to G9, and a 97.5% line-coverage gate on the fork.
Sections 0 to 8 stay as written, except for the amendments in 9.1.

### 9.1 Amendments to the sections above

- **Name.** The fork's repository is called **ZTronSQLiteSwift**. The module and the
  products keep their names (`SQLite`, `SQLite-Dynamic`), so no source file in
  ZTronDataModel changes. Dependents write
  `.product(name: "SQLite", package: "ZTronSQLiteSwift")`. Consequence: no package in
  the same dependency graph may also depend on upstream SQLite.swift, because two
  modules named `SQLite` cannot be linked together.
- **Section 7, "Minimum platform mismatch" is not accurate for this fork.** Upstream
  raised its minimums to iOS 15, macOS 12 and watchOS 9 on 2026-10-19 (`31ae6b5`), and
  `fa0763a` contains that change. ZTronDataModel builds today only because its
  `Package.resolved` pins `eb9b2ee` from 2025-08-30, which still declared iOS 12.
  Phase A step 5 must therefore also raise `platforms` in `ZTronDataModel/Package.swift`
  from iOS 14 to iOS 15.
- **G6.** `Connection.synchronous` and `setSynchronous(_:)` already exist at `fa0763a`.
  G6 adds `recursiveTriggers`, `printf` and `format` only.
- **Phase A step 3** also records line coverage (`swift test --enable-code-coverage`,
  then `llvm-cov report` restricted to `Sources/`).
- **Phase C exit criteria** gain one line once G7 to G9 are merged: line coverage of
  `Sources/` is at least 97.5% and no file is below 90%.
- **Ground rule 4** stands. The only tooling change is a `coverage` target in the
  `Makefile`.
- **Xcode project.** Upstream registers every source and test file in
  `SQLite.xcodeproj/project.pbxproj`, once per platform target (ten entries per file).
  No file list in section 3 or in 9.2 to 9.4 mentions it, and a file that is not
  registered is neither built nor tested by the `SQLite iOS` and `SQLite Mac` schemes
  that Phase A step 3 and Phase C run. So that parallel agents do not all edit one
  file, the integrator registers the new files of G1 to G9 in the Integrate phases.
- **G1, Files.** The schema tests are in `Tests/SQLiteTests/Schema/SchemaTests.swift`.
  There is no `Tests/SQLiteTests/Typed/SchemaTests.swift`.
- **Asserting builder output (ground rule 6, G1, G2).** `assertSQL(String, Expressible)`
  is for expressions and queries. The schema builders (`Table.create`, `createIndex`,
  and the new ones) return a `String`, and upstream asserts those with `XCTAssertEqual`:
  186 times in `SchemaTests.swift`, never with `assertSQL`. A `String` handed to
  `assertSQL` is taken as a bound value and compared as a quoted literal.

### 9.2 G7. Connection and statement state for schema tools

**Files:** new `Sources/SQLite/Core/Connection+SchemaEditing.swift` (with the same
`#if StandaloneSQLite ... import SQLite3` ladder as `Connection+Aggregation.swift`,
because it calls the C API), `Sources/SQLite/Core/Statement.swift` (one read-only
property), `Sources/SQLite/Core/SQLiteVersion.swift` (the initializer), new
`Tests/SQLiteTests/Core/Connection+SchemaEditingTests.swift`.
It does not touch `Connection+Pragmas.swift`, which G6 owns; the two bool-pragma helpers
there are private, so G7 reads and writes its pragma with `scalar` and `run` directly.

**Add:**
```swift
public extension Connection {
    /// See SQLite [PRAGMA legacy_alter_table](https://sqlite.org/pragma.html#pragma_legacy_alter_table)
    var legacyAlterTable: Bool { get set }

    /// `true` while a transaction or savepoint is open (`sqlite3_get_autocommit` returns 0).
    var isInTransaction: Bool { get }

    /// `PRAGMA foreign_key_check` without losing rows or columns.
    func foreignKeyViolations(table: String? = nil) throws -> [ForeignKeyViolation]

    /// Whether `sql` ends a complete statement (`sqlite3_complete`). A `CREATE TRIGGER`
    /// is complete only after its `END;`.
    static func isComplete(_ sql: String) -> Bool
}

public struct ForeignKeyViolation: Equatable, CustomStringConvertible, Sendable {
    public let table: String            // the child table
    public let rowId: Int64?            // nil for WITHOUT ROWID tables
    public let referencedTable: String
    public let foreignKeyIndex: Int     // position in PRAGMA foreign_key_list(table)
}

public extension Statement {
    /// The number of parameters the statement expects (`sqlite3_bind_parameter_count`).
    var parameterCount: Int { get }
}

// SQLiteVersion.swift: the memberwise initializer, implicit and internal today, is
// written out with the same signature and made public.
public init(major: Int, minor: Int, point: Int = 0)
```
The existing `foreignKeyCheck(table:)` stays as it is. It discards every violation whose
rowid is NULL, which is every violation in a `WITHOUT ROWID` table, and it does not
return the fourth column; that is why a second method is needed rather than a fix.

`parameterCount` exists because `Statement.bind` calls `fatalError` when the number of
bindings differs from the number of parameters. A caller that takes SQL and bindings
from data it does not control has to be able to compare the two first. `isComplete`
lets such a caller split a script into statements the way SQLite itself would.
`SQLiteVersion` can only be compared with another `SQLiteVersion`, and a dependent
package cannot create one today.

**Expected SQL:**
```sql
PRAGMA legacy_alter_table
PRAGMA legacy_alter_table = 0
PRAGMA foreign_key_check
PRAGMA foreign_key_check("GALLERY")
```

**Tests:** setter and getter round trip. `isInTransaction` is false, then true inside
`transaction { }`, true inside `savepoint { }`, false afterwards, and false after a
block that threw. A violation in a rowid table (row id present, index correct for the
second of two foreign keys). A violation in a `WITHOUT ROWID` table (row id nil) that
`foreignKeyCheck` misses. No violation gives an empty array. `parameterCount` for no,
positional and named parameters. `isComplete` for a plain statement, for one without
its semicolon, for a semicolon inside a string literal, and for a trigger (false at the
semicolon inside the body, true after `END;`). `SQLiteVersion(major:minor:point:)`
compares as expected with `connection.sqliteVersion`. Integration: with
`legacyAlterTable = false`, `ALTER TABLE a RENAME TO b` rewrites the SQL of a view that
selects from `a`; with `true` it does not. Note for the agent: Apple's system SQLite
defaults this pragma to on (measured: 3.54.0 returns 1), the embedded SQLite to off, so
no test may assume a default.

### 9.3 G8. Type-erased DDL entry points

Schema tools know a column's type only at run time, as a string. The typed
`TableBuilder.column<V: Value>` overloads cannot be called from such code. G8 exposes
what they already do internally and adds the clauses a schema editor needs.

**Files:** new `Sources/SQLite/Typed/Schema+Dynamic.swift`, new
`Tests/SQLiteTests/Typed/Schema+DynamicTests.swift`, two feature cases in
`Sources/SQLite/Core/SQLiteFeature.swift`. In `Sources/SQLite/Typed/Schema.swift` only
declarations that are not public change: `TableBuilder.definitions`, the `Modifier`
enum and the helpers `definition(...)`, `reference(...)`, `create(...)` and `drop(...)`
become internal, and `definition` and `reference` gain parameters for the new clauses,
with defaults that leave every existing call site and its output as it is. No public
signature changes. Runs after G1 is merged, because it builds on G1's array form of
`foreignKey`.

**Add:**
```swift
public enum Deferrable: String, Sendable {
    case initiallyDeferred = "DEFERRABLE INITIALLY DEFERRED"
    case initiallyImmediate = "DEFERRABLE INITIALLY IMMEDIATE"
}

/// A column described at run time.
public struct ColumnSpec: Sendable {
    public init(_ name: String, datatype: String, primaryKey: PrimaryKey? = nil, null: Bool = true,
                unique: Bool = false, check: Expressible? = nil, defaultValue: Expressible? = nil,
                collate: Collation? = nil, generatedAs: Expressible? = nil, stored: Bool = false,
                references: ColumnReference? = nil)
}

public struct ColumnReference: Sendable {
    public init(_ table: QueryType, _ column: Expressible, update: TableBuilder.Dependency? = nil,
                delete: TableBuilder.Dependency? = nil, deferrable: Deferrable? = nil)
}

extension TableBuilder.Dependency: Sendable {}

extension TableBuilder {
    public func column(_ spec: ColumnSpec)
    public func check(_ condition: Expressible, name: String)        // CONSTRAINT "name" CHECK ...
    public func unique(_ columns: [Expressible], name: String)       // CONSTRAINT "name" UNIQUE ...
    public func foreignKey(_ columns: [Expressible], references table: QueryType, _ other: [Expressible],
                           update: Dependency? = nil, delete: Dependency? = nil,
                           deferrable: Deferrable?, name: String? = nil)
}

extension Table {
    public func create(temporary: Bool = false, ifNotExists: Bool = false, withoutRowid: Bool = false,
                       strict: Bool, block: (TableBuilder) -> Void) -> String
    public func addColumn(_ spec: ColumnSpec) -> String
    public func renameColumn(_ column: Expressible, to newName: Expressible) -> String
    public func dropColumn(_ column: Expressible) -> String
    public func createIndex(named name: String, on columns: [Expressible], unique: Bool = false,
                            ifNotExists: Bool = false, where condition: Expressible? = nil) -> String
    public func dropIndex(named name: String, ifExists: Bool = false) -> String
}

extension QueryType {
    /// INSERT INTO "t" ("a", "b") SELECT ...
    /// Returns `Update`, like the existing `insert(_ query:)`, so that running it yields
    /// the number of rows copied.
    public func insert(columns: [Expressible], _ query: QueryType) -> Update
}
```
Clause order of a `ColumnSpec` is the order of the existing `definition(...)`, with
`GENERATED ALWAYS AS (...) STORED | VIRTUAL` after `DEFAULT`, and `ON UPDATE`,
`ON DELETE` and the deferrable clause after `REFERENCES`. The existing `column(...)`
overloads keep calling the same helper with the new parameters defaulted, so their
output cannot change; the untouched upstream schema tests prove it.

**Expected SQL** (parenthesization of expressions is whatever the existing builders
produce; the agent pins the exact strings in the tests):
```sql
CREATE TABLE "new__GALLERY" ("name" TEXT NOT NULL, "position" INT NOT NULL, "code" TEXT GENERATED ALWAYS AS (upper("name")) STORED, CONSTRAINT "gallery_position_gte_0" CHECK ("position" >= 0), PRIMARY KEY ("name", "tool"), CONSTRAINT "gallery_tool_fk" FOREIGN KEY ("tool") REFERENCES "TOOL" ("name") ON UPDATE CASCADE ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED) STRICT
ALTER TABLE "GALLERY" ADD COLUMN "rating" REAL REFERENCES "RATING" ("id") ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED
ALTER TABLE "GALLERY" RENAME COLUMN "position" TO "ordinal"
ALTER TABLE "GALLERY" DROP COLUMN "assetsImageName"
CREATE UNIQUE INDEX "gallery_tool_position_uniq" ON "GALLERY" ("tool", "position" DESC) WHERE ("position" >= 0)
DROP INDEX IF EXISTS "gallery_tool_position_uniq"
INSERT INTO "new__GALLERY" ("name", "position") SELECT "name", coalesce("position", 0) FROM "GALLERY"
```

**Tests:** `XCTAssertEqual` on the returned string for each clause alone and for the
combinations above (see 9.1 on `assertSQL`). Integration
on an in-memory connection: a generated column can be read; a deferrable foreign key
tolerates a violation until commit and then fails; `renameColumn` and `dropColumn`
change `PRAGMA table_info`; a partial unique index rejects a duplicate only when the
predicate holds; `insert(columns:_:)` copies rows; a `STRICT` table rejects a value of
the wrong type. Guard by version through `SQLiteFeature` (new cases `generatedColumns`
3.31 and `strictTables` 3.37; `renameColumn` and `dropColumn` exist).

### 9.4 G9. Line coverage to 97.5% (tests only)

**Files:** new test files under `Tests/SQLiteTests/` only, plus the `coverage` target in
the `Makefile`. No source change and no edit to an existing upstream test file. A line
that can only be covered by changing source is reported, not changed.

Each of G1 to G8 is responsible for covering its own new lines at 97.5%. G9 covers what
upstream left uncovered. Measured at `fa0763a`:

| File | Lines | Missed | Line coverage |
|---|---|---|---|
| `Typed/Coding.swift` | 364 | 157 | 56.87% |
| `Core/Connection.swift` | 497 | 53 | 89.34% |
| `Core/Statement.swift` | 200 | 30 | 85.00% |
| `Typed/Query.swift` | 757 | 22 | 97.09% |
| `Typed/CustomFunctions.swift` | 112 | 20 | 82.14% |
| `Core/Backup.swift` | 66 | 19 | 71.21% |
| `Typed/CoreFunctions.swift` | 196 | 14 | 92.86% |
| `Schema/SchemaChanger.swift` | 297 | 14 | 95.29% |
| `Core/Errors.swift` | 12 | 12 | 0.00% |
| `Typed/Expression.swift` | 68 | 10 | 85.29% |
| `Schema/SchemaDefinitions.swift` | 292 | 9 | 96.92% |
| `Schema/Connection+Schema.swift` | 34 | 8 | 76.47% |
| `Core/Connection+Pragmas.swift` | 79 | 7 | 91.14% |
| `Core/Connection+Aggregation.swift` | 149 | 6 | 95.97% |
| `Core/SQLiteVersion.swift` | 11 | 6 | 45.45% |
| `Schema/SchemaReader.swift` | 229 | 6 | 97.38% |
| 19 other files | 1,893 | 14 | 93% or higher each, except `Core/URIQueryParameter.swift` at 78.57% |
| **Total** | **5,256** | **407** | **92.26%** |

The gate allows 131 missed lines at this size, so at least 276 of the 407 must become
covered. Ten files are below the 90% per-file floor today: `Backup`, `Connection`,
`Errors`, `SQLiteVersion`, `Statement`, `URIQueryParameter`, `Connection+Schema`,
`Coding`, `CustomFunctions`, `Expression`.

**Gate:** `make coverage` runs `swift test --enable-code-coverage`, reads
`llvm-cov report` for the files under `Sources/`, and fails below 97.5% in total or
below 90% for any file. There is no exclusion list: an unreachable line counts against
the 2.5%.

### 9.5 Orchestration

```text
Phase "Implement 2" : 2 agents || -> G7, G8           (after Phase C has merged G1 to G6)
Phase "Review 2"    : 2 agents || -> adversarial verify, as in Phase C.1
Phase "Fix 2"       : only packages with findings
Phase "Integrate 2" : 1 agent     -> merge G7, G8; full suite on macOS and iOS; lint
Phase "Coverage"    : up to 3 agents || by folder (Core, Typed, Schema and Extensions) -> G9
Phase "Gate"        : 1 agent     -> make coverage; tag ztron-extensions-0.2.0
```
Phase D does not need G7 to G9 and can proceed from the 0.1.0 tag in parallel.
ZTronMigrations starts from the 0.2.0 tag.
