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
        .executableTarget(
            name: "FinderX",
            path: ".",
            exclude: [
                "build_app.sh",
                "DEVELOPMENT.md",
                "README.md",
                "LICENSE",
                "Resources/AppIcon.png",
                "Resources/FinderX.entitlements",
                "Resources/zh_CN.lproj",
                "Tests",
                "Extensions",
                "Finder X.app"
            ],
            resources: [.copy("Resources/CodeHighlight"), .copy("Resources/Markdown")],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("WebKit")
            ]
        ),
        .testTarget(name: "FinderXTests", dependencies: ["FinderX"], path: "Tests/RegressionTests")
    ]
)
