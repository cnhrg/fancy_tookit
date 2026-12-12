// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MenuVitals",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "MenuVitals", targets: ["MenuVitals"])],
    targets: [
        .target(name: "SystemBridge"),
        .target(name: "MenuVitalsCore", dependencies: ["SystemBridge"]),
        .executableTarget(name: "MenuVitals", dependencies: ["MenuVitalsCore"],
                          resources: [.process("Resources")]),
        .executableTarget(
            name: "MenuVitalsChecks", dependencies: ["MenuVitalsCore"],
            path: "Tests/MenuVitalsChecks"
        ),
    ]
)
