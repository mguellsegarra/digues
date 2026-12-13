// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "ThorVGSwift",
    platforms: [
        .iOS(.v15),
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "ThorVGSwift",
            targets: ["ThorVGSwift"])
    ],
    targets: [
        .target(
            name: "ThorVGSwift",
            dependencies: ["ThorVG"],
            path: "Sources/ThorVGSwift",
            linkerSettings: [.linkedLibrary("c++")]
        ),
        .binaryTarget(
            name: "ThorVG",
            path: "ThorVG.xcframework"
        ),
    ],
    cxxLanguageStandard: .cxx14
)
