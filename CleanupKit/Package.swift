// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CleanupKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "CleanupKit", targets: ["CleanupKit"]),
        .library(name: "CleanupAI", targets: ["CleanupAI"]),
    ],
    targets: [
        // Pure Swift text rules, guard, queue and assembler. No Apple-framework imports.
        .target(name: "CleanupKit"),
        // The Foundation Models cleaner, kept apart so the rules stay framework-free.
        .target(name: "CleanupAI", dependencies: ["CleanupKit"]),
    ]
)
