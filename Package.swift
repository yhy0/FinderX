// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FinderX",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "FinderX", targets: ["FinderX"])
    ],
    targets: [
        .systemLibrary(name: "CArchive", path: "CArchive"),
        .executableTarget(
            name: "FinderX",
            dependencies: ["CArchive"],
            path: ".",
            exclude: [
                "build_app.sh",
                "DEVELOPMENT.md",
                "README.md",
                "LICENSE",
                "CArchive",
                "Resources/AppIcon.png",
                "Resources/Preview.png",
                "Resources/FinderX.entitlements",
                "Resources/zh_CN.lproj",
                "Tests",
                "Extensions",
                "Finder X.app"
            ],
            resources: [.copy("Resources/CodeHighlight"), .copy("Resources/Markdown")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("FinderSync"),
                .linkedFramework("IOKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("Security"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("WebKit")
            ]
        ),
        .testTarget(name: "FinderXTests", dependencies: ["FinderX"], path: "Tests/RegressionTests")
    ]
)
