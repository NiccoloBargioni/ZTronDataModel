# Design: ZTronMigrations, Django's migration system on top of ZTronSQLiteSwift

Status: design, not yet implemented. Written 2026-11-14.
Target executor: same as `SQLITE_SWIFT_FORK_PLAN.md` (multi-agent workflow, one work
package per agent, one worktree per agent).

This document extends `SQLITE_SWIFT_FORK_PLAN.md`. The fork described there is called
**ZTronSQLiteSwift** from here on. Section 9 of that file (added together with this
document) lists the three extra fork packages this design needs: G7, G8 and G9.

Sources this design was derived from, both read at the stated revisions:

| Source | Revision | Role |
|---|---|---|
| Django | tag `6.1.3`, commit `f16e25d` | **Normative reference.** Where this document is silent, the behaviour of Django 6.1.3 on its `sqlite3` backend is the specification. |
| SQLite.swift | `master`, commit `fa0763a` (0.17.0 + 3) | Base of the fork, and the source of every coding convention in section 7. |

---

## 0. Summary

`ZTronMigrations` is a Swift package that reproduces Django's migration framework:
the dependency graph, the loader, the recorder table, the executor with forwards and
backwards plans, project and model state, 22 of Django's 23 migration operations (all
but `AlterModelManagers`), the optimizer, squashing, the autodetector, the questioner,
the migration writer, and the six
management commands (`migrate`, `makemigrations`, `showmigrations`, `sqlmigrate`,
`squashmigrations`, `optimizemigration`).

It is written against ZTronSQLiteSwift only. All SQL is produced through the fork's
type-safe builders; the package never concatenates client values into SQL text.

Three things differ from Django on purpose, and they are the only structural
differences:

1. **Dependencies are input** (the exception you asked for). Django derives
   dependencies by analysing models. Here the client states them in code, at two
   levels: `Migration.dependencies` / `runBefore` / `replaces` on every migration, and
   an `OperationDependencyProvider` that the autodetector consults. Django's own
   derivation is ported as one such provider, which a client may switch on; it is off
   by default. Section 4.9 has the details.
2. **Migrations are registered, not discovered.** Swift cannot import a directory of
   modules at run time, so `MigrationLoader.load_disk()` becomes a programmatic
   `MigrationRegistry`.
3. **There is no ORM underneath.** Concepts whose only consumer is the Python ORM at
   run time are not ported (section 3.3 lists each one with its reason). Everything that
   has an effect on the graph, the history table, the schema state or the SQL is ported.

On top of parity the package adds one small contrib-style module of SQLite features that
Django does not model and ZTronDataModel depends on: composite foreign keys with
`ON UPDATE`, triggers, views, `WITHOUT ROWID` and `STRICT` (section 4.11).

### Decisions I made that you may want to overrule

| # | Decision | Alternative, and what it costs to switch |
|---|---|---|
| D1 | **Decided on 2026-11-14.** The autodetector is ported and takes dependencies from the client by default. Django's derivation from the declared relations is ported as well, as an opt-in provider (package M12b), off by default. Because an under-declared set can produce an order that does not apply, `makemigrations` rehearses its output in memory and refuses to write it (section 4.9). | Closed. |
| D2 | ORM-only features are marked not applicable: managers, proxy models, implicit many-to-many through tables, `auto_now`, model validation messages. | Implicit many-to-many is specified as optional package M18. The others have no schema effect. |
| D3 | Names: package and module `ZTronMigrations`; history table `ztron_migrations` (same columns and formats as `django_migrations`, name configurable). | Rename freely; nothing depends on the names. |
| D4 | Two library products: `ZTronMigrations` (what an app ships) and `ZTronMigrationsAuthoring` (autodetector, questioner, writer, authoring commands). | Merge into one target; costs binary size in the shipped app. |

---

## 1. Goals and non-goals

Goals:

- G-1. Same observable behaviour as Django 6.1.3 on SQLite for: plan computation,
  history recording, squash replacement, fake and fake-initial, consistency checks,
  conflict detection, operation semantics, optimizer output, autodetector output,
  command flags, command output text, error conditions and error messages.
- G-2. Idiomatic to SQLite.swift users: value types, `SQLite.Expression<T>` for every
  SQL fragment, scoped closures instead of context managers, typed errors.
- G-3. Safe on a phone: a migration is one transaction unless its author opts out
  (`atomic: false`, as in Django), a failed atomic migration leaves schema, rows and
  history exactly as they were, and a launch with nothing to migrate costs a few read
  statements.
- G-4. Line coverage of at least 97.5% in each package, with the performance and quality
  gates of section 8.

Non-goals:

- No ORM, no query layer, no model classes. Reading and writing rows stays in
  SQLite.swift.
- No backend other than SQLite.
- No inference of dependencies unless the client switches on the provider that ports
  Django's (D1). Nothing is ever derived from source code, trigger bodies or view
  queries.
- No source-level tooling (macros, SwiftSyntax, build plugins). The only dependency is
  ZTronSQLiteSwift.

---

## 2. Architecture

### 2.1 Layers

```text
 client package (e.g. ZTronDataModel)
   declares: AppConfig(label, migrations, models), dependencies, optional dev executable
        |                                   |
        v                                   v
 ZTronMigrations (runtime)            ZTronMigrationsAuthoring (dev time)
   Core        graph, loader,           Autodetector   state diff, dependency provider
               recorder, executor,      Questioner     interactive / non-interactive
               registry, router,        Writer         Swift source serializer
               signals, optimizer       Commands       makemigrations, squashmigrations,
   State       ProjectState,                           optimizemigration, CLI front end
               ModelState, Field,
               Index, constraints
   Operations  the 22 operations
   Schema      SchemaEditor (SQLite)
   Commands    migrate, showmigrations,
               sqlmigrate
   Extensions  triggers, views,
               composite FK, table options
        |                                   |
        +-----------------+-----------------+
                          v
 ZTronSQLiteSwift (module SQLite)
   upstream + G1..G6 (existing plan) + G7, G8 (this design)
```

`ZTronMigrationsAuthoring` depends on `ZTronMigrations`. Neither depends on anything
else. An iOS app links only `ZTronMigrations`.

### 2.2 Package manifest

```swift
// swift-tools-version: 6.1
import PackageDescription

#if os(Linux)
let defaultTraits: Set<String> = ["SQLiteSwiftCSQLite"]
#else
let defaultTraits: Set<String> = ["SystemSQLite"]
#endif

let package = Package(
    name: "ZTronMigrations",
    platforms: [.iOS(.v15), .macOS(.v12), .watchOS(.v9), .tvOS(.v12), .visionOS(.v1)],
    products: [
        .library(name: "ZTronMigrations", targets: ["ZTronMigrations"]),
        .library(name: "ZTronMigrationsAuthoring", targets: ["ZTronMigrationsAuthoring"])
    ],
    traits: [
        .trait(name: "SystemSQLite"), .trait(name: "SQLiteSwiftCSQLite"), .trait(name: "SQLCipher"),
        .default(enabledTraits: defaultTraits)              // same per-platform default as the fork
    ],
    dependencies: [
        .package(url: "https://github.com/<owner>/ZTronSQLiteSwift.git", revision: "<tag sha>", traits: [
            .trait(name: "SystemSQLite", condition: .when(traits: ["SystemSQLite"])),
            .trait(name: "SQLiteSwiftCSQLite", condition: .when(traits: ["SQLiteSwiftCSQLite"])),
            .trait(name: "SQLCipher", condition: .when(traits: ["SQLCipher"]))
        ])
    ],
    targets: [
        .target(name: "ZTronMigrations",
                dependencies: [.product(name: "SQLite", package: "ZTronSQLiteSwift")]),
        .target(name: "ZTronMigrationsAuthoring", dependencies: ["ZTronMigrations"]),
        .testTarget(name: "ZTronMigrationsTests", dependencies: ["ZTronMigrations"],
                    resources: [.copy("Resources")]),
        .testTarget(name: "ZTronMigrationsAuthoringTests",
                    dependencies: ["ZTronMigrationsAuthoring"], resources: [.copy("Resources")])
    ],
    swiftLanguageModes: [.v6]
)
```

Platforms equal the fork's. The three traits only forward to the fork's traits of the
same name: `swift test --traits` applies to the root package, so without them the
package could not be tested against the embedded SQLite.

The package checks at run time that `connection.sqliteVersion >= 3.35.0` and throws
`MigrationError.notSupported` otherwise. Django requires 3.37; 3.35 is the first version
with `DROP COLUMN`, the newest statement the ported editor emits, and iOS 15.0 ships
3.36. `STRICT`, an extension of section 4.11, needs 3.37 and is refused below it; that
is the package's only version gate.

### 2.3 Source layout

Mirrors `Sources/SQLite/{Core,Typed,Schema,Extensions}` of the fork.

```text
Sources/ZTronMigrations/
  Core/        MigrationKey.swift  Errors.swift  Migration.swift  MigrationGraph.swift
               MigrationRegistry.swift  MigrationLoader.swift  MigrationRecorder.swift
               MigrationExecutor.swift  MigrationOptimizer.swift  MigrationRouter.swift
               MigrationSettings.swift  MigrationSignals.swift
  State/       ProjectState.swift  ProjectState+Relations.swift  ModelState.swift
               ModelOptions.swift  Field.swift  Field+Constructors.swift  FieldRelation.swift
               Index.swift  Constraints.swift  SQLFragment.swift  Deconstruction.swift
               StateSchema.swift
  Operations/  Operation.swift  FieldOperations.swift  ModelOperations.swift
               ModelOptionOperations.swift  IndexOperations.swift
               ConstraintOperations.swift  SpecialOperations.swift
  Schema/      SchemaEditor.swift  SchemaEditor+Columns.swift  SchemaEditor+Fields.swift
               SchemaEditor+Remake.swift  SchemaEditor+Indexes.swift
               SchemaEditor+Constraints.swift  SchemaEditor+Dependents.swift
               DeferredStatement.swift  Introspection.swift
  Commands/    Command.swift  CommandOutput.swift  MigrateCommand.swift
               ShowMigrationsCommand.swift  SQLMigrateCommand.swift
  Extensions/  ForeignKeyConstraint.swift  Triggers.swift  Views.swift  TableOptions.swift
  Helpers.swift            // namesDigest (MD5), TopologicalSorter, SQL tokenizer, quoteValue
Sources/ZTronMigrationsAuthoring/
  Autodetector/  MigrationAutodetector.swift  +Models.swift  +Fields.swift  +Indexes.swift
                 +Constraints.swift  +Options.swift  +Arrange.swift
                 OperationDependency.swift  OperationDependencyProvider.swift
                 DeclaredDependencies.swift  RelationalDependencies.swift
  Questioner/    MigrationQuestioner.swift  InteractiveMigrationQuestioner.swift
                 NonInteractiveMigrationQuestioner.swift
  Writer/        Serializer.swift  OperationWriter.swift  MigrationWriter.swift
  Commands/      MakeMigrationsCommand.swift  SquashMigrationsCommand.swift
                 OptimizeMigrationCommand.swift  MigrationsCommandLine.swift
Tests/ZTronMigrationsTests/           Core/ State/ Operations/ Schema/ Commands/ Extensions/
                                      Parity/ Performance/ Resources/ TestHelpers.swift Fixtures.swift
Tests/ZTronMigrationsAuthoringTests/  Autodetector/ Questioner/ Writer/ Commands/ Resources/
Tests/Oracle/                         generate.py  scenarios/*.json   (dev only, section 8.4)
Tests/SPM/                            client executable that hosts the CLI (integration)
Documentation/                        Index.md  Parity.md  Upgrading.md  Release.md
CHANGELOG.md  CONTRIBUTING.md  LICENSE.txt  Makefile  run-tests.sh
.swiftlint.yml  Tests/.swiftlint.yml  .github/workflows/build.yml
```

The file split is forced by the lint limits inherited from the fork (file 500 lines,
type body 350, function body 60): Django's 2,066-line autodetector and its 200-line
`_remake_table` cannot be ported as single units.

### 2.4 What a client writes

```swift
import SQLite
import ZTronMigrations

enum ZTronSchema {
    static let position = SQLite.Expression<Int>("position")

    static let migration0001Initial = Migration(
        "0001_initial", appLabel: "ztron", initial: true,
        operations: [
            CreateModel("Tool",
                fields: ["name": Field(String.self), "tab": Field(String.self),
                         "map": Field(String.self), "game": Field(String.self),
                         "pk": .compositePrimaryKey("name", "tab", "map", "game")],
                options: ModelOptions(dbTable: "TOOL")),
            CreateModel("Gallery",
                fields: ["name": Field(String.self), "position": Field(Int.self),
                         "assetsImageName": Field(String.self, null: true),
                         "game": Field(String.self), "map": Field(String.self),
                         "tab": Field(String.self), "tool": Field(String.self),
                         "pk": .compositePrimaryKey("name", "tool", "tab", "map", "game")],
                options: ModelOptions(dbTable: "GALLERY", constraints: [
                    CheckConstraint(condition: position >= 0, name: "gallery_position_gte_0"),
                    ForeignKeyConstraint(fields: ["tool", "tab", "map", "game"], to: "ztron.Tool",
                                         toFields: ["name", "tab", "map", "game"],
                                         onUpdate: .cascade, onDelete: .cascade,
                                         name: "gallery_tool_fk")
                ]))
        ]
    )

    static let migration0002GalleryRating = Migration(
        "0002_gallery_rating", appLabel: "ztron",
        dependencies: [("ztron", "0001_initial")],
        operations: [AddField("Gallery", "rating", Field(Double.self, null: true))]
    )

    static func registry() throws -> MigrationRegistry {
        try MigrationRegistry(apps: [
            AppConfig("ztron", migrations: [migration0001Initial, migration0002GalleryRating])
        ])
    }
}

// At launch, equivalent to `manage.py migrate --no-input -v 0`:
try MigrateCommand(registry: ZTronSchema.registry(), connection: db).execute()
```

Declarations never throw and never trap, so they can be `static let` constants. All
validation that Django performs in constructors (duplicate fields in `CreateModel`,
unnamed indexes in `ModelState`, and so on) runs in `MigrationRegistry.init`, which
throws `MigrationError.badMigration` with Django's message.

`Expression` is written `SQLite.Expression` everywhere, in the package's sources and in
generated code, as ZTronDataModel and upstream's own tests already do: Foundation
exports a type of the same name, and the bare name is ambiguous in any file that
imports both.

---

## 3. Parity map

Status values: **Ported** (same behaviour, Swift spelling), **Adapted** (same purpose,
different mechanism, reason given), **Replaced** (required by the absence of runtime
import), **N/A** (ORM-only or not SQLite).

### 3.1 Framework components

| Django (`django.db.migrations.*`) | Swift | Status |
|---|---|---|
| `migration.Migration`: `operations`, `dependencies`, `run_before`, `replaces`, `initial`, `atomic`, `__eq__`/`__hash__` on `(app_label, name)`, `__str__` | `struct Migration` | Ported |
| `Migration.mutate_state(preserve)` | `mutateState(_:)` returning a new value | Adapted: value semantics make `preserve=False` unnecessary |
| `Migration.apply`, `Migration.unapply` (two phases, intermediate states), collected SQL comments `--`, `-- THIS OPERATION CANNOT BE WRITTEN AS SQL`, `-- (no-op)` | same names | Ported |
| `Migration.suggest_name` (`initial`, fragments, 52-character rule, `_and_more`, `auto_<timestamp>`) | `suggestName()` | Ported |
| `SwappableTuple`, `swappable_dependency` | `MigrationDependency.swappable(setting:)` | Adapted: settings live in `MigrationSettings` |
| `graph.Node`, `DummyNode`, `MigrationGraph` and all its methods (`add_node`, `add_dummy_node`, `add_dependency`, `remove_replaced_nodes`, `remove_replacement_node`, `validate_consistency`, `forwards_plan`, `backwards_plan`, `iterative_dfs`, `root_nodes`, `leaf_nodes`, `ensure_not_cyclic`, `_generate_plan`, `make_state`, `__contains__`, `__str__`) | `final class MigrationGraph` | Ported |
| `loader.MigrationLoader.load_disk`, `migrations_module`, `MIGRATION_MODULES` | `MigrationRegistry`, `AppConfig.migrations == nil` for an unmigrated app | Replaced |
| `MigrationLoader`: `get_migration`, `get_migration_by_prefix`, `check_key` (`__first__`, `__latest__`), `add_internal_dependencies`, `add_external_dependencies`, `_resolve_replaced_migration_keys`, `replace_migration` (with cyclical squash detection), `build_graph`, `check_consistent_history`, `all_replaced_applied`, `detect_conflicts`, `project_state`, `collect_sql` | `final class MigrationLoader` | Ported |
| `recorder.MigrationRecorder`: `has_table`, `ensure_schema`, `applied_migrations`, `record_applied`, `record_unapplied`, `flush` | `final class MigrationRecorder` | Ported (table name default differs, D3) |
| `executor.MigrationExecutor`: `migration_plan`, `_create_project_state`, `migrate`, `_migrate_all_forwards`, `_migrate_all_backwards`, `apply_migration`, `record_migration`, `unapply_migration`, `check_replacements`, `detect_soft_applied`, progress callback | `final class MigrationExecutor` | Ported |
| `state.ProjectState`: model, option, index, constraint and field mutators, `relations`, `resolve_*`, `__eq__` | `struct ProjectState` | Ported (the proxy mapping behind `get_concrete_model_key` is N/A) |
| `ProjectState.clone` | assignment | Adapted: copy-on-write |
| `ProjectState.apps`, `StateApps`, `AppConfigStub`, `reload_model(s)`, `is_delayed`, `clear_delayed_apps_cache`, `bulk_update`, `render_multiple` | `StateSchema` (section 4.4) | Adapted: there are no classes to render, so there is nothing to reload |
| `state.ModelState`: `fields`, `options`, `bases`, `name_lower`, `get_field` (with the `_order` special case), `get_index_by_name`, `get_constraint_by_name`, validation in `__init__`, `__eq__` | `struct ModelState` | Ported |
| `ModelState.from_model`, `ProjectState.from_apps` | `ProjectState(registry:)` built from `AppConfig.models` | Replaced: the client declares the current schema |
| `ModelState.managers`, `construct_managers` | none | N/A |
| `operations.base.Operation`, `OperationCategory` | `protocol MigrationOperation`, `enum OperationCategory` | Ported |
| `operations.*` (23 classes) | section 3.2 | Ported, except `AlterModelManagers` |
| `optimizer.MigrationOptimizer` and every `reduce` rule | `struct MigrationOptimizer` | Ported |
| `autodetector.MigrationAutodetector` generators, rename detection, `arrange_for_graph`, `_trim_to_apps`, `parse_number`, `_sort_migrations`, `_build_migration_list`, `check_dependency`, `_optimize_migrations` | `final class MigrationAutodetector` | Ported |
| Autodetector dependency inference: `_get_dependencies_for_foreign_key`, `_get_dependencies_for_generated_field`, `_get_generated_field_dependencies_for_removed_field`, `_get_dependencies_for_model`, and the inline `dependencies=[...]` computed in each generator | `OperationDependencyProvider`; Django's logic is the opt-in `RelationalDependencies` | **Adapted (D1)**: ported, but off by default; the client's declarations are the default source |
| `questioner.MigrationQuestioner`, `InteractiveMigrationQuestioner`, `NonInteractiveMigrationQuestioner` | same names | Ported, two prompts adapted (section 4.10) |
| `serializer.*`, `writer.OperationWriter`, `writer.MigrationWriter`, `register_serializer` | `Writer/` | Adapted: emits Swift, not Python |
| `exceptions.*` (9 classes) | `enum MigrationError` cases with the same messages | Ported |
| `utils.resolve_relation`, `field_references`, `get_references`, `field_is_referenced`, `get_migration_name_timestamp` | internal helpers | Ported |
| `utils.RegexObject`, `COMPILED_REGEX_TYPE` | none | N/A (regex validators) |
| `django.db.router` `allow_migrate`, `allow_migrate_model`, hints | `protocol MigrationRouter`, connection alias | Ported |
| `pre_migrate`, `post_migrate` signals | `MigrationSignals` | Ported |
| `BaseDatabaseSchemaEditor` + `sqlite3.DatabaseSchemaEditor` | `final class SchemaEditor` (section 4.5) | Ported for SQLite |
| `django.contrib.postgres.operations` | `Extensions/` (SQLite counterparts) | N/A; see 4.11 |

### 3.2 Operations

All take the same parameters as Django, in the same order. `state` and `db` describe the
effect on SQLite.

| Operation | Category | State effect | Database effect on SQLite | Reversible |
|---|---|---|---|---|
| `CreateModel(name, fields, options, bases)` | `+` | add model | `CREATE TABLE`, deferred indexes and `unique_together`, then the `index_together` indexes | yes |
| `DeleteModel(name)` | `-` | remove model | `DROP TABLE` | yes |
| `RenameModel(oldName, newName)` | `~` | rename, repoint relations | `ALTER TABLE RENAME TO`, then alter every field pointing at it | yes |
| `AlterModelTable(name, table)` | `~` | `dbTable` | `ALTER TABLE RENAME TO` | yes |
| `AlterModelTableComment(name, tableComment)` | `~` | `dbTableComment` | none (SQLite has no comments, as in Django) | yes |
| `AlterUniqueTogether(name, uniqueTogether)` | `~` | option | drop / create unique indexes | yes |
| `AlterIndexTogether(name, indexTogether)` | `~` | option | drop / create indexes (kept for historical migrations, as in Django) | yes |
| `AlterOrderWithRespectTo(name, orderWithRespectTo)` | `~` | option | add / remove the `_order` column | yes |
| `AlterModelOptions(name, options)` | `~` | options | none | yes |
| `AlterModelManagers` | | | | N/A |
| `AddField(modelName, name, field, preserveDefault)` | `+` | add field | `ADD COLUMN` or table remake | yes |
| `RemoveField(modelName, name)` | `-` | remove field | `DROP COLUMN` or table remake | yes |
| `AlterField(modelName, name, field, preserveDefault)` | `~` | replace field | `RENAME COLUMN` or table remake | yes |
| `RenameField(modelName, oldName, newName)` | `~` | rename, fix references | `RENAME COLUMN` or table remake | yes |
| `AddIndex(modelName, index)` | `+` | add | `CREATE INDEX` | yes |
| `RemoveIndex(modelName, name)` | `-` | remove | `DROP INDEX` | yes |
| `RenameIndex(modelName, newName, oldName \| oldFields)` | `~` | rename | drop + create (`can_rename_index` is false on SQLite); nothing when the name is unchanged, and nothing backwards when `oldFields` was used | yes |
| `AddConstraint(modelName, constraint)` | `+` | add | table remake, or unique index for conditional / expression uniques | yes |
| `RemoveConstraint(modelName, name)` | `-` | remove | same rule | yes |
| `AlterConstraint(modelName, name, constraint)` | `~` | replace | none. As in Django it is for changes to attributes that are not part of the schema; the built-in constraints have none here, so the autodetector emits it only for client-defined constraint types that declare some | yes |
| `SeparateDatabaseAndState(databaseOperations, stateOperations)` | `?` | state list | database list | yes, always, as in Django; an irreversible inner operation fails when it is reached |
| `RunSQL(sql, reverseSQL, stateOperations, hints, elidable)`, `RunSQL.noop` | `s` | state list | a script is split into statements, comments are stripped, and each statement goes through the editor (which is why `sqlmigrate` lists them one by one); or a list of `(sql, bindings)` pairs | if `reverseSQL` |
| `RunSwift(code, reverseCode, atomic, hints, elidable)`, `RunSwift.noop` (Django: `RunPython`) | `p` | none | calls the closure with `(StateSchema, SchemaEditor)` | if `reverseCode` |

Per-operation members ported for every row: `reversible`, `reducesToSQL`, `atomic`,
`elidable`, `category`, `deconstruct()`, `describe()`, `formattedDescription()`,
`migrationNameFragment`, `referencesModel`, `referencesField`, `allowMigrateModel`,
`reduce`.

Optimizer reductions, all ported exactly (left operand, right operand, result):

| Left | Right | Result |
|---|---|---|
| `CreateModel` | `DeleteModel` same model | nothing |
| `CreateModel` | `RenameModel` | `CreateModel` with the new name |
| `CreateModel` | `AlterModelOptions`, `AlterModelTable`, `AlterModelTableComment`, `AlterUniqueTogether`, `AlterIndexTogether`, `AlterOrderWithRespectTo` | `CreateModel` with merged options |
| `CreateModel` | `AddField`, `AlterField`, `RemoveField`, `RenameField` on it | `CreateModel` with edited fields (and fixed `unique_together`, `index_together`, `order_with_respect_to`) |
| `CreateModel` | `AddIndex`, `RemoveIndex`, `AddConstraint`, `AlterConstraint`, `RemoveConstraint` on it | `CreateModel` with edited options |
| `RenameModel(a, b)` | `RenameModel(b, c)` | `RenameModel(a, c)` |
| any `ModelOptionOperation` | same class or `DeleteModel`, same model | the right operand |
| `AddField` | `AlterField` / `RemoveField` / `RenameField` same field | `AddField(new)` / nothing / `AddField(renamed)` |
| `RemoveField` | `DeleteModel` same model | `DeleteModel` |
| `AlterField` | `AlterField` or `RemoveField` same field | the right operand |
| `AlterField` | `RenameField` same field, no `dbColumn` | `RenameField`, then `AlterField(renamed)` |
| `RenameField(a, b)` | `RenameField(b, c)` | `RenameField(a, c)` |
| `AddIndex` | `RemoveIndex` / `RenameIndex` same index | nothing / `AddIndex(renamed)` |
| `RenameIndex(a, b)` | `RenameIndex(b, c)` | `RenameIndex(a, c)` |
| `AddConstraint` | `RemoveConstraint` / `AlterConstraint` same name | nothing / `AddConstraint(new)` |
| `AlterConstraint` | `AlterConstraint` or `RemoveConstraint` same name | the right operand |
| any elidable operation | anything | the other operand |

The pass-through rules (`can_reduce_through`, `references_model`, `references_field`,
left versus right reduction) are ported with the loop in `optimizer.py` unchanged.

### 3.3 Not applicable, with reasons

| Django feature | Why it is not ported | What to use instead |
|---|---|---|
| `AlterModelManagers`, `CreateModel(managers=)`, `ModelState.managers` | Managers are ORM query entry points; no schema or history effect. | nothing |
| Proxy models (`options.proxy`, `generate_created_proxies`, `generate_deleted_proxies`) | A proxy has no table. | nothing |
| Rendering: `StateApps`, `ModelState.render`, `InvalidBasesError` raised while rendering | No classes exist. `bases` is still stored and still blocks optimizer reductions exactly as in Django; an unresolvable base raises `MigrationError.invalidBases` from `ProjectState.resolve()`. | `StateSchema` |
| Implicit many-to-many through tables | ORM sugar for a join table. Django's schema editor itself does nothing for an explicit `through` model. | declare the join table as a model; or optional package M18 |
| `auto_now`, `auto_now_add`, `ask_auto_now_add_addition` | Write-path behaviour of the ORM. | `dbDefault: .currentTimestamp` |
| `AlterModelOptions` keys that are ORM or admin only (`ordering`, `permissions`, `verbose_name`, ...) | No consumer. | `ModelOptions.extras`, an opaque dictionary that is stored, diffed and serialized |
| `violation_error_code`, `violation_error_message` on constraints | Model validation. | nothing |
| Tablespaces, `opclasses`, `include` on indexes, `nulls_distinct`, deferrable unique constraints, column and table comments | Not supported by SQLite; Django also emits nothing (and warns). Comments are kept in state so that operations round-trip. | nothing |
| System checks, `connection.prepare_database()`, stale `.pyc` detection | Python or Django infrastructure. | nothing |
| `required_db_vendor`, `required_db_features` in `can_migrate` | One backend. `managed` and swapped models are honoured. | nothing |
| "Functions need manual copying" in `squashmigrations` and `optimizemigration`, and the `<name>_optimized` migration that goes with it | It exists because a Python function referenced from a deleted migration module stops being importable. A Swift reference is resolved by the compiler. | the compiler |
| `django.contrib.postgres.operations` | PostgreSQL. | `Extensions/` |

### 3.4 Management commands

Every flag exists, with the same default and the same output text.

| Command | Arguments and flags | Product |
|---|---|---|
| `migrate` | `app_label`, `migration_name` (prefix match, `zero`), `--noinput` / `--no-input`, `--database`, `--fake`, `--fake-initial`, `--plan`, `--run-syncdb`, `--check`, `--prune` | runtime |
| `showmigrations` | `app_label...`, `--database`, `--list` / `-l`, `--plan` / `-p` | runtime |
| `sqlmigrate` | `app_label`, `migration_name`, `--database`, `--backwards` | runtime |
| `makemigrations` | `app_label...`, `--dry-run`, `--merge`, `--empty`, `--noinput` / `--no-input`, `-n` / `--name`, `--no-header`, `--check`, `--scriptable`, `--update` | authoring |
| `squashmigrations` | `app_label`, `start_migration_name`, `migration_name`, `--no-optimize`, `--noinput` / `--no-input`, `--squashed-name`, `--no-header` | authoring |
| `optimizemigration` | `app_label`, `migration_name`, `--check` | authoring |
| every command | `-v` / `--verbosity 0..3`, `--no-color`, `--force-color`, `--traceback`, `-h` / `--help`. Not applicable: `--settings`, `--pythonpath`, `--skip-checks`, `--version` | |

`--database` selects, by alias, one of the connections the host executable hands to the
command-line front end. The Swift command structs take the connection directly.

`migrate` prints "Your models in app(s) ... have changes that are not yet reflected in a
migration" by running the autodetector. Because the autodetector lives in the authoring
product, `MigrateCommand` has an optional `changeDetector` hook that the authoring
product installs. Without it, and always at verbosity 0, the hint is skipped.

`--run-syncdb` creates, in one editor session and without history rows, the tables of
unmigrated apps (`AppConfig.migrations == nil`) that do not exist yet, from their
declared models.

### 3.5 Deliberate deviations

Every difference from Django 6.1.3 that a user or a test could observe. Anything not in
this table and not in 3.3 is a bug.

| # | Deviation | Reason |
|---|---|---|
| V1 | By default dependencies come from the client's declarations. Django's derivation runs only when the client adds `RelationalDependencies`. | Requirement (D1). |
| V2 | Migrations and current models are registered in code. | No runtime import in Swift. |
| V3 | The schema editor works on `ModelState`, not on rendered models. | No models. Django's own source notes that its dummy-model construction "wouldn't be required if the schema editor was operating on model states". |
| V4 | For an atomic migration the history row is written, or when unapplying removed, inside the migration's transaction. Django writes it inside only when applying with no deferred SQL pending, and always removes it after the transaction has ended. | A crash between commit and record must not be possible on a phone. Same rows, same order. |
| V5 | When a migration body throws, the editor rolls back and rethrows that error. Django runs the foreign key check first, which can mask the original error and leaves the transaction open. | Correct cleanup. |
| V6 | On exit the editor restores `foreign_keys` and `legacy_alter_table` to the values they had on entry. Django unconditionally sets `foreign_keys = ON`. | The connection belongs to the client. |
| V7 | A table remake preserves the triggers and views that depend on the table. Django silently loses the table's own triggers and fails outright when a view or another table's trigger refers to the table. | ZTronDataModel enforces integrity with 13 triggers. Measurements in section 4.5. |
| V8 | DDL clause order follows the fork's builder (`"c" INTEGER PRIMARY KEY NOT NULL` rather than `"c" integer NOT NULL PRIMARY KEY`). | Single SQL generator. Schemas are structurally identical; the oracle compares structure, not text. |
| V9 | A foreign key field's column is named after the field, not `<field>_id`. | No object accessor exists that the suffix would disambiguate from. |
| V10 | The interactive questioner asks for a SQL literal where Django asks for a Python expression. | No `eval`. |
| V11 | `makemigrations` rehearses every generated migration on an in-memory database and refuses to write one that does not apply. | With V1 an under-declared dependency set can produce such an order; Django's inference cannot. Section 4.9. |
| V12 | The cycle reported by `ensure_not_cyclic` starts from the smallest key. Django's start node depends on set iteration order. | Determinism. |
| V13 | History table is `ztron_migrations` by default. | D3. |
| V14 | Minimum SQLite is 3.35.0, not 3.37. | iOS 15.0. |
| V15 | Messages that name `python manage.py <command>` name `<command>`. | There is no `manage.py`. The oracle comparison applies the same substitution. |

---

## 4. Component design

Signatures are proposals in the same sense as in the fork plan: names may be refined,
shapes may not.

### 4.1 Keys, migrations, registry

```swift
/// `(app_label, migration_name)`. Ordered like a Python tuple of strings.
public struct MigrationKey: Hashable, Comparable, Sendable, CustomStringConvertible {
    public let appLabel: String
    public let name: String
    public init(_ appLabel: String, _ name: String)
}

public enum MigrationDependency: Hashable, Sendable {
    case migration(MigrationKey)            // also "__first__" and "__latest__"
    case swappable(setting: String)         // swappable_dependency(settings.X)
}

public enum MigrationTarget: Hashable, Sendable {
    case migration(MigrationKey)
    case zero(appLabel: String)             // (app_label, None)
}

public struct Migration: Hashable, Sendable, CustomStringConvertible {
    public var name: String
    public var appLabel: String
    public var operations: [any MigrationOperation]
    public var dependencies: [MigrationDependency]
    public var runBefore: [MigrationKey]
    public var replaces: [MigrationKey]
    public var initial: Bool?
    public var atomic: Bool

    public init(_ name: String, appLabel: String, initial: Bool? = nil, atomic: Bool = true,
                dependencies: [MigrationDependency] = [], runBefore: [MigrationKey] = [],
                replaces: [MigrationKey] = [], operations: [any MigrationOperation])

    public func mutateState(_ state: ProjectState) throws -> ProjectState
    public func apply(_ state: ProjectState, _ editor: SchemaEditor, collectSQL: Bool = false) throws -> ProjectState
    public func unapply(_ state: ProjectState, _ editor: SchemaEditor, collectSQL: Bool = false) throws -> ProjectState
    public func suggestName() -> String
}

public struct AppConfig: Sendable {
    public let label: String
    public var migrations: [Migration]?     // nil: unmigrated app
    public var models: [ModelState]         // the current schema, as the client declares it
    public var triggers: [TriggerState]     // section 4.11
    public var views: [ViewState]           // section 4.11
    public var migrationsDirectory: URL?    // authoring only: where files are written
    public var migrationsNamespace: String? // authoring only: the type generated code extends
}

public struct MigrationRegistry: Sendable {
    public private(set) var apps: [AppConfig]      // order is INSTALLED_APPS order
    public var settings: MigrationSettings         // table name, swappable settings, router
    public init(apps: [AppConfig], settings: MigrationSettings = .init()) throws
}
```

A second `Migration.init` takes `dependencies: [(String, String)]`, so that the common
case, `dependencies: [("ztron", "0001_initial")]`, reads like Django. The enum form is
only needed to mix in `.swappable(setting:)`.

`MigrationError.badMigration` covers what `BadMigrationError` covers in Django plus the
registration errors Python cannot have: a duplicate `(app, name)`, a migration whose
`appLabel` differs from its `AppConfig`, an empty name, a name starting with `_` or `~`
(Django silently skips such modules; a registry cannot skip silently).

### 4.2 Graph, loader, recorder, executor

These four are ported method for method from the sources quoted in section 3.1. Notes
that are not obvious from the Python:

- **Graph storage.** `nodeMap` maps keys to dense integer ids; parents and children are
  `[Int]` arrays kept sorted by key. Every traversal is O(V + E). `rootNodes(app:)` and
  `leafNodes(app:)` are O(V + E) (Django's are O(V times degree), which is the same
  bound).
- **Iteration order** is Django's in every case. Where Django sorts, the port sorts by
  the same key. Where Django iterates a dict, the port uses insertion order, and the
  registry inserts in the order `load_disk` produces: apps in registry order, an app's
  migrations by name. That fixes which dummy node `validateConsistency` reports first
  and the order in which replacements are processed. The one exception is V12.
- **Replacement.** `replaceMigration` keeps Django's three-state progress map and raises
  `MigrationError.command("Cyclical squash replacement found, starting at ...")`.
  Partially applied squashes are removed with `removeReplacementNode`, and the improved
  `NodeNotFoundError` message from `build_graph` is reproduced.
- **Recorder table.** Created with the typed builder, same shape as Django's:
  `"id" INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL, "app" varchar(255) NOT NULL,
  "name" varchar(255) NOT NULL, "applied" datetime NOT NULL`. `applied` is written in
  the text form Django's SQLite backend stores (`yyyy-MM-dd HH:mm:ss[.ffffff]`, UTC), so
  setting `settings.migrationsTable = "django_migrations"` makes the file readable by
  Django and the reverse. Reads accept that format and SQLite.swift's ISO format.
- **Graph payload.** `MigrationGraph` is generic over its node payload so that the graph
  algorithms have no dependency on `Migration` or `ProjectState` (Django's own graph
  tests use `None` as payload). `makeState` is an extension for `Payload == Migration`.
- **Executor progress.** `ProgressEvent` has the six Django actions: `renderStart`,
  `renderSuccess`, `applyStart(Migration, fake:)`, `applySuccess`, `unapplyStart`,
  `unapplySuccess`. The render pair is emitted exactly where Django emits it:
  by `migrateAllForwards` only when the state it receives is not resolved yet
  (`ProjectState.isResolved`, the counterpart of `"apps" in state.__dict__`), and always
  by `migrateAllBackwards`, around the pre-computation of the states. Under
  `MigrateCommand` a forwards run therefore prints no "Rendering model states..." line,
  as in Django, because the command resolves the pre-migrate state first.
- **One recorder.** The executor and its loader share one `MigrationRecorder`, so the
  existence of the history table is established once per command.
- **`detectSoftApplied`** uses `Introspection.tableNames()` and
  `Introspection.columnNames(table:)` (`PRAGMA table_xinfo`, so generated columns are
  seen), with case folding because `ignores_table_name_case` is true for SQLite.
- **Lazy pre-migrate state, for an empty plan only.** When the plan is empty,
  `MigrateCommand` passes signals a closure that builds the project state on first use.
  With no receivers and verbosity 0, a launch with nothing to migrate never builds a
  `ProjectState`. This is invisible to callers and is what makes budget P4 in section
  8.2 reachable. With a non-empty plan the state is built and resolved up front, as in
  Django.

### 4.3 Operation protocol

```swift
public enum OperationCategory: String, Sendable {
    case addition = "+", removal = "-", alteration = "~", code = "p", sql = "s", mixed = "?"
}

/// What `Operation.reduce` returns in Django: a list, `True` or `False`.
public enum Reduction: Sendable {
    case replace([any MigrationOperation])
    case optimizeThrough
    case blocked
}

public protocol MigrationOperation: Sendable, CustomStringConvertible {
    var reversible: Bool { get }                    // default true
    var reducesToSQL: Bool { get }                  // default true
    var atomic: Bool? { get }                       // default false; RunSwift may be nil/true/false
    var elidable: Bool { get }                      // default false
    var category: OperationCategory? { get }

    func deconstruct() -> Deconstructed
    func stateForwards(_ appLabel: String, _ state: inout ProjectState) throws
    func databaseForwards(_ appLabel: String, _ editor: SchemaEditor,
                          from: ProjectState, to: ProjectState) throws
    func databaseBackwards(_ appLabel: String, _ editor: SchemaEditor,
                           from: ProjectState, to: ProjectState) throws
    func describe() -> String
    var migrationNameFragment: String? { get }
    func referencesModel(_ name: String, _ appLabel: String) -> Bool        // default true
    func referencesField(_ modelName: String, _ name: String, _ appLabel: String) -> Bool
    func reduce(_ operation: any MigrationOperation, _ appLabel: String) -> Reduction
    func validate() throws                          // default: nothing; run at registration
}
// Provided by a protocol extension, not requirements:
//   formattedDescription()                         "<category symbol> <describe()>"
//   allowMigrateModel(_ editor: SchemaEditor, _ model: ModelState) -> Bool
```

The protocol is named `MigrationOperation` because a public type named `Operation`
collides with `Foundation.Operation` in every client file, the same trap that forces
ZTronDataModel to write `SQLite.Expression` today.

Clients add operations by conforming to the protocol, as they subclass `Operation` in
Django. `Deconstructed` (type name, positional arguments, keyword arguments, all
`DeconstructedValue`) is what the optimizer compares, what the autodetector diffs, and
what the writer serializes. Two operations are equal when their deconstructions are
equal; the optimizer's "run until the list stops changing" loop uses a changed flag,
which is equivalent to Django's identity comparison and keeps `_iterations` testable.

### 4.4 State

```swift
public struct ProjectState: Equatable, Sendable {
    public private(set) var models: [ModelKey: ModelState]
    public var realApps: Set<String>

    public init(models: [ModelState] = [], realApps: Set<String> = [])
    public init(registry: MigrationRegistry)             // ProjectState.from_apps

    public mutating func addModel(_ model: ModelState)
    public mutating func removeModel(_ appLabel: String, _ modelName: String) throws
    public mutating func renameModel(_ appLabel: String, _ oldName: String, _ newName: String) throws
    public mutating func alterModelOptions(_ appLabel: String, _ modelName: String,
                                           _ options: ModelOptions, optionKeys: Set<String>?) throws
    public mutating func addField(_ appLabel: String, _ modelName: String, _ name: String,
                                  _ field: Field, preserveDefault: Bool) throws
    // removeField, alterField, renameField, addIndex, removeIndex, renameIndex,
    // addConstraint, removeConstraint, alterConstraint, removeModelOptions: same pattern

    public var relations: Relations { get }              // lazy, incrementally maintained
    public var isResolved: Bool { get }                  // `"apps" in state.__dict__`
    public mutating func resolve() throws -> StateSchema // replaces `.apps`
}

public struct ModelState: Equatable, Sendable {
    public var appLabel: String
    public var name: String
    public var fields: FieldList                         // ordered, O(1) lookup by name
    public var options: ModelOptions
    public var bases: [ModelReference]
    public init(_ appLabel: String, _ name: String, fields: KeyValuePairs<String, Field>,
                options: ModelOptions = .init(), bases: [ModelReference] = [])
    public func validate() throws                        // Django's checks in __init__
}

public struct ModelOptions: Equatable, Sendable {
    public var dbTable: String?                          // default "<app>_<model>", lowercased
    public var managed = true
    public var indexes: [Index] = []
    public var constraints: [any Constraint] = []
    public var uniqueTogether: Set<[String]> = []
    public var indexTogether: Set<[String]> = []
    public var orderWithRespectTo: String?
    public var dbTableComment: String?
    public var swappable: String?
    public var withoutRowid = false                      // Extensions
    public var strict = false                            // Extensions
    public var extras: [String: DeconstructedValue] = [:]
}
```

`ProjectState` is a struct, so `clone()` is an assignment and the many clones in
`Migration.apply`, `Migration.unapply` and `SeparateDatabaseAndState` cost nothing until
a mutation, and then only the touched model is copied. The relations map
(`{remote model: {model: {field name: field}}}`) is cached in a lock-protected box so
the struct stays `Sendable`.

None of the `Equatable` and `Hashable` conformances in this section can be synthesized,
because `Binding`, `any Constraint` and `any MigrationOperation` are not equatable. They
are written by hand: bindings compare by their rendered literal, constraints and
operations by `deconstruct()`, callable defaults by their reference, and the relations
cache is ignored.

Three things Django gets from rendering a model are computed by
`ModelState.effectiveFields`, which is what the schema editor reads:

- a model that declares no primary key gets an implicit `id` field of type
  `settings.defaultAutoField` (`.bigAuto()`, Django's default), flagged `autoCreated`;
- a model whose options set `orderWithRespectTo` gets the `_order` integer column, and
  keeps it through remakes;
- `autoCreated` is what the remake's primary-key hand-over uses to drop the old key when
  another field becomes the primary key.

`StateSchema` is the object `RunSwift` code and signal receivers get where Django passes
`apps`:

```swift
public struct StateSchema: Sendable {
    public func model(_ appLabel: String, _ name: String) throws -> HistoricalModel
}
public struct HistoricalModel: Sendable {
    public let state: ModelState
    public let table: Table                                             // SQLite.Table, historical name
    public func column<V: Value>(_ field: String, _ type: V.Type = V.self) throws -> SQLite.Expression<V>
    public func column<V: Value>(_ field: String, _ type: V?.Type = V?.self) throws -> SQLite.Expression<V?>
}
```

`column` throws `QueryError.noSuchColumn` for an unknown field and
`MigrationError.typeMismatch` when `V.declaredDatatype` has a different affinity than
the field (SQLite's five affinity rules are implemented in `Helpers.swift`; the fork's
implementation is internal). Data migrations therefore use the normal SQLite.swift query
API against the schema as it was at that point in history, which is the purpose of
`apps.get_model`.

#### Fields

```swift
public struct Field: Equatable, Sendable {
    public var datatype: String             // declared SQL type
    public var null = false
    public var blank = false                // only meaning: '' is an acceptable backfill
    public var emptyStringsAllowed: Bool    // Django's per-class flag; true for text and blob types
    public var `default`: FieldDefault = .notProvided
    public var dbDefault: DatabaseDefault?
    public var primaryKey = false
    public var autoIncrement = false
    public var unique = false
    public var dbIndex = false
    public var dbColumn: String?
    public var dbCollation: String?         // collation name; `Collation` is not Equatable
    public var dbComment: String?
    public var check: SQLFragment?
    public var generated: GeneratedColumn?  // expression + dbPersist
    public var relation: FieldRelation?     // foreign key / one-to-one
    public var compositeFields: [String]?   // CompositePrimaryKey
    public var autoCreated = false          // the implicit `id`

    /// Any SQLite.swift value type. `datatype` is `V.declaredDatatype`.
    public init<V: Value>(_ type: V.Type, null: Bool = false, default: V? = nil, unique: Bool = false,
                          primaryKey: Bool = false, dbIndex: Bool = false, dbColumn: String? = nil)
}
```

Two vocabularies produce the same struct:

- `Field(V.self, ...)` for any `SQLite.Value` type, including the client's custom ones.
  This is the form to use in a SQLite.swift code base: a field declared as
  `Field(String.self)` is read with `SQLite.Expression<String>`.
- Django-named factories that reproduce Django's SQLite column types, for parity tests
  and for porting Django migrations:

| Factory | Declared type | Extra |
|---|---|---|
| `.auto()`, `.bigAuto()`, `.smallAuto()` | `integer` | `PRIMARY KEY AUTOINCREMENT` |
| `.integer()`, `.bigInteger()`, `.smallInteger()` | `integer`, `bigint`, `smallint` | |
| `.positiveInteger()`, `.positiveBigInteger()`, `.positiveSmallInteger()` | `integer unsigned`, `bigint unsigned`, `smallint unsigned` | `CHECK ("col" >= 0)` |
| `.boolean()` | `bool` | |
| `.char(maxLength:)`, `.slug(maxLength:)` | `varchar(n)` | slug: `dbIndex` defaults to true |
| `.text()`, `.json()` | `text` | JSON: `CHECK (JSON_VALID("col") OR "col" IS NULL)` |
| `.float()`, `.decimal()` | `real`, `decimal` | |
| `.date()`, `.dateTime()`, `.time()`, `.duration()` | `date`, `datetime`, `time`, `bigint` | |
| `.binary()`, `.uuid()` | `BLOB`, `char(32)` | |
| `.foreignKey(to:onDelete:onUpdate:toField:dbConstraint:deferrable:)`, `.oneToOne(...)` | the target field's related type, Django's `rel_db_type`: `integer` for an `.auto()` target, `bigint` for `.bigAuto()`, the signed type for a positive integer, otherwise the target's own type | `REFERENCES ... DEFERRABLE INITIALLY DEFERRED` by default, as Django's SQLite backend emits; `dbIndex` defaults to true; `ON DELETE` only when `onDelete` is given; one-to-one adds `UNIQUE` |
| `.generated(expression:outputField:dbPersist:)` | type of `outputField` | `GENERATED ALWAYS AS (...) STORED \| VIRTUAL` |
| `.compositePrimaryKey(_ fields: String...)` | none | table-level `PRIMARY KEY (...)` |

`FieldDefault` is `.notProvided`, `.value(Binding?)` or `.callable(reference:, body)`.
Its role is the one it has in Django migrations: the value used to backfill existing
rows in `AddField` and in a null to not-null `AlterField`, after which it is dropped
from the column unless `dbDefault` is set. `effectiveDefault` is ported, including the
rule that a not-null field with `blank` and `emptyStringsAllowed` backfills with `''`
(`X''` for a blob), which is also why the autodetector does not ask for a default in
that case. A callable default carries the Swift expression that names it, because
closures cannot be serialized (the same reason Django refuses lambdas).

`FieldRelation.onDelete` and `onUpdate` are database actions (`TableBuilder.Dependency`
from the fork). Django 6.1's `DB_CASCADE`, `DB_SET_NULL`, `DB_SET_DEFAULT` map to
`.cascade`, `.setNull`, `.setDefault`. Django's Python-emulated `CASCADE` has no
counterpart here because nothing emulates it; `ON UPDATE` has no counterpart in Django
and is an addition.

#### SQL fragments, indexes, constraints

```swift
/// A SQL fragment captured from a type-safe expression. Equality is on the rendered SQL.
public struct SQLFragment: Hashable, Sendable, Expressible, CustomStringConvertible {
    public init(_ expressible: Expressible)
    public init(_ template: String, _ bindings: [Binding?])     // the form generated code uses
    public let template: String
    public let bindings: [Binding?]
}

public struct Index: Equatable, Sendable {
    public init(fields: [String] = [], expressions: [Expressible] = [], name: String? = nil,
                condition: Expressible? = nil)       // "-field" means DESC, as in Django
    public mutating func setName(with model: ModelState)        // Index.set_name_with_model
}

public protocol Constraint: Sendable {               // BaseConstraint
    var name: String { get }
    func deconstruct() -> Deconstructed
    /// `constraint_sql`: adds the constraint to a CREATE TABLE under construction.
    /// Returns false when it cannot be part of the table definition.
    func define(in builder: TableBuilder, _ model: ModelState, _ state: ProjectState) throws -> Bool
    /// `create_sql` / `remove_sql`: the statement for an existing table, or nil to remake it.
    func createSQL(_ model: ModelState, _ state: ProjectState) throws -> String?
    func removeSQL(_ model: ModelState, _ state: ProjectState) throws -> String?
}
public struct CheckConstraint: Constraint { public init(condition: Expressible, name: String) }
public struct UniqueConstraint: Constraint {
    public init(fields: [String] = [], expressions: [Expressible] = [], name: String,
                condition: Expressible? = nil)
}
```

Conditions are written with the SQLite.swift DSL (`position >= 0`) and stored as
template plus bindings, never as text with inlined values, because the fork's `asSQL()`
treats every `?` in a template as a placeholder and traps when the bindings run out.
Registration therefore checks that a fragment has as many `?` as bindings; a template
may contain `?` only as a placeholder.

A constraint puts itself into a `CREATE TABLE` through the public `TableBuilder`
(`check`, `unique`, `foreignKey`, and their named forms from G8). A client-defined
constraint type does the same. The fork's builders return rendered `String`s, not
expressions, so every statement the editor handles is a `String`.

Names are ported bit for bit so that a database migrated by Django and one migrated by
this package have identical object names: `names_digest` (MD5, first n hex digits,
implemented in pure Swift in `Helpers.swift`, non-cryptographic use),
`_create_index_name` (`<table>_<columns>_<digest><suffix>`, limit 200),
`Index.set_name_with_model` (`<table[:11]>_<column[:7]>_<digest6>_idx`, limit 30), the
`_uniq` and `_idx` suffixes, and the `D` prefix rule.

### 4.5 Schema editor

`SchemaEditor` is `BaseDatabaseSchemaEditor` and `sqlite3.DatabaseSchemaEditor` in one
class, working on `ModelState`.

```swift
extension Connection {
    /// `with connection.schema_editor(atomic=..., collect_sql=...) as editor:`
    public func schemaEditor<T>(settings: MigrationSettings = .init(), atomic: Bool = true,
                                collectSQL: Bool = false, beforeCommit: (() throws -> Void)? = nil,
                                _ block: (SchemaEditor) throws -> T) throws -> T
}

public final class SchemaEditor {
    public let connection: Connection
    public let settings: MigrationSettings      // alias and routers, for allowMigrate
    public let collectSQL: Bool
    public private(set) var collectedSQL: [String]
    public let atomicMigration: Bool

    public func execute(_ sql: String, _ bindings: [Binding?]? = nil) throws

    public func createModel(_ model: ModelState, in state: ProjectState) throws
    public func deleteModel(_ model: ModelState) throws
    public func alterDbTable(_ model: ModelState, _ old: String, _ new: String) throws
    public func alterDbTableComment(_ model: ModelState, _ old: String?, _ new: String?) throws
    public func alterUniqueTogether(_ model: ModelState, _ old: Set<[String]>, _ new: Set<[String]>) throws
    public func alterIndexTogether(_ model: ModelState, _ old: Set<[String]>, _ new: Set<[String]>) throws
    public func addField(_ model: ModelState, _ name: String, _ field: Field, in state: ProjectState) throws
    public func removeField(_ model: ModelState, _ name: String, in state: ProjectState) throws
    public func alterField(_ model: ModelState, _ name: String, from old: Field, to new: Field,
                           newName: String? = nil, in state: ProjectState, strict: Bool = false) throws
    public func addIndex(_ model: ModelState, _ index: Index) throws
    public func removeIndex(_ model: ModelState, _ index: Index) throws
    public func renameIndex(_ model: ModelState, _ old: Index, _ new: Index) throws
    public func addConstraint(_ model: ModelState, _ constraint: any Constraint, in state: ProjectState) throws
    public func removeConstraint(_ model: ModelState, _ constraint: any Constraint, in state: ProjectState) throws
}
```

`execute` is the only way a statement reaches the database, and it never traps. It
prepares the statement, compares `Statement.parameterCount` (G7) with the number of
bindings, rejects binding types SQLite.swift cannot bind, and throws
`MigrationError.binding` in either case. `Statement.bind` in SQLite.swift calls
`fatalError` for both, which gate Q11 does not allow for input that comes from a
migration.

**Session protocol** (`__enter__` and `__exit__`), in order:

1. Remember `foreignKeys` and `legacyAlterTable`. Set `foreignKeys = false` and read it
   back. If it still reads on, throw `MigrationError.notSupported` with Django's message
   ("SQLite schema editor cannot be used while foreign key constraint checks are enabled
   ..."). That happens inside a transaction, where the pragma is a no-op. As in Django,
   an editor may run inside an outer transaction if foreign keys were switched off
   before that transaction began.
2. Set `legacyAlterTable = false` (Apple's system SQLite defaults it to on, which
   prevents atomic renames; Django sets the same pragma for the same reason).
3. If `atomic`: `BEGIN`, or `SAVEPOINT` when `connection.isInTransaction` (G7).
4. Run the block. On error: roll back if atomic, restore pragmas, rethrow that error
   (V5).
5. `PRAGMA foreign_key_check`, through `foreignKeyViolations` (G7). A violation rolls
   back and throws `MigrationError.integrity` with Django's message ("The row in table
   '...' with primary key '...' has an invalid foreign key: ...").
6. Execute deferred SQL.
7. Call `beforeCommit` (the executor records the migration here, V4).
8. If `atomic`: `COMMIT` or `RELEASE`. Restore pragmas.

**Deferred SQL.** `DeferredStatement` is `ddl_references.Statement`: a structured
description (kind, table, columns, index name, predicate) that the fork's builders
render to a `String` only when it runs. That is what lets `deleteModel`, `removeField`,
`alterDbTable` and a column rename drop or rewrite pending statements, as
`references_table`, `references_column`, `rename_table_references` and
`rename_column_references` do in Django.

**Statement choice** is Django's, rule for rule:

| Call | Direct statement when | Otherwise |
|---|---|---|
| `addField` | the field is nullable, not unique, not a primary key, has no effective default, and any `dbDefault` is a literal: `ALTER TABLE ... ADD COLUMN` | remake |
| `removeField` | not a primary key, not unique, not indexed, no foreign key constraint: `ALTER TABLE ... DROP COLUMN` | remake |
| `alterField` | `_field_should_be_altered` is false: nothing. Only the column name changed, the column SQL is otherwise equal and no foreign key constraint is involved: `ALTER TABLE ... RENAME COLUMN` | remake, then remake every table with a foreign key to this column if the column is unique and its type or collation changed |
| `alterDbTable` | names differ beyond case: `ALTER TABLE ... RENAME TO` | nothing |
| `addIndex`, `removeIndex` | always `CREATE INDEX` / `DROP INDEX` (expression and partial indexes are supported) | |
| `renameIndex` | drop, then create | |
| `addConstraint`, `removeConstraint` | unique constraint with a condition or expressions: `CREATE UNIQUE INDEX` / `DROP INDEX` | remake |
| `alterUniqueTogether`, `alterIndexTogether` | `CREATE [UNIQUE] INDEX`. Removal follows `_delete_composed_index`: cancel the creating statement if it is still deferred; otherwise look the index up by columns through introspection, ignoring the names of declared indexes and constraints; if several match, prefer the default `_uniq` name; fail with "Found wrong number (n) of constraints for table(columns)" unless exactly one remains | |
| `addField`, `removeField`, `alterField` of a `.compositePrimaryKey` | always nothing. As in Django, a table's composite key changes when a member column is altered or the old key column is removed, which remakes the table from the new state | |

Modifying a generated column raises the same `ValueError` text as Django.

**Remake** (`_remake_table`): build the new `ModelState` (created, altered and deleted
fields applied; primary key hand-over; `unique_together` mapped through the renames;
indexes on a deleted field dropped; all other indexes and constraints carried over
unchanged), then:

```sql
CREATE TABLE "new__T" (...)                                   -- from the new ModelState
INSERT INTO "new__T" ("a", "b") SELECT "a", coalesce("b", 0) FROM "T"
DROP TABLE "T"
ALTER TABLE "new__T" RENAME TO "T"
CREATE INDEX ...                                              -- all deferred SQL of the session
```

The copy projection is Django's mapping: unchanged columns by name, a new column by its
effective default or database default, a null to not-null change by
`coalesce(old, default)`, generated columns skipped. Exactly one `INSERT ... SELECT` is
issued; no row is read into Swift. As in Django, the remake ends by executing every
deferred statement pending in the session, not only those of `T`, and empties the list.
`index_together` indexes are not recreated by a remake; that is what Django does for
this legacy option, and it is kept.

**Dependent objects (V7).** Before `DROP TABLE "T"` the editor reads `sqlite_schema` and
collects (a) every trigger whose `tbl_name` is `T`, and (b) every trigger and view whose
SQL contains `T` as an identifier token. It drops them, performs the swap, and recreates
them from the captured SQL in their original order. Two refinements:

- If the remake renames or deletes a column and a captured statement mentions the old
  column name as an identifier token, the editor throws
  `MigrationError.dependentObjectNeedsRewrite(object:column:)` instead of recreating a
  statement that would only fail later, when the trigger fires. The migration author
  then brackets the change with `DeleteTrigger` and `CreateTrigger`.
- The token scan is deliberately conservative: a false positive costs one unnecessary
  drop and create; a false negative is impossible for correctly quoted or unquoted
  identifiers.

This is not optional. Measured for this design on Apple's system SQLite 3.54.0 with
`legacy_alter_table = OFF` (the setting Django uses and this editor sets): after
`DROP TABLE "T"`, the statement `ALTER TABLE "new__T" RENAME TO "T"` fails with
`error in view v: no such table: main.T` when a view selects from `T`, and with
`error in trigger t: no such table: main.T` when a trigger on another table mentions
`T` in its body. Django's procedure therefore cannot rebuild a table that any view or
foreign trigger refers to; ZTronDataModel has such triggers. With
`legacy_alter_table = ON` (Apple's default, also measured) that rename succeeds, but
SQLite then documents that a real table rename no longer rewrites references inside
triggers and views, so the pragma cannot simply be left on.
The integration tests of M4 run these scenarios on both the system SQLite and the
embedded one (`SQLiteSwiftCSQLite` trait).

**Collect mode.** With `collectSQL` nothing is executed; statements are appended with a
trailing `;`, bindings inlined with a port of Django's `quote_value` (the fork's
transcoder is internal), and table renames are tracked so that later introspection
targets the still-existing old name (`collected_table_renames`).

### 4.6 Executor transaction model

`can_rollback_ddl` is true for SQLite, so the rules of `Migration.apply` reduce to:

- `migration.atomic == true`: one transaction per migration, opened by the editor.
- `migration.atomic == false`: no outer transaction; an operation runs in its own
  transaction when `operation.atomic == true`, which only `RunSwift(atomic: true)` is.
  This is the escape hatch for data migrations that must commit in batches.

Nested atomic blocks are `SAVEPOINT` / `RELEASE` when `connection.isInTransaction` is
true and `BEGIN` / `COMMIT` otherwise. The small internal `atomic` helper issues those
statements itself instead of calling `Connection.transaction` or `Connection.savepoint`:
their error path runs the rollback with `try`, so when SQLite has already ended the
transaction (disk full, `RAISE(ROLLBACK)`) the rollback's own error would replace the
one V5 promises to rethrow.

For a non-atomic migration the history row is written after the deferred SQL, outside
any transaction, as in Django. The atomicity guarantees of this document (G-3, V4, Q7)
are about atomic migrations, which is the default.

Foreign key checking after each migration scans the whole database, as in Django. An
opt-in `settings.foreignKeyCheck = .affectedTables` checks only the tables a migration
created, remade or altered plus every table with a foreign key to one of them, and falls
back to the full check when the migration contains `RunSQL` or `RunSwift`. The default
is `.full` (parity).

### 4.7 Router, signals, settings

```swift
public protocol MigrationRouter: Sendable {
    /// `nil` means no opinion, as a Django router returning None.
    func allowMigrate(database: String, appLabel: String, modelName: String?,
                      hints: [String: String]) -> Bool?
}

public struct MigrationSettings: Sendable {
    public var migrationsTable = "ztron_migrations"
    public var databaseAlias = "default"
    public var routers: [any MigrationRouter] = []
    public var swappable: [String: ModelReference] = [:]     // setting name -> "app.Model"
    public var defaultAutoField: Field = .bigAuto()          // DEFAULT_AUTO_FIELD
    public var foreignKeyCheck: ForeignKeyCheckScope = .full
}
```

`MigrationSignals` holds `preMigrate` and `postMigrate` receiver lists. A receiver gets
the app config, verbosity, interactivity, the database alias, the plan and a lazily
built `StateSchema`; receivers are called once per registered app, in registry order.

### 4.8 Commands and output

Each command is a struct holding its options, with `execute(output:)`:

```swift
public struct MigrateCommand {
    public var appLabel: String?, migrationName: String?
    public var interactive = false, fake = false, fakeInitial = false, plan = false
    public var runSyncdb = false, checkUnapplied = false, prune = false, verbosity = 0
    public init(registry: MigrationRegistry, connection: Connection)
    @discardableResult public func execute(output: CommandOutput = SilentOutput()) throws -> CommandResult
}
```

`CommandOutput` receives text with a style (`migrateHeading`, `migrateLabel`, `success`,
`warning`, `notice`, `error`) and an ending; `StandardOutput` renders ANSI colour on a
terminal, `BufferedOutput` is for tests. `CommandResult.exitCode` carries the `1` that
`--check` produces in Django. `MigrationError.command` is `CommandError`.

Defaults differ from the command line in one respect only: the Swift structs default to
verbosity 0 and non-interactive, because their main caller is an app at launch. The CLI
front end (`MigrationsCommandLine`, authoring product) applies Django's defaults
(verbosity 1, interactive) and parses Django's flags with a small hand-written parser.
A client that wants `swift run AppMigrations migrate ztron 0003` adds a five-line
executable target calling `MigrationsCommandLine.main(registry:connections:)`, where
`connections` maps aliases to connections and `--database` picks one.

`sqlmigrate` loads with `replaceMigrations: false`, wraps output in `BEGIN;` and
`COMMIT;` for atomic migrations, and writes "No operations found." to the error stream.
`showmigrations --list` prints `[X]`, `[ ]`, `[-]`, "(n squashed migrations)" and
"(no migrations)"; `--plan` prints dependencies at verbosity 2.

### 4.9 Autodetector and client-supplied dependencies

Ported: the two key sets (old, new, kept; unmanaged models tracked separately), rename
detection for models and fields through the questioner, all generators in Django's
order, `deep_deconstruct`, `only_relation_agnostic_fields`, the `altered_indexes` and
`altered_constraints` caches, `_constraint_should_be_dropped_and_recreated`,
`arrange_for_graph` (numbering, `initial`, naming, chaining to the app's leaf),
`_trim_to_apps`, `parse_number`.

Generator order (Django's `_detect_changes`, minus proxies and managers):

```text
[extensions, 4.11: drop the triggers and views that were deleted or whose definition changed]
-> renamed models -> deleted models -> created models -> altered options
-> altered table comments -> [compute renamed fields, altered indexes, altered constraints]
-> removed constraints -> removed indexes -> renamed fields -> renamed indexes
-> removed unique_together -> removed fields -> added fields -> altered fields
-> altered order_with_respect_to -> altered unique_together -> added indexes
-> added constraints -> altered constraints -> altered db_table
-> [extensions, 4.11: create the triggers and views that are new or whose definition changed]
-> sort -> build migration list -> optimize -> rehearse
```

Dropping changed triggers and views first and creating them last brackets every table
change of the run, which is what section 4.5 requires when a column they mention is
renamed or removed.

**Where dependencies come from.** In Django every generator passes `dependencies=[...]`
to `add_operation`, computed by reading relations. Here `add_operation` asks the
providers the client configured:

```swift
/// `OperationDependency(app_label, model_name, field_name, type)`
public struct OperationDependency: Hashable, Sendable {
    public enum Kind: Sendable {
        case create, remove, alter, removeOrderWithRespectTo, alterFooTogether, removeIndexOrConstraint
    }
    public var appLabel: String
    public var modelName: String
    public var fieldName: String?
    public var kind: Kind
}

public protocol OperationDependencyProvider: Sendable {
    /// What must already have happened before `operation` (generated for `appLabel`) can run.
    func dependencies(of operation: any MigrationOperation, appLabel: String,
                      from: ProjectState, to: ProjectState) -> [OperationDependency]
}
```

Providers compose, and three ship:

- `NoDependencies`, the default. Operations keep generator order; each app gets one
  migration chained to its current leaf; no cross-app dependency is produced.
- `RelationalDependencies`, opt-in, described below.
- `DeclaredDependencies`, the programmatic input:

```swift
var dependencies = DeclaredDependencies()
dependencies.model("ztron", "Gallery", dependsOn: ("ztron", "Tool"))
dependencies.model("guides", "Walkthrough", dependsOn: ("ztron", "Gallery"))      // cross-app
dependencies.field("ztron", "Label", "image", dependsOn: ("ztron", "VisualMedia"))
dependencies.migration(app: "guides", dependsOn: ("ztron", "0007_gallery_rating")) // explicit
```

  A model or field declaration is translated mechanically, by a fixed table, into the
  `OperationDependency` values Django would have attached: `create` of the target for a
  `CreateModel` or `AddField` of the dependent, `remove` of the dependent for a
  `DeleteModel` of the target, and so on. A `migration` declaration is appended verbatim
  to the generated migration's `dependencies`.

**What consumes them, unchanged from Django:** `check_dependency` (all six kinds),
`_sort_migrations` (per app, with a port of CPython's `graphlib.TopologicalSorter`
`static_order`, so ties resolve in the same order), `_build_migration_list` (the
chop loop that splits an app's operations into several migrations when a cross-app
dependency is not yet satisfied, falling back to the other app's leaf or `__first__`),
and swappable resolution through `MigrationSettings.swappable`.

**What generator order alone guarantees.** Django's generators already emit every
`CreateModel` of a run ahead of the relational `AddField`s
(`add_operation(..., beginning=True)`), and removed constraints, indexes and
`unique_together` ahead of removed fields. Together with the optimizer, which folds the
`AddField`s back into the `CreateModel`s wherever `references_model` allows, that makes
the common single-app diff valid with no dependencies at all: new tables with ordinary
foreign keys between them, added and removed columns, indexes and constraints.

Django needs its sort in four situations inside one app. Without
`RelationalDependencies` they need a declaration:

| Situation | Without a declaration |
|---|---|
| A new model whose primary key is a foreign key to another new model, or which names another new model in `bases` | `CreateModel` can precede the model it refers to; fails |
| A generated column that uses a column added in the same run | its `AddField` can precede the other column's; fails |
| The field named by `orderWithRespectTo` is removed together with the option | `RemoveField` precedes `AlterOrderWithRespectTo`; still applies, because the editor works from state |
| A model is deleted together with the foreign keys other models have to it | `DeleteModel` precedes those `RemoveField` operations; still applies, because foreign keys are off during a migration |

Across apps every reference needs a declaration or `RelationalDependencies`, because
only a migration dependency orders two apps.

**Rehearsal (V11).** An under-declared set can therefore produce an order that does not
apply, which Django's inference cannot. So `makemigrations` (including `--merge`,
`--update` and `--dry-run`), `squashmigrations` and `optimizemigration` apply what they
produced to an in-memory database before writing anything. The database is built from
the current project state with `createModel` (no history replay); `RunSQL` and
`RunSwift` are skipped. If a migration fails, nothing is written and the command reports
the operation, the underlying error and the declaration that fixes it; for a reference
that cannot be resolved that is `MigrationError.unresolvedRelation`, naming the field
and the missing model. Hand-written migrations get the same check from a `rehearse()`
helper for the client's tests.

**Django's derivation, opt-in (M12b).** `RelationalDependencies` ports
`_get_dependencies_for_foreign_key`, `_get_dependencies_for_generated_field`,
`_get_generated_field_dependencies_for_removed_field`, `_get_dependencies_for_model`
and the dependency lists inside the generators. It reads only the relations the client
declared in the state, and it treats a `ForeignKeyConstraint` as a relation, as section
4.11 does everywhere else. With it, none of the four rows above and no cross-app model
reference needs a declaration; `DeclaredDependencies` stays necessary for what the state
cannot show (trigger bodies, views, `RunSQL`). It is off by default because of D1, and
a client switches it on per command:

```swift
var command = MakeMigrationsCommand(registry: registry, connection: db)
command.dependencies = [RelationalDependencies(), declared]     // default: []
```

The dependencies of an operation are the union of what the listed providers return.
`MigrateCommand`'s `changeDetector` hook (section 3.4) takes the same list, so that
the "changes not yet reflected in a migration" hint agrees with what `makemigrations`
would produce.

One input differs from Django's. For a generated column Django reads the fields its
expression object refers to; here the expression is stored as SQL, so the provider uses
the identifier scan of section 4.11: a field of the same model whose column name occurs
in the expression counts as referenced. A false positive only adds an ordering
constraint between two columns of one table.

The rehearsal stays on with this provider. It is then a second line of defence rather
than the first.

### 4.10 Questioner and writer

Questioner methods: `askInitial`, `askNotNullAddition`, `askNotNullAlteration`,
`askRename`, `askRenameModel`, `askMerge`, `askUniqueCallableDefaultAddition`. The
interactive implementation reads through an injectable `PromptIO`, prints Django's
prompts and option lists, and offers the same choices (provide a one-off default, quit,
and for alterations "ignore for now"). Where Django evaluates a Python expression, the
prompt accepts one SQL literal (number, `'string'`, `X'blob'`, `NULL`, `TRUE`, `FALSE`,
`CURRENT_TIMESTAMP`, `CURRENT_DATE`, `CURRENT_TIME`) and re-prompts on anything else
(V10). Typing `exit` or interrupting the prompt ends the command with exit code 1, the
quit option with 3, and under `--dry-run` the prompts are skipped, all as in Django. The
non-interactive implementation logs the reason, ends the command with exit code 3 for a
not-null addition, and answers "not provided" for a not-null alteration.

`askInitial` replaces Django's look into the migrations directory with the registry: it
is true for an app named on the command line, true for an app registered with an empty
migration list, and the default (false) for an unmigrated or unknown app and for an app
that already has migrations.

The writer turns a `Migration` into one Swift file plus an updated per-app index file:

```swift
// Generated by ZTronMigrations 1.0.0 on 2026-11-14 16:20

import SQLite
import ZTronMigrations

extension ZTronSchema {
    static let migration0002GalleryRating = Migration(
        "0002_gallery_rating", appLabel: "ztron",
        dependencies: [("ztron", "0001_initial")],
        operations: [
            AddField("Gallery", "rating", Field(Double.self, null: true))
        ]
    )
}
```

- File name `<migration name>.swift` in `AppConfig.migrationsDirectory`; the constant is
  the migration name in lower camel case with a `migration` prefix, so generated code
  passes the package's own SwiftLint configuration.
- `Migrations.swift` in the same directory lists the app's constants in order. It is the
  replacement for directory discovery and is regenerated on every write.
- The enclosing namespace comes from `AppConfig.migrationsNamespace`.
- `--no-header` omits the first line. `--update`, `--merge`, `--empty` and `--dry-run`
  behave as in Django, including deleting the previous leaf's file on `--update`.
- Serialization goes through `Deconstructed`. `SQLFragment` is written as
  `SQLFragment("(\"position\" >= ?)", [0])`. `Serializer.register` lets clients teach
  the writer their own `DeconstructedValue` types, as `MigrationWriter.register_serializer`.
- `RunSwift` code and callable defaults are written by reference
  (`MigrationCode("Backfill.galleryPositions", Backfill.galleryPositions)`). An anonymous
  closure cannot be written and is refused with Django's lambda error ("Cannot serialize
  function"). Django's "functions need manual copying" notice has no counterpart: the
  Swift compiler resolves the reference (section 3.3).

### 4.11 Extensions: SQLite features beyond Django

The counterpart of `django.contrib.postgres.operations`. Everything here goes through
the same operation protocol, state, optimizer, autodetector and writer.

| Addition | Shape | Notes |
|---|---|---|
| `ForeignKeyConstraint(fields:to:toFields:onUpdate:onDelete:deferrable:name:)` | a `Constraint` | Composite foreign keys. Used with `AddConstraint`, `RemoveConstraint`, `AlterConstraint`. Rendered with G8's named, deferrable form of G1's array `foreignKey`. Not deferrable unless asked. Adding or removing one remakes the table. |
| `ModelOptions.withoutRowid`, `.strict` | options | Rendered by G8. Changing either remakes the table. `strict` needs SQLite 3.37. |
| `CreateTrigger(name, on:, sql:, dependsOn:)`, `DeleteTrigger(name)` | operations | `sql` is the statement returned by G2's `createTrigger`. State keeps triggers per app. `CreateTrigger` followed by `DeleteTrigger` reduces to nothing. |
| `CreateView(name, sql:, dependsOn:)`, `DeleteView(name)` | operations | `sql` is the statement returned by `View.create(query)`. Same reduction. |
| `AppConfig.triggers`, `AppConfig.views` | declarations | Diffed by the autodetector: a changed definition yields a delete at the start of the run and a create at its end (section 4.9). |

Triggers and views are kept as the rendered statement, because that is what the fork's
builders return and what the writer can serialize. The statement is executed as is;
after it ran, the operation checks that an object of the declared name and kind exists
and throws `MigrationError.badMigration` otherwise.

`dependsOn` is a client declaration, consistent with D1: the package does not parse
trigger bodies or view queries to find the tables they touch. It is used for ordering by
`DeclaredDependencies`. Preservation during a table remake does not depend on it; that
uses the token scan of section 4.5.

A `ForeignKeyConstraint` is a relation everywhere Django looks at `remote_field`:

- the relations map of `ProjectState` includes it, keyed by constraint name;
- `renameModel` repoints its `to`; `renameField` rewrites `fields` on the owning model
  and `toFields` on the models that reference the renamed column;
- `referencesModel` and `referencesField` of `CreateModel`, `AddConstraint` and the
  field operations take it into account, so the optimizer does not move an operation
  across the model or column it points at;
- when a referenced unique or primary-key column changes type or collation, the tables
  that reference it through a constraint are remade, like those that reference it
  through a field.

The same conservative rule answers `referencesField` for a generated column or a check
condition, which are stored as SQL: the answer is yes when the name occurs in the
fragment as an identifier token. Django's contract for that method is "if in doubt,
return True".

---

## 5. ZTronSQLiteSwift: what this design adds to the fork plan

Specified in section 9 of `SQLITE_SWIFT_FORK_PLAN.md`, in that file's format.

| Package | Content | Needed by |
|---|---|---|
| G7 | `Connection.legacyAlterTable`, `Connection.isInTransaction`, `Connection.foreignKeyViolations(table:)`, `Connection.isComplete(_:)`, `Statement.parameterCount`, a public `SQLiteVersion` initializer | schema editor session, foreign key check, non-trapping `execute`, splitting `RunSQL` scripts, the 3.35 and 3.37 checks |
| G8 | Type-erased DDL entry points: column from a runtime description, named `CHECK` and `UNIQUE`, deferrable and named foreign keys, generated columns, `STRICT`, `renameColumn`, `dropColumn`, index with explicit name and `WHERE`, `insert(columns:query)` | every statement the schema editor emits |
| G9 | Tests only: raise the fork's line coverage from the measured 92.26% to at least 97.5% | requirement G-4 |

Already covered by the existing plan and used here: G1 (composite keys of any arity) and
G2 (triggers). G3 to G6 are not needed by this package.

The existing `SchemaChanger` of SQLite.swift is deliberately not used. It rebuilds a
table from introspection through `TableDefinition`, which holds columns and indexes
only: table-level `CHECK` constraints are not carried over, a composite foreign key is
split into one single-column `REFERENCES` per column, and a composite primary key is
rendered as one `PRIMARY KEY` clause per column. Run against a two-column primary key at `fa0763a`, its
rebuild fails with `table "tmp_gallery" has more than one primary key`. Every
ZTronDataModel table has a composite primary key. The schema editor instead remakes
from `ModelState`, which is also what Django does.

---

## 6. Open points that need you

D1 was closed on 2026-11-14 (section 0). Still open:

1. D2: whether implicit many-to-many (M18) is wanted at all.
2. The fork keeps the module name `SQLite`. If any other package in the ZombieTron graph
   depends on upstream `stephencelis/SQLite.swift`, SwiftPM will see two modules named
   `SQLite` and refuse to build. Every ZTron package must depend on the fork, or the
   fork's module must be renamed (which costs upstream mergeability).

---

## 7. Coding conventions (binding for both packages)

"Same coding conventions and style as the original repo" is made checkable here. The
rules were extracted from SQLite.swift at `fa0763a`; each one names the upstream file
that is its reference example.

### 7.1 Enforced by tools

- SwiftLint 0.63.1 (the version pinned in the fork's `Makefile`), `--strict`, with the
  fork's `.swiftlint.yml` copied unchanged: line 150, function body 60, type body 350,
  file 500 with comment-only lines ignored, `shorthand_optional_binding` opted in, and
  the same disabled rules and identifier exclusions. Tests use the fork's
  `Tests/.swiftlint.yml` (limits 1000 / 200 / 1000, `force_cast`, `force_try` and
  `identifier_name` off).
- ZTronMigrations may add rules to its copy and may not remove any. It adds
  `missing_docs` and `force_unwrapping` for `Sources/`.
- `swift test -Xswiftc -warnings-as-errors`, as upstream's macOS CI job runs it, and
  Swift language mode 6. ZTronMigrations uses the flag on Linux too.

### 7.2 Checked in review

| # | Rule | Reference in SQLite.swift |
|---|---|---|
| 1 | A new file holds one main type and is named after it. Extensions of a type live in `Type+Topic.swift`. Folders are areas. Upstream's older files are not all like this (`Typed/Query.swift` declares 15 public types); they are left alone. | `Core/Connection+Pragmas.swift`, `Typed/Query+with.swift` |
| 2 | Upstream's header practice is mixed: older files and a few newer ones (`Core/Backup.swift`, `Typed/Query+with.swift`) carry the 2014 MIT header, while `Schema/*`, `Typed/WindowFunctions.swift`, `Core/Connection+Aggregation.swift` and every test file have none. An existing header is never removed or changed. New files, in the fork and in ZTronMigrations, have no header and start with their imports; the licence is in `LICENSE.txt`. | `Schema/SchemaChanger.swift`, `Typed/WindowFunctions.swift` |
| 3 | Four spaces, K&R braces, no trailing commas. New files have no blank line after an opening brace; when editing an old file, match that file. `// MARK: - Title` separates groups. | `Schema/SchemaDefinitions.swift`, `Typed/Schema.swift` |
| 4 | Single-expression bodies omit `return`. `guard let x else` shorthand. | `Core/Connection+Pragmas.swift` |
| 5 | `///` summary line, then `- Parameters:` with one nested item per parameter, `- Returns:`, `- Throws:`. Behaviour that comes from SQLite's documentation is a `//` comment that quotes it with its URL. | `Core/Connection.swift` (`transaction`), header of `Schema/SchemaChanger.swift` |
| 6 | Value types by default: `struct`, `Equatable`, `Sendable`. A class only for an object that owns a connection or accumulates builder state, and then `final` (upstream's `TableBuilder` is; its `SchemaChanger` and `SchemaReader` are not, new classes are). Enums carry the SQL keyword as raw value. | `Schema/SchemaDefinitions.swift`, `TableBuilder`, `TableBuilder.Dependency` |
| 7 | Errors are `enum ...: Error, CustomStringConvertible, Sendable` with the message in `description`. | `Core/Errors.swift` |
| 8 | Inside the fork, SQL is assembled as `[Expressible?]`, `compactMap`, `" ".join(...)`, with keywords through `Expression<Void>(literal:)`. Those helpers (`join`, `quote`, `wrap`, `transcode`, `asSQL`) are internal to module `SQLite`. ZTronMigrations therefore builds statements with the fork's public builders only, quotes an identifier with `Expression<Void>(name).template`, composes a fragment with the public `Expression(_:_:)` initializer (library-quoted parts in the template, values in the bindings), and keeps a private `join` of its own. In both packages a client value never reaches SQL text by interpolation. | `definition(...)` in `Typed/Schema.swift`, `Helpers.swift` |
| 9 | Version-dependent behaviour is an enum of features with `isSupported(by:)`, and the owning type accepts a version so tests can force either path. `SQLiteFeature` is internal to the fork; ZTronMigrations has its own, with one case (`STRICT`). | `Core/SQLiteFeature.swift`, `SchemaChanger.init(connection:version:)` |
| 10 | Scoped work takes a closure; cleanup is `defer` or `do`/`catch`. | `Connection.transaction`, `SchemaChanger.disableRefIntegrity` |
| 11 | XCTest only. `class <Subject>Tests`. Methods are `test_<subject>_<behaviour>`, the form of 301 of upstream's 502 tests (`test_ntile_wrapsExpressionWithOverClause`); the all-snake-case form of the `Schema/` tests (`test_drop_column_legacy`) is equally acceptable. An expression is asserted with `assertSQL(expected, expressible)`. A statement that a builder returns as `String` is asserted with `XCTAssertEqual`, as `Schema/SchemaTests.swift` does throughout; handing such a `String` to `assertSQL` compares against a quoted literal. Executed statements are asserted through the trace hook. Shared fixtures are globals in `TestHelpers.swift`. `assertSQL` and `SQLiteTestCase` are upstream test-target code built on `@testable import`; ZTronMigrations has its own `MigrationTestCase` on public API. | `Tests/SQLiteTests/TestHelpers.swift`, `Schema/SchemaTests.swift`, `Schema/SchemaChangerTests.swift` |
| 12 | Each change adds a bullet to `CHANGELOG.md` in upstream's form (`* Text ([#NNN][])` under a release heading `x.y.z (dd-mm-yyyy), [diff][diff-x.y.z]` underlined with `=`, link definitions at the end of the file) and a section in the single-page `Documentation/Index.md` with a table-of-contents entry. | `CHANGELOG.md`, `Documentation/Index.md` |

### 7.3 Translating Python

- `snake_case` becomes `lowerCamelCase`. Class names are kept, except `Operation`
  (`MigrationOperation`) and `RunPython` (`RunSwift`).
- Parameter names are Django's. Leading positional parameters of a Django constructor
  are unlabelled in Swift.
- Messages are Django's text, verbatim, with `python manage.py <command>` shortened to
  the command name (V15).
- Where Django sorts, sort by the same key. Where Django relies on dict insertion order,
  use an ordered collection. No result may depend on `Dictionary` or `Set` iteration.
- A Python function longer than 60 lines is split along its comment paragraphs into
  private helpers named after what the comment says.
- Every ported function carries `// Django: <module>.<qualified name>`. Reviewers and
  future upgrades diff against that reference.

---

## 8. Requirements

### 8.1 Coverage

- Metric: line coverage reported by `llvm-cov` for the files under `Sources/`, from
  `swift test --enable-code-coverage` on macOS with default traits.
- Gate: at least **97.5%** for each package; for ZTronMigrations also at least 97.5% for
  each of its two library targets taken alone; at least 90% for every single file.
  Region coverage at least 90% for ZTronMigrations (reported only for the fork).
- No exclusion list. A line that cannot be reached counts against the 2.5%. A defensive
  branch that cannot be tested is rewritten as a thrown error that can.
- `make coverage` computes and enforces the gate. CI runs it on every pull request.
- Starting point of the fork, measured for this design on 2026-11-14 at `fa0763a`
  (macOS arm64, Swift 6.4): 503 tests, 5 skipped, 0 failures; 5,256 lines, 407 missed,
  **92.26%**; regions 88.16%. At that size the gate allows 131 missed lines, so at least
  276 of the 407 must become covered. Fork package G9 lists them by file.

### 8.2 Performance

Two kinds of requirement. Deterministic bounds (statement counts through the trace
hook, visit counts through internal counters) are asserted in ordinary tests and always
run. Wall-clock budgets live in `Tests/*/Performance`, run with `make perf` in release
mode on the CI macOS runner, and fail above three times the budget. The budgets are
initial values: M17 measures them, may tighten them, and may not loosen one without
sign-off.

The fork's trace hook also fires at the start of every trigger sub-program and reports
the parent statement again. Count-based bounds are therefore asserted only on scenarios
whose statements fire no row triggers, which holds for P3, P4, P6 and P7.

| # | Scenario | Size | Deterministic bound | Budget |
|---|---|---|---|---|
| P1 | Build graph, validate, check for cycles | 10,000 migrations, 30,000 edges | every node and edge visited O(1) times | 50 ms |
| P2 | `forwardsPlan` to a leaf, `backwardsPlan` from a root | same | O(V + E) | 20 ms |
| P3 | `MigrationLoader.buildGraph` | 1,000 migrations, all applied | 2 read statements | 15 ms |
| P4 | `migrate` with nothing to apply (every app launch) | 200 migrations in 10 apps | at most 5 read statements, 0 write statements, no write lock, no `ProjectState` built | 5 ms |
| P5 | Project state at the leaves | 1,000 operations, 100 models, 1,500 fields | copying a state is O(1); a mutation copies one model | 30 ms |
| P6 | First install | 1 migration, 50 tables, 50 indexes | 1 transaction; statements = tables + indexes + at most 30 | 40 ms, in memory |
| P7 | Table remake | 100,000 rows, 8 columns, 3 indexes | exactly 1 `CREATE TABLE`, 1 `INSERT ... SELECT`, 1 `DROP TABLE`, 1 `ALTER TABLE ... RENAME`, 3 `CREATE INDEX`; 0 rows read into Swift | 250 ms, in memory |
| P8 | Optimizer | the 500 operations of a squash | same result and same pass count as Django | 250 ms |
| P9 | Autodetector | 100 models of 15 fields, 5% changed | none | 100 ms |
| P10 | Memory during P7 | 10,000 and 100,000 rows | Swift heap growth is the same for both sizes | none |

The foreign key check after each migration scans the database (parity, section 4.6).
On a large database with many pending migrations that scan dominates. The opt-in
`.affectedTables` scope exists for that case, and has one extra test of its own: on the
whole corpus it must report a violation exactly when the full check does.

### 8.3 Quality gates

| # | Gate |
|---|---|
| Q1 | SwiftLint `--strict` clean. |
| Q2 | Zero warnings in Swift 6 mode on macOS and Linux (`swift test -Xswiftc -warnings-as-errors`); `SystemSQLite` and `SQLiteSwiftCSQLite` both tested, through the forwarding traits of section 2.2; iOS simulator run through `xcodebuild`, as in the fork. |
| Q3 | Coverage, section 8.1. |
| Q4 | Performance, section 8.2. |
| Q5 | Parity, section 8.4: every Django test classified, oracle green. |
| Q6 | Determinism: plans, collected SQL and written source files are byte-identical across two test processes. Swift seeds hashing per process, so the second process is the test. |
| Q7 | Atomicity: for every atomic migration in the test corpus, a failure is injected after each statement in turn. After each injected failure `sqlite_schema`, a content hash of every table, and the history table equal their values before the migration. For a non-atomic migration the same holds per atomic operation. |
| Q8 | Reversibility: for every reversible operation and every corpus migration, apply followed by unapply restores the schema snapshot, and the row data wherever the operation is lossless. |
| Q9 | Optimizer soundness, seeded generator, 10,000 cases: the state after `optimize(operations)` equals the state after `operations`, and the two resulting databases have equal schema snapshots. |
| Q10 | Graph properties on seeded random DAGs: every plan is a topological order of the induced subgraph; a forwards plan followed by the backwards plan to zero leaves nothing applied; replacing then un-replacing leaves the edge set unchanged. |
| Q11 | No trap reachable from client input. `fatalError`, `precondition`, `!`, `try!` and `as!` appear in `Sources/` only under a `swiftlint:disable:next` with a comment stating the invariant. Invalid input produces a `MigrationError`. |
| Q12 | Every public symbol documented. Every example in `Documentation/Index.md` is quoted from a test file that compiles and runs. |
| Q13 | The only dependency is ZTronSQLiteSwift. No global mutable state. No `print`. |
| Q14 | `LICENSE.txt` is MIT and carries Django's BSD-3-Clause notice (the design, the algorithms and the messages are ported from Django) and SQLite.swift's MIT notice. |
| Q15 | Every package passes the adversarial review of section 10 before it is integrated. |

### 8.4 Proving parity

**Traceability.** `Tests/Oracle/django-tests.txt` is generated from tag 6.1.3 and lists
the 1,087 test functions that exercise the framework:

| Django test file | Tests | Owner |
|---|---|---|
| `migrations/test_exceptions.py` | 1 | M1 |
| `migrations/test_graph.py` | 20 | M2 |
| `migrations/test_state.py` | 85 | M3 |
| `migrations/test_deprecated_fields.py` | 1 | M3 |
| `schema/tests.py` | 226 | M4 |
| `backends/test_ddl_references.py` | 29 | M4 |
| `backends/sqlite/tests.py`, class `SchemaTests` | 2 | M4 |
| `migrate_signals/tests.py` | 3 | M8 |
| `migrations/test_operations.py` | 180 | M5 |
| `migrations/test_optimizer.py` | 52 | M5 |
| `migrations/test_loader.py` | 28 | M7 |
| `migrations/test_executor.py` | 24 | M8 |
| `migrations/test_multidb.py` | 10 | M8 |
| `migrations/test_commands.py` | 162 | M10, M14 |
| `migrations/test_questioner.py` | 14 | M11 |
| `migrations/test_autodetector.py` | 176 | M12, M12b |
| `migrations/test_writer.py` | 74 | M13 |

`Documentation/Parity.md` maps each one to a Swift test, or to N/A with one of four
reason codes: `ORM` (section 3.3), `BACKEND` (not SQLite), `PYTHON` (import system,
Python-only value types), `DEVIATION-Vn`. Tests that assert inferred dependencies are
ported with `RelationalDependencies` switched on. `make parity-check` fails when a
Django test is unclassified, when a named Swift test does not exist, or when a reason
is not one of the four.

**Differential oracle.** `Tests/Oracle/scenarios/*.json` describe apps, migrations and a
command sequence in a neutral form limited to the vocabulary both sides share.
`Tests/Oracle/generate.py` (needs Python and `Django==6.1.3`, and never runs in the
normal test pass) builds each scenario as a Django project on a SQLite file, runs it,
and writes an expectation file to `Tests/ZTronMigrationsTests/Resources/Oracle/`. The
Swift test decodes the same scenario, runs it, and compares after every step:

- the plan (keys and direction) and the rows of the history table;
- `showmigrations` text; for `sqlmigrate`, the comment lines and the sequence of
  statement kinds (V8 excludes the statement text itself);
- for failing steps, the error case and its message, after the substitution of V15;
- a schema snapshot: tables, columns including hidden ones, declared types,
  nullability, defaults, primary key order, indexes with columns, uniqueness and
  predicate, foreign keys grouped by constraint, and every object name.

At least 150 scenarios: each operation forwards and backwards; each row of the statement
table in section 4.5; squashes (unapplied, applied, partially applied, nested, replaced
files removed); `--fake`, `--fake-initial`, `--prune`, `--check`, `--plan`, `zero`,
prefix targets; conflicts; inconsistent history; `run_before`; `__first__` and
`__latest__`; non-atomic migrations; irreversible operations. A CI job that has Python
regenerates the expectations and fails on any difference, which catches both drift in
the package and an accidental edit of an expectation file.

**Autodetector.** For pairs of states the oracle also dumps the operations Django
generates, the `_auto_deps` it attached to each, and the migrations it built from them.
Two Swift tests run on every pair:

- With `RelationalDependencies` switched on, the dependencies the provider returns for
  each generated operation must equal Django's, and the resulting migrations must have
  the same optimized operations in the same order and the same `dependencies`.
- With Django's dumped dependencies supplied through a table-driven provider instead,
  the result must be the same again. That tests the consumers (`_sort_migrations`,
  `_build_migration_list`) independently of the provider.

In both, applying the Swift output must produce the schema snapshot that applying
Django's output produces. A third test runs the pairs with no provider at all and
checks only that the rehearsal accepts or rejects each one as the table in section 4.9
predicts.

---

## 9. Work packages

A package is done when its code and tests are merged in its worktree, its Django tests
are classified in `Documentation/Parity.md`, line coverage of its own files is at least
97.5%, lint is clean, and it has its CHANGELOG line and Documentation section.

Scope in numbers: about 11,300 lines of Python to port (`django/db/migrations` 8,000,
the SQLite-relevant half of the base schema editor plus the SQLite editor 1,600, the six
commands 1,700) and 1,087 tests to classify.

| Pkg | Scope | Owns | Ports from Django 6.1.3 | Needs |
|---|---|---|---|---|
| M0 | Scaffold | manifest, lint configs, `Makefile` (`test`, `lint`, `coverage`, `perf`, `oracle`, `parity-check`), `run-tests.sh`, CI workflow, `LICENSE.txt`, README skeleton, `TestHelpers.swift` (`MigrationTestCase`: in-memory `db`, trace capture, `assertSQL`), `Tests/SPM` | none | fork tag with G1, G2, G7, G8 |
| M1 | Foundations | `Core/MigrationKey.swift`, `Core/Errors.swift`, `Core/MigrationSettings.swift`, `Core/MigrationRouter.swift`, `State/SQLFragment.swift`, `State/Deconstruction.swift`, `Schema/Introspection.swift`, `Helpers.swift` | `exceptions.py`, `names_digest`, `quote_value`, the router contract, CPython `graphlib` | M0 |
| M2 | Graph | `Core/MigrationGraph.swift` | `graph.py` | M1 |
| M3 | State | the rest of `State/` | `state.py` without rendering, `utils.py`, the field, index and constraint semantics the framework relies on | M1 |
| M6 | Recorder | `Core/MigrationRecorder.swift` | `recorder.py` | M1 |
| M4 | Schema editor | `Schema/SchemaEditor*.swift`, `Schema/DeferredStatement.swift` | `backends/sqlite3/schema.py`, the SQLite paths of `backends/base/schema.py`, `backends/ddl_references.py`, `check_constraints` | M3 |
| M5 | Operations, migration, optimizer | `Operations/`, `Core/Migration.swift`, `Core/MigrationOptimizer.swift` | `operations/*.py`, `migration.py`, `optimizer.py` | M3, M4 |
| M7 | Registry and loader | `Core/MigrationRegistry.swift`, `Core/MigrationLoader.swift` | `loader.py` | M2, M5, M6 |
| M15 | Extensions | `Extensions/` | none (section 4.11) | M4, M5 |
| M8 | Executor | `Core/MigrationExecutor.swift`, `Core/MigrationSignals.swift` | `executor.py`, signal call sites | M7 |
| M10 | Runtime commands | `ZTronMigrations/Commands/` | `migrate.py`, `showmigrations.py`, `sqlmigrate.py` | M8 |
| M11 | Questioner | `Questioner/` | `questioner.py` | M5 |
| M13 | Serializer and writer | `Writer/` | `serializer.py`, `writer.py` | M5 |
| M12 | Autodetector | `Autodetector/` | `autodetector.py` without its dependency derivation | M5, M11, M15 |
| M12b | Django's dependency derivation, as the opt-in `RelationalDependencies` provider | `Autodetector/RelationalDependencies.swift` | the four `_get_dependencies_*` helpers and the dependency lists inside the generators | M12 |
| M14 | Authoring commands, CLI | `ZTronMigrationsAuthoring/Commands/` | `makemigrations.py`, `squashmigrations.py`, `optimizemigration.py` | M10, M12, M13 |
| M16 | Parity proof | `Tests/Oracle/`, `Tests/*/Parity/`, the checker behind `make parity-check` | none (section 8.4) | M14 |
| M17 | Performance, documentation | `Tests/*/Performance/`, `Documentation/Index.md`, README | none (section 8.2) | M14 |
| M18 | Optional: implicit many-to-many | additions to State, Schema, Operations | `_alter_many_to_many`, auto-created through models | M16, M17 |

Notes for the packages where the Python does not translate line by line:

- **M1.** `Introspection` issues raw pragmas with library-quoted identifiers:
  `table_xinfo`, `index_list`, `index_xinfo`, `foreign_key_list`, and reads of
  `sqlite_schema`. It exposes only what Django's SQLite introspection is used for by the
  framework: `tableNames()`, `columnNames(table:)`, `constraintNames(table:columns:unique:index:)`,
  and the trigger and view listing of section 4.5. `TopologicalSorter` reproduces
  `prepare`, `get_ready`, `done` and `static_order`, including the insertion-order rule
  for nodes first mentioned as predecessors. The SQL tokenizer in `Helpers.swift` has
  four users: the identifier scan of sections 4.5 and 4.11, comment stripping and
  statement splitting for `RunSQL` (boundaries confirmed with `Connection.isComplete`,
  G7, so that a trigger body stays one statement), and placeholder substitution in
  collect mode. `MigrationRouter` and `MigrationSettings` live here because the editor,
  the recorder, the operations and the registry all need them.
- **M3.** `renameModel` and `renameField` repoint relations, `to_fields`, `from_fields`,
  composite primary key members, `unique_together` and `index_together` exactly as
  `state.py` does. `ProjectState` also stores the triggers and views of section 4.11 so
  that M15 needs no stored properties of its own.
- **M4.** `DeferredStatement` is `ddl_references.Statement`: it knows which table,
  columns and index it references, so `deleteModel`, `removeField` and `alterDbTable`
  can drop or rewrite pending statements. `_field_should_be_altered` compares
  deconstructions with the non-database attributes removed (`blank`; the column name is
  compared separately). The composite primary key rows of the statement table and the
  four steps of `_delete_composed_index` are easy to miss. The only version gate is
  `STRICT`.
- **M5.** Land `Operation.swift` and `Migration.swift` first. `RenameModel` renames the
  table and then alters every field that points at the model. `RenameIndex` with
  `oldFields` finds the index by columns through introspection and fails unless exactly
  one matches; it does nothing when the name is unchanged, and nothing backwards.
  `AlterOrderWithRespectTo` adds or removes the `_order` column with default 0.
  `CreateModel` creates the `index_together` indexes itself, after `createModel`.
  `RunSQL` splits a script and sends each statement through `SchemaEditor.execute`.
- **M7.** The registry is where Python's import errors become
  `MigrationError.badMigration`.
- **M8.** Section 4.6 and V4.
- **M10.** Output strings are copied from the Django sources and asserted byte for byte
  against the oracle, after the substitution of V15.
- **M12.** The provider seam, the rehearsal (V11), and the two extension phases that
  bracket the Django generators (section 4.9). `DeclaredDependencies` is part of M12.
- **M12b.** One provider. In Django the dependency lists are written inline in each
  generator; here they are collected in one file and keyed by the kind of operation the
  provider is asked about, so the generators of M12 stay free of them. Its acceptance
  test is the first oracle comparison of section 8.4, and it owns the tests of
  `test_autodetector.py` that assert dependencies.
- **M13.** The per-app `Migrations.swift` index file. Anonymous closures are refused.
- **M14.** Branches of the three commands that are easy to miss:
  - `makemigrations`: `--empty` needs an app label; `--name` must be an identifier; an
    unknown app label ends with exit code 2 and `--check` with 1; the history
    consistency check runs first and degrades to a warning when the database cannot be
    read; a merge migration is named `<number>_merge_<leaf names>`, or with a timestamp
    when that is too long, and depends on every conflicting leaf.
  - `--update` refuses an app without migrations, a squash migration, and a leaf that is
    applied or depended upon; it renames the leaf (suffix `_updated` when the name would
    not change) and deletes the old file.
  - `squashmigrations` keeps all dependencies of the first migration but only the
    cross-app ones of the rest, names the result `<start>_squashed_<end>` when a start
    migration is given and `0001_squashed_<end>` with `initial = true` otherwise
    (`--squashed-name` replaces both), and refuses to overwrite an existing migration.
  - `optimizemigration` rewrites the migration in place; `--check` ends with 1 when it
    could be optimized.
  - The argument parser is hand-written and covers exactly the flags of section 3.4.

---

## 10. Phases and orchestration

```text
Phase "Fork"       : SQLITE_SWIFT_FORK_PLAN.md sections 2 to 4 and 9; ends with a fork tag
                     that contains G1 to G9
Phase "Scaffold"   : 1 agent -> M0
Phase "Implement"  : waves; agents run in parallel inside a wave, one worktree each
                       W1   M1
                       W2   M2 || M3 || M6
                       W3   M4
                       W4   M5
                       W5   M7 || M15
                       W6   M8
                       W7   M10 || M11 || M13
                       W8   M12
                       W9   M14 || M12b
                       W10  M16 || M17
                       W11  M18          (if wanted)
Phase "Review"     : 1 read-only agent per package; starts when that package finishes
Phase "Fix"        : the package's own agent
Phase "Integrate"  : 1 agent at each wave boundary: merge, full suite, lint, coverage
Phase "Prove"      : all gates of section 8 on the integrated branch; tag 0.1.0
Phase "Adopt"      : optional; section 11, in ZTronDataModel
```

W4 and W8 are the long poles (M5: about 2,000 lines of Python and 232 tests; M12: about
2,000 lines and 176 tests). Each can be fanned out by file once its first file is
merged, if more agents are wanted.

An Implement prompt contains: sections 3, 4 (the relevant subsection), 7 and 8 of this
file; the package's row and note from section 9; the path of a Django checkout at tag
6.1.3; and the instruction to finish with the output of `swift test --filter` for its
test classes and the coverage figures of its own files.

A Review agent opens the Django files of the package next to the Swift files and
reports, with file and line, or states "no findings":

1. a branch in Django with no Swift counterpart and no V-number;
2. a message that differs from Django's;
3. an iteration whose order is not defined;
4. SQL assembled from a client value by interpolation;
5. a ported function without its `// Django:` reference;
6. coverage of the package's files below 97.5%, or a file below 90%;
7. a test that is not in the style of rule 11.

---

## 11. Adoption in ZTronDataModel (outline)

After Phase D of the fork plan.

1. Declare the current schema once: an `AppConfig` with the 14 models (explicit
   `dbTable`, so `GAME`, `MAP`, `GALLERY` and the others keep their names) and the 13
   triggers under their current names.
2. `makemigrations` writes `0001_initial`. Gate: the schema-equivalence check that
   Phase D1 of the fork plan defines, between a database created by the code on `main`
   and one created by applying `0001_initial`.
3. `DBMSService.make()` becomes a `MigrateCommand` with `fakeInitial = true`. A device
   that already has the database has no history table; `detectSoftApplied` finds all 14
   tables and records `0001_initial` without touching the schema. A fresh install runs
   it. As in Django, fake-initial checks only that the tables exist, which is why the
   gate in step 2 is mandatory.
4. Every later schema change is a migration. The existing suite runs against
   `Tests/Dump/ztron_dump.sqlite3` after a fake-initial migrate.

Interim state (added 2026-11-28): until this package exists, ZTronDataModel tracks its
schema in `PRAGMA user_version` with `SchemaMigrator`
(`Sources/ZTronDataModel/Migrations/SchemaMigrator.swift`), run by `make()`. Version 1
fixes the trigger and CHECK bugs of the original schema. `0001_initial` must describe the
schema at `SchemaMigrator.latestVersion`, and step 3 must run `SchemaMigrator` first (or
refuse to fake-apply on a database below that version): fake-initial looks at table names
only, so it would record a version-0 database, buggy triggers included, as up to date.

---

## 12. Risks and decisions already made

- **Deployment target.** The fork branches from `fa0763a`, which requires iOS 15
  (raised upstream on 2026-10-19). ZTronDataModel declares iOS 14 and builds today only
  because `Package.resolved` pins `eb9b2ee` from 2025-08-30, which still declared
  iOS 12. Pointing ZTronDataModel at the fork forces it to iOS 15. The fork plan's risk
  note on this is corrected in its section 9.
- **Rename and drop semantics in SQLite.** `ALTER TABLE ... RENAME` rewrites references
  in triggers, views and foreign keys only when `legacy_alter_table` is off, and with it
  off the rename validates the whole schema and fails on any dangling reference
  (section 4.5 has the measurements). Apple's system SQLite defaults the pragma to on.
  The editor sets it explicitly and never leaves a dependent object in place across a
  table swap; M4 tests both SQLite builds.
- **`PRAGMA foreign_keys` is a no-op inside a transaction.** Hence the editor fails to
  start inside one unless foreign keys were switched off beforehand (Django's rule), and
  `MigrateCommand` should not be called from inside `Connection.transaction`.
  Documented, and tested as an error.
- **`?` in SQL text.** The fork renders unbound statements with a compiler that treats
  every `?` as a placeholder. `SQLFragment` therefore always keeps template and bindings
  apart and is validated at registration. `RunSQL` statements never pass through that
  compiler; they go through `SchemaEditor.execute`.
- **Traps in SQLite.swift.** `Statement.bind` calls `fatalError` on a binding count or a
  binding type it does not expect, and `asSQL()` has a `precondition`. The package
  validates before it calls either; G7 adds `Statement.parameterCount` for that.
- **The fork's Xcode project.** Upstream registers every source and test file in
  `SQLite.xcodeproj`, once per platform target. A new file that is not registered is
  neither built nor tested by the `SQLite iOS` and `SQLite Mac` schemes. Section 9.1 of
  the fork plan gives that job to the integrator.
- **`Connection` is not `Sendable`.** `SchemaEditor`, `MigrationLoader` and
  `MigrationExecutor` are synchronous, non-`Sendable` classes used from one queue, like
  `Statement`. Everything declarative (`Migration`, operations, state, registry) is
  `Sendable`.
- **Fork coverage.** 276 lines of upstream code need new tests, 157 of them in
  `Typed/Coding.swift`. If part of that turns out to be unreachable, the 131-line budget
  has to absorb it; if it cannot, that is a finding for you, not a reason to add an
  exclusion list.
- **Drift.** The reference is pinned. Moving to a newer Django means regenerating the
  oracle against the new tag and reviewing the diff of `django/db/migrations` and of the
  SQLite schema editor between the two tags into `Documentation/Parity.md`.
- **Token scan for dependents.** It can match a column or alias that happens to be named
  like the table. The cost is one unnecessary drop and recreate.
- **Fake-initial is name-based**, as in Django. Section 11 compensates with the
  equivalence gate.

---

## 13. Log

- Django reference: tag `6.1.3`, commit `f16e25d`.
- SQLite.swift reference: `fa0763a`; baseline 503 tests, 5 skipped, line coverage 92.26%.
- D1 closed on 2026-11-14: dependencies are client-declared by default, and Django's
  derivation is ported as the opt-in provider `RelationalDependencies` (M12b).
- Fork tag consumed by ZTronMigrations: _to be filled after fork plan Phase C_
- Classified Django tests (ported / N/A by reason): _to be filled by M16_
- Oracle scenarios: _to be filled by M16_
- Coverage (runtime target / authoring target / package): _to be filled by Phase "Prove"_
- Performance P1 to P10 (measured / budget): _to be filled by M17_

