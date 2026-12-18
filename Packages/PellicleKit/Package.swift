// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PellicleKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PellicleKit", targets: ["Naming", "Imaging", "Annotation", "Stitching", "GIF", "Utilities", "Trimming"]),
    ],
    targets: [
        .target(name: "Naming"),
        .target(name: "Imaging"),
        .target(name: "Annotation"),
        .target(name: "Stitching"),
        .target(name: "GIF"),
        .target(name: "Utilities"),
        .target(name: "Trimming"),
        .testTarget(name: "NamingTests", dependencies: ["Naming"]),
        .testTarget(name: "ImagingTests", dependencies: ["Imaging"]),
        .testTarget(name: "UtilitiesTests", dependencies: ["Utilities"]),
        .testTarget(name: "GIFTests", dependencies: ["GIF"]),
        .testTarget(name: "AnnotationTests", dependencies: ["Annotation"]),
        .testTarget(name: "StitchingTests", dependencies: ["Stitching"]),
        .testTarget(name: "TrimmingTests", dependencies: ["Trimming"]),
    ]
)
