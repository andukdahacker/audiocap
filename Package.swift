// swift-tools-version:5.9
import PackageDescription
import Foundation

// libmp3lame + mpg123 are *build-time* deps (install with `brew install lame mpg123`).
// We statically link the archives into each executable, so the shipped binaries
// have no runtime dylib dependency. Override the locations with LAME_PREFIX /
// MPG123_PREFIX if your Homebrew lives elsewhere (e.g. /usr/local on Intel).
let lamePrefix = ProcessInfo.processInfo.environment["LAME_PREFIX"] ?? "/opt/homebrew/opt/lame"
let mpg123Prefix = ProcessInfo.processInfo.environment["MPG123_PREFIX"] ?? "/opt/homebrew/opt/mpg123"

// Static-link flags needed by anything that pulls in the LAME C shim.
let lameStaticLink: LinkerSetting = .unsafeFlags([
    "-Xlinker", "\(lamePrefix)/lib/libmp3lame.a",
    "-Xlinker", "\(mpg123Prefix)/lib/libmpg123.a"
])

let package = Package(
    name: "audiocap",
    platforms: [
        // 14.2 is the real floor: Core Audio process taps land in 14.2.
        .macOS("14.2")
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.3.0")
    ],
    targets: [
        .target(
            name: "CMp3Lame",
            cSettings: [
                .unsafeFlags(["-I\(lamePrefix)/include"])
            ]
        ),
        // Shared capture engine used by both the CLI and the GUI app.
        .target(
            name: "AudioCapKit",
            dependencies: ["CMp3Lame"]
        ),
        // CLI: `audiocap --output out.wav …`
        .executableTarget(
            name: "audiocap",
            dependencies: [
                "AudioCapKit",
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ],
            linkerSettings: [
                lameStaticLink,
                // Embed Info.plist into __TEXT,__info_plist so codesign and TCC
                // can read NSAudioCaptureUsageDescription (the CLI has no bundle).
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Info.plist"
                ])
            ]
        ),
        // GUI: single-window SwiftUI app. Packaged into AudioCap.app (its
        // Info.plist lives in the bundle, so no -sectcreate here).
        .executableTarget(
            name: "AudioCapApp",
            dependencies: ["AudioCapKit"],
            linkerSettings: [
                lameStaticLink
            ]
        )
    ]
)
