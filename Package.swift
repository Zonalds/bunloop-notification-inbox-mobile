// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BunloopInbox",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "BunloopInbox", targets: ["BunloopInbox"])],
    targets: [.target(name: "BunloopInbox")]
)
