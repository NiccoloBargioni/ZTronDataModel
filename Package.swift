// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ZTronDataModel",
    platforms: [
        .iOS(.v14)
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.

        // The ZTron schema (tables and triggers), its CRUD API and the serialized models. It re-exports
        // ZTronSQLiteUtilities, so `import ZTronDataModel` still gives access to everything the package offered
        // before it was split into products.
        .library(
            name: "ZTronDataModel",
            targets: ["ZTronDataModel"]),
        // Only the SQLite utilities: shared connections, transactions, `DBMSService`, `SQLQueryError` and the query
        // helpers, without any ZTron table, CRUD operation or model.
        .library(
            name: "ZTronSQLiteUtilities",
            targets: ["ZTronSQLiteUtilities"]),
    ],
    dependencies: [
            // Dependencies declare other packages that this package depends on.
            .package(
                url: "https://github.com/NiccoloBargioni/ZTronSQLiteSwift.git",
                branch: "main"
            )
        ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "ZTronSQLiteUtilities",
            dependencies: [
                .product(name: "SQLite", package: "ZTronSQLiteSwift")
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency=complete")
            ]
        ),
        .target(
            name: "ZTronDataModel",
            dependencies: [
                "ZTronSQLiteUtilities",
                .product(name: "SQLite", package: "ZTronSQLiteSwift")
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency=complete")
            ]
        ),
        .testTarget(
            name: "ZTronSQLiteUtilitiesTests",
            dependencies: ["ZTronSQLiteUtilities", .product(name: "SQLite", package: "ZTronSQLiteSwift")]
        ),
        .testTarget(
            name: "ZTronDataModelTests",
            dependencies: [
                "ZTronDataModel",
                "ZTronSQLiteUtilities",
                .product(name: "SQLite", package: "ZTronSQLiteSwift")
            ],
            resources: [
                .copy("../Dump/ztron_dump.sqlite3")
            ],
        ),
    ]
)
