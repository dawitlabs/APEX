// swift-tools-version:6.1
import PackageDescription

let package = Package(
    name: "Ledger",
    targets: [
        .target(name: "Ledger"),
        .testTarget(name: "LedgerTests", dependencies: ["Ledger"]),
    ],
    swiftLanguageModes: [.v6]
)
