// swift-tools-version:5.9
import PackageDescription

// The `boxtty` CLI (with embedded Lua 5.4). Run it with:
//   swift run boxtty list
//   swift run boxtty run examples/init.lua
// The macOS app is a separate XcodeGen project (Boxtty.xcodeproj).
let package = Package(
    name: "boxtty",
    platforms: [.macOS(.v13)],
    targets: [
        .target(
            name: "CLua",
            cSettings: [
                .define("LUA_USE_MACOSX"),
                .unsafeFlags(["-w"]),   // Lua's own sources are warning-clean for us
            ]
        ),
        .executableTarget(
            name: "boxtty",
            dependencies: ["CLua"]
        ),
    ]
)
