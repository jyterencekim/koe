// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KakaoOpenChatExtractor",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ExtractorCore", targets: ["ExtractorCore"]),
        .executable(name: "kakao-openchat-extractor", targets: ["KakaoOpenChatExtractor"]),
    ],
    targets: [
        .target(
            name: "ExtractorCore",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "KakaoOpenChatExtractor",
            dependencies: ["ExtractorCore"],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Vision"),
            ]
        ),
        .testTarget(
            name: "ExtractorCoreTests",
            dependencies: ["ExtractorCore"]
        ),
    ]
)
