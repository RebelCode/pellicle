// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PellicleKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PellicleKit", targets: ["Naming", "Imaging", "Annotation", "Stitching", "GIF"]),
    ],
    targets: [
        .target(name: "Naming"),
        .target(name: "Imaging"),
        .target(name: "Annotation"),
        .target(name: "Stitching"),
        .target(name: "GIF"),
        .testTarget(name: "NamingTests", dependencies: ["Naming"]),
        .testTarget(name: "ImagingTests", dependencies: ["Imaging"]),
        .testTarget(name: "AnnotationTests", dependencies: ["Annotation"]),
    ]
)
