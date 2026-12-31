// swift-tools-version:5.9
//
// Digby Book Converter
//
//   DigbyBookCore      – UI-independent core: readers for each format, chapter building, the library folder, reports.
//   DigbyDesign        – design tokens, brand motif and shared controls. No app logic.
//   DigbyBookApp       – the SwiftUI Mac app.
//   digby-book         – command-line front end to the core.
//   digby-book-tests   – tests as a plain executable (Command Line Tools ship no XCTest).
//
// Always build with a scratch path outside iCloud: see Scripts/test.sh.
import PackageDescription

let package = Package(
    name: "DigbyBookConverter",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "DigbyBookCore", targets: ["DigbyBookCore"]),
        .executable(name: "DigbyBookApp", targets: ["DigbyBookApp"]),
        .executable(name: "digby-book", targets: ["digby-book"]),
    ],
    targets: [
        .target(name: "DigbyBookCore", path: "Sources/DigbyBookCore"),
        .target(name: "DigbyDesign", path: "Sources/DigbyDesign"),
        .executableTarget(name: "DigbyBookApp", dependencies: ["DigbyDesign", "DigbyBookCore"], path: "Sources/DigbyBookApp",
                          swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
        .executableTarget(name: "digby-book", dependencies: ["DigbyBookCore"], path: "Sources/digby-book"),
        .executableTarget(name: "digby-book-tests", dependencies: ["DigbyBookCore"], path: "Sources/digby-book-tests"),
    ]
)
