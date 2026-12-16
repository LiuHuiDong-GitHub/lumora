// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Lumora",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "LumoraCore", targets: ["LumoraCore"]),
        .library(name: "LumoraUI", targets: ["LumoraUI"]),
        .executable(name: "Lumora", targets: ["Lumora"])
    ],
    targets: [
        // 1) Platform-agnostic domain: models, state machine, services,
        //    sample-document generator. No SwiftUI/AppKit in the API.
        //    Reused verbatim by macOS and (future) iPad.
        .target(name: "LumoraCore", path: "Sources/LumoraCore"),

        // 2) Shared SwiftUI views + design system (cross-platform SwiftUI).
        //    Reused by macOS and iPad; only the PDF surface differs per platform.
        .target(name: "LumoraUI", dependencies: ["LumoraCore"],
                path: "Sources/LumoraUI",
                resources: [.process("Resources")]),

        // 3) macOS shell: app entry, PDFKit surface, page-anchored ink,
        //    AppKit menus/panels. The iPad target mirrors only this layer.
        .executableTarget(name: "Lumora", dependencies: ["LumoraCore", "LumoraUI"],
                          path: "Sources/Lumora"),

        .testTarget(name: "LumoraCoreTests", dependencies: ["LumoraCore"],
                    path: "Tests/LumoraCoreTests"),

        .testTarget(name: "LumoraUITests", dependencies: ["LumoraUI"],
                    path: "Tests/LumoraUITests")
    ]
)
