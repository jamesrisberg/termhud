// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "termHUD",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "termHUDKit", targets: ["termHUDKit"]),
        .executable(name: "termHUD", targets: ["termHUD"]),
        // Installed as Contents/Helpers/termhud: a distinct product name because termHUD and
        // termhud would collide on a case-insensitive volume.
        .executable(name: "termHUDCLI", targets: ["termHUDCLI"]),
    ],
    dependencies: [
        // Sibling checkout: ~/dev/hudkit next to ~/dev/termhud.
        .package(path: "../hudkit"),
        // Full xterm-256color emulator and LocalProcessTerminalView (MIT).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6"),
    ],
    targets: [
        // Pure core: models, parsing, persistence. No AppKit UI; everything here is unit-tested.
        .target(
            name: "termHUDKit",
            path: "Sources/termHUDKit"
        ),
        .executableTarget(
            name: "termHUD",
            dependencies: [
                "termHUDKit",
                .product(name: "HUDKit", package: "hudkit"),
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            path: "Sources/termHUD",
            // Bundle files, assembled into the .app by hudkit/scripts/hud-build.sh.
            exclude: ["Resources"]
        ),
        // `termhud <command> [key=value ...]`: a thin client for the MacHUD control socket.
        .executableTarget(
            name: "termHUDCLI",
            dependencies: [.product(name: "HUDKit", package: "hudkit")],
            path: "Sources/termHUDCLI"
        ),
        .testTarget(
            name: "termHUDKitTests",
            dependencies: ["termHUDKit"],
            path: "Tests/termHUDKitTests"
        ),
        // Host logic in the app target and the shipped manifest/settings schema.
        .testTarget(
            name: "termHUDTests",
            dependencies: ["termHUD", "termHUDKit", .product(name: "HUDKit", package: "hudkit")],
            path: "Tests/termHUDTests"
        ),
    ]
)
