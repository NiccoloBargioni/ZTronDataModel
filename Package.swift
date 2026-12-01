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
        .library(
            name: "ZTronDataModel",
            targets: ["ZTronDataModel"]),
    ],
    dependencies: [
            // Dependencies declare other packages that this package depends on.
            .package(
                url: "https://github.com/NiccoloBargioni/ZTronSQLiteSwift.git",
                revision: "7823129374ba7305b910503ad40d9c371f9644e5"
            )
        ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "ZTronDataModel",
            dependencies: [
                .product(name: "SQLite", package: "ZTronSQLiteSwift")
            ],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency=complete")
            ]
        ),
        .testTarget(
            name: "ZTronDataModelTests",
            dependencies: ["ZTronDataModel", .product(name: "SQLite", package: "ZTronSQLiteSwift")],
            resources: [
                .copy("../Dump/ztron_dump.sqlite3")
            ],
        ),
    ]
)
