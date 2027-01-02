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
        .target(name: "SpaceBridge", path: "SpaceBridge", publicHeadersPath: "include", linkerSettings: [.linkedFramework("Foundation")]),
        .executableTarget(
            name: "FinderX",
            dependencies: ["CArchive", "CNVMeSMART", "SpaceBridge"],
            path: ".",
            exclude: [
                "build_app.sh",
                "Finder X.app",
                "DEVELOPMENT.md",
                "README.md",
                "README_CN.md",
                "SECURITY.md",
                "LICENSE",
                "CArchive",
                "CNVMeSMART",
                "SpaceBridge",
                "Resources/AppIcon.png",
                "Resources/Preview.png",
                "Resources/Preview-Clipboard.jpg",
                "Resources/Preview-InputHeatmap.jpg",
                "Resources/Preview-JunkCleaner.jpg",
                "Resources/Preview-PixelPet.jpg",
                "Resources/Preview-SystemStatus.jpg",
                "Resources/FinderX.entitlements",
                "Resources/zh_CN.lproj",
                "docs",
                "Casks",
                "marketing",
                "Tests",
                "Extensions",
                "scripts"
            ],
            resources: [.copy("Resources/CodeHighlight"), .copy("Resources/Markdown"), .copy("Resources/Support")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CoreServices"),
                .linkedFramework("EventKit"),
                .linkedFramework("FinderSync"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("IOKit"),
                .linkedFramework("ImageIO"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("NetFS"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("Security"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("Vision"),
                .linkedFramework("WebKit"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(name: "FinderXTests", dependencies: ["FinderX"], path: "Tests/RegressionTests")
    ]
)
