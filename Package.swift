// swift-tools-version: 5.9
// SPDX-License-Identifier: AGPL-3.0-only
// Copyright (c) 2026 dongx
import PackageDescription
let package = Package(
    name: "Shengjian", platforms: [.macOS(.v14)],
    products: [.executable(name: "Shengjian", targets: ["Shengjian"])],
    targets: [
        .systemLibrary(name: "CSQLite", pkgConfig: "sqlite3"),
        .executableTarget(name: "Shengjian", dependencies: ["CSQLite"]),
        .testTarget(name: "ShengjianTests", dependencies: ["Shengjian"])
    ]
)
