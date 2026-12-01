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
                "README.md",
                "LICENSE",
                "Resources",
                "Tests",
                "Finder X.app"
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
