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
        .systemLibrary(name: "CNVMeSMART", path: "CNVMeSMART"),
        .executableTarget(
            name: "FinderX",
            dependencies: ["CArchive", "CNVMeSMART"],
            path: ".",
            exclude: [
                "build_app.sh",
                "DEVELOPMENT.md",
                "README.md",
                "LICENSE",
                "CArchive",
                "CNVMeSMART",
                "Resources/AppIcon.png",
                "Resources/Preview.png",
                "Resources/Preview-Clipboard.jpg",
                "Resources/Preview-SystemStatus.jpg",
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
                .linkedFramework("Carbon"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("FinderSync"),
                .linkedFramework("IOKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Security"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("Vision"),
                .linkedFramework("WebKit"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(name: "FinderXTests", dependencies: ["FinderX"], path: "Tests/RegressionTests")
    ]
)
