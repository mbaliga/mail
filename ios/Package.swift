// swift-tools-version:5.9
// MailKit: You've got Mail for iPhone and iPad without its screens. Foundation and the system's SQLite only.
// Everything builds and is tested on Linux too, except Net/AppleConnector.swift, which is Network.framework.
import PackageDescription

let package = Package(
    name: "MailKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "MailKit", targets: ["MailKit"]),
    ],
    targets: [
        // Apple's SDKs have a SQLite3 module; Linux needs this one (libsqlite3-dev).
        .systemLibrary(name: "CSQLite", path: "Sources/CSQLite", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "MailKit", dependencies: [.target(name: "CSQLite", condition: .when(platforms: [.linux]))], path: "Sources/MailKit"),
        .testTarget(name: "MailKitTests", dependencies: ["MailKit"], path: "Tests/MailKitTests"),
    ]
)
