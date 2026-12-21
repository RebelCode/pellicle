// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "PellicleKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PellicleKit", targets: ["Naming", "Imaging", "Annotation", "Stitching", "GIF", "Recording", "Utilities", "Trimming", "MotionTrack", "Upload"]),
    ],
    dependencies: [
        .package(url: "https://github.com/SDWebImage/libwebp-Xcode", exact: "1.6.0"),
    ],
    targets: [
        .target(name: "Naming"),
        .target(name: "Imaging", dependencies: [.product(name: "libwebp", package: "libwebp-Xcode")]),
        .target(name: "Annotation"),
        .target(name: "Stitching"),
        .target(name: "GIF"),
        .target(name: "Recording"),
        .target(name: "Utilities"),
        .target(name: "Trimming"),
        .target(name: "MotionTrack"),
        .target(name: "Upload"),
        .testTarget(name: "NamingTests", dependencies: ["Naming"]),
        .testTarget(name: "ImagingTests", dependencies: ["Imaging"]),
        .testTarget(name: "UtilitiesTests", dependencies: ["Utilities"]),
        .testTarget(name: "GIFTests", dependencies: ["GIF"]),
        .testTarget(name: "RecordingTests", dependencies: ["Recording"]),
        .testTarget(name: "AnnotationTests", dependencies: ["Annotation"]),
        .testTarget(name: "StitchingTests", dependencies: ["Stitching"]),
        .testTarget(name: "TrimmingTests", dependencies: ["Trimming"]),
        .testTarget(name: "MotionTrackTests", dependencies: ["MotionTrack"]),
        .testTarget(name: "UploadTests", dependencies: ["Upload"], resources: [.copy("Vectors")]),
    ]
)
