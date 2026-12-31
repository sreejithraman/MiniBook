// swift-tools-version: 6.2
// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later
// Modified for MiniBook by MiniBook contributors.

import PackageDescription

let nativeRelease = "native-1.0.0"

func nativeLibrary(_ name: String, checksum: String) -> Target {
    let archive = "\(name).xcframework.zip"
    if Context.environment["MINIBOOK_TEST_NATIVE"] == "1" {
        return .binaryTarget(name: name, path: "Artifacts/Native/\(archive)")
    }
    return .binaryTarget(
        name: name,
        url: "https://github.com/sreejithraman/MiniBook/releases/download/\(nativeRelease)/\(archive)",
        checksum: checksum
    )
}

/// The map of a Mac's Spaces asks for them with undocumented calls, on the Mac. `false` leaves these out
/// of the app, which then shows what documented ones tell. See `Docs/app-review.md`.
let mapsMacSpaces = true

let package = Package(
    name: "MiniBookLibraries",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .macOS(.v26), .visionOS(.v26)],
    products: [
        .library(name: "MiniBookKit", targets: ["MiniBookKit"]),
        .library(name: "MiniBookDirectory", targets: ["MiniBookDirectory"]),
        .library(name: "RemoteDesktopCore", targets: ["RemoteDesktopCore"]),
        .library(name: "RemoteDesktopSimulated", targets: ["RemoteDesktopSimulated"]),
        .library(name: "RemoteDesktopConformance", targets: ["RemoteDesktopConformance"]),
        .library(name: "RemoteDesktopInteraction", targets: ["RemoteDesktopInteraction"]),
        .library(name: "RemoteDesktopRender", targets: ["RemoteDesktopRender"]),
        .library(name: "RemoteDesktopDecode", targets: ["RemoteDesktopDecode"]),
        .library(name: "RemoteDesktopTransport", targets: ["RemoteDesktopTransport"]),
        .library(name: "AppleScreenSharing", targets: ["AppleScreenSharing"]),
        .library(name: "ARDProtocol", targets: ["ARDProtocol"]),
        .library(name: "ARDCrypto", targets: ["ARDCrypto"]),
        .library(name: "COpenSSL", targets: ["OpenSSL"]),
        .library(name: "SwiftSSH2", targets: ["SwiftSSH2"]),
        .library(name: "SwiftSSH2TestSupport", targets: ["SwiftSSH2TestSupport"]),
        .library(name: "SwiftSRTP", targets: ["SwiftSRTP"]),
        .library(name: "SwiftVNCClient", targets: ["SwiftVNCClient"]),
        .library(name: "VNCBackend", targets: ["VNCBackend"]),
        .executable(name: "minibookctl", targets: ["minibookctl"]),
    ],
    dependencies: [
        .package(url: "https://github.com/attaswift/BigInt.git", exact: "5.7.0"),
    ],
    targets: [
        // MARK: Shared desktop contracts and services

        .target(
            name: "RemoteDesktopCore",
            path: "Packages/RemoteDesktopCore/Sources/RemoteDesktopCore",
            resources: [.process("Resources")]
        ),
        .target(
            name: "RemoteDesktopSimulated",
            dependencies: ["RemoteDesktopCore"],
            path: "Packages/RemoteDesktopCore/Sources/RemoteDesktopSimulated",
            resources: [.process("Resources")]
        ),
        .target(
            name: "RemoteDesktopConformance",
            dependencies: ["RemoteDesktopCore"],
            path: "Packages/RemoteDesktopCore/Sources/RemoteDesktopConformance"
        ),
        .target(
            name: "RemoteDesktopInteraction",
            dependencies: ["RemoteDesktopCore"],
            path: "Packages/RemoteDesktopInteraction/Sources/RemoteDesktopInteraction",
            resources: [.process("Resources")]
        ),
        .target(
            name: "RemoteDesktopRender",
            dependencies: ["RemoteDesktopCore"],
            path: "Packages/RemoteDesktopMedia/Sources/RemoteDesktopRender"
        ),
        .target(name: "RemoteDesktopDecode", path: "Packages/RemoteDesktopDecode/Sources/RemoteDesktopDecode"),
        .target(
            name: "RemoteDesktopTransport",
            dependencies: ["RemoteDesktopCore", "SwiftSSH2"],
            path: "Packages/RemoteDesktopTransport/Sources/RemoteDesktopTransport",
            resources: [.process("Resources")]
        ),

        // MARK: Native libraries and Swift wrappers

        nativeLibrary("OpenSSL", checksum: "f1b7e2569d54a1935f53ba5c0aabf6d85705317a90d4203b955f03c6bffab518"),
        nativeLibrary("CLibSRTP", checksum: "33f93a764ac7c90a29105841ccb6c2606688f42be0f3fe9094c4de0d4b6f5b11"),
        nativeLibrary("LibSSH2", checksum: "02cb63959c02ba302c790e80118bd4e7f80be64f8399095f2d0402abe7330d7d"),
        nativeLibrary("LibVNCClient", checksum: "a75cc7eee33de6bcf5c71e904858fa4de315ea83c656272d1aee204ab7ff3c28"),
        .target(name: "SwiftSRTP", dependencies: ["CLibSRTP"], path: "Packages/SwiftSRTP/Sources/SwiftSRTP"),
        .target(
            name: "CLibSSH2",
            dependencies: ["LibSSH2", "OpenSSL"],
            path: "Packages/SwiftSSH2/Sources/CLibSSH2",
            sources: ["shim"],
            publicHeadersPath: "include"
        ),
        .target(name: "SwiftSSH2", dependencies: ["CLibSSH2"], path: "Packages/SwiftSSH2/Sources/SwiftSSH2"),
        .target(
            name: "CLibVNCClient",
            dependencies: ["LibVNCClient", "OpenSSL"],
            path: "Packages/SwiftVNCClient/Sources/CLibVNCClient",
            sources: ["shim"],
            publicHeadersPath: "include",
            linkerSettings: [.linkedLibrary("z"), .linkedFramework("CoreGraphics")]
        ),
        .target(
            name: "SwiftVNCClient",
            dependencies: ["CLibVNCClient"],
            path: "Packages/SwiftVNCClient/Sources/SwiftVNCClient",
            resources: [.process("Resources")]
        ),
        .target(
            name: "VNCBackend",
            dependencies: ["SwiftVNCClient", "RemoteDesktopCore"],
            path: "Packages/SwiftVNCClient/Sources/VNCBackend",
            resources: [.process("Resources")]
        ),

        .binaryTarget(
            name: "WebRTC",
            url: "https://github.com/stasel/WebRTC/releases/download/159.0.0/WebRTC-M159.xcframework.zip",
            checksum: "34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7"
        ),
        .target(
            name: "TailRemoteBackend",
            dependencies: ["RemoteDesktopCore", "RemoteDesktopDecode", "WebRTC"],
            path: "Packages/TailRemote/Sources/TailRemoteBackend"
        ),
        .testTarget(
            name: "TailRemoteBackendTests",
            dependencies: ["TailRemoteBackend", "RemoteDesktopCore", "RemoteDesktopDecode", "RemoteDesktopSimulated", "WebRTC"],
            path: "Packages/TailRemote/Tests/TailRemoteBackendTests"
        ),

        // MARK: Apple Screen Sharing

        // Unoptimised decoding takes seconds per update and unoptimised login takes about 3 s.
        .target(
            name: "ARDProtocol",
            dependencies: ["RemoteDesktopCore"],
            path: "Packages/AppleScreenSharing/Sources/ARDProtocol",
            resources: [.process("Resources")],
            swiftSettings: [.unsafeFlags(["-O"])],
            linkerSettings: [.linkedLibrary("z")]
        ),
        .target(
            name: "ARDCrypto",
            dependencies: ["ARDProtocol", "BigInt"],
            path: "Packages/AppleScreenSharing/Sources/ARDCrypto",
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
        .target(
            name: "AppleScreenSharing",
            dependencies: ["ARDProtocol", "ARDCrypto", "RemoteDesktopCore", "SwiftSRTP", "RemoteDesktopDecode"],
            path: "Packages/AppleScreenSharing/Sources/AppleScreenSharing",
            resources: [.process("Resources")]
        ),

        // MARK: App and command-line tool

        // What the widget extension shares with the app: kept small, since the extension links it alone.
        .target(name: "MiniBookDirectory", path: "Packages/MiniBookKit/Sources/MiniBookDirectory"),
        .target(
            name: "MiniBookKit",
            dependencies: [
                "MiniBookDirectory", "RemoteDesktopCore", "RemoteDesktopSimulated", "RemoteDesktopTransport", "SwiftSSH2",
                "AppleScreenSharing", "VNCBackend", "TailRemoteBackend", "RemoteDesktopInteraction", "RemoteDesktopRender",
            ],
            path: "Packages/MiniBookKit/Sources/MiniBookKit",
            resources: [.process("Resources")],
            swiftSettings: mapsMacSpaces ? [.define("MINIBOOK_MAC_SPACES")] : []
        ),
        .executableTarget(
            name: "minibookctl",
            dependencies: [
                "RemoteDesktopCore", "RemoteDesktopTransport", "AppleScreenSharing", "ARDProtocol",
                "ARDCrypto", "RemoteDesktopDecode", "RemoteDesktopRender", "VNCBackend",
            ],
            path: "Tools/minibookctl/Sources/minibookctl"
        ),

        // MARK: Test support

        .target(name: "ARDTestSupport", path: "Packages/AppleScreenSharing/Tests/ARDTestSupport"),
        .target(
            name: "SwiftSSH2TestSupport",
            dependencies: ["SwiftSSH2"],
            path: "Packages/SwiftSSH2/Sources/SwiftSSH2TestSupport"
        ),
        .target(
            name: "SwiftVNCClientTestSupport",
            dependencies: ["SwiftVNCClient"],
            path: "Packages/SwiftVNCClient/Sources/SwiftVNCClientTestSupport"
        ),

        // MARK: Tests

        .testTarget(
            name: "RemoteDesktopCoreTests",
            dependencies: ["RemoteDesktopCore", "RemoteDesktopSimulated", "RemoteDesktopConformance"],
            path: "Packages/RemoteDesktopCore/Tests/RemoteDesktopCoreTests"
        ),
        .testTarget(
            name: "RemoteDesktopInteractionTests",
            dependencies: ["RemoteDesktopInteraction", "RemoteDesktopCore"],
            path: "Packages/RemoteDesktopInteraction/Tests/RemoteDesktopInteractionTests"
        ),
        .testTarget(
            name: "RemoteDesktopDecodeTests",
            dependencies: ["RemoteDesktopDecode"],
            path: "Packages/RemoteDesktopDecode/Tests/RemoteDesktopDecodeTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "RemoteDesktopRenderTests",
            dependencies: ["RemoteDesktopRender", "RemoteDesktopCore", "RemoteDesktopSimulated", "ARDProtocol"],
            path: "Packages/RemoteDesktopMedia/Tests/RemoteDesktopRenderTests"
        ),
        .testTarget(
            name: "RemoteDesktopTransportTests",
            dependencies: ["RemoteDesktopTransport", "SwiftSSH2TestSupport"],
            path: "Packages/RemoteDesktopTransport/Tests/RemoteDesktopTransportTests"
        ),
        .testTarget(name: "SwiftSRTPTests", dependencies: ["SwiftSRTP"], path: "Packages/SwiftSRTP/Tests/SwiftSRTPTests"),
        .testTarget(
            name: "SwiftSSH2Tests",
            dependencies: ["SwiftSSH2", "SwiftSSH2TestSupport"],
            path: "Packages/SwiftSSH2/Tests/SwiftSSH2Tests"
        ),
        .testTarget(
            name: "SwiftVNCClientTests",
            dependencies: ["CLibVNCClient", "SwiftVNCClient", "SwiftVNCClientTestSupport"],
            path: "Packages/SwiftVNCClient/Tests/SwiftVNCClientTests"
        ),
        .testTarget(
            name: "VNCBackendTests",
            dependencies: ["VNCBackend", "SwiftVNCClientTestSupport", "RemoteDesktopConformance", "RemoteDesktopTransport"],
            path: "Packages/SwiftVNCClient/Tests/VNCBackendTests"
        ),
        .testTarget(
            name: "ARDProtocolTests",
            dependencies: ["ARDProtocol", "ARDTestSupport"],
            path: "Packages/AppleScreenSharing/Tests/ARDProtocolTests",
            resources: [.copy("Fixtures")]
        ),
        .testTarget(
            name: "ARDCryptoTests",
            dependencies: ["ARDCrypto", "ARDTestSupport"],
            path: "Packages/AppleScreenSharing/Tests/ARDCryptoTests"
        ),
        .testTarget(
            name: "AppleScreenSharingTests",
            dependencies: [
                "AppleScreenSharing", "ARDProtocol", "ARDCrypto", "BigInt", "RemoteDesktopDecode",
                "SwiftSRTP", "RemoteDesktopConformance", "RemoteDesktopInteraction", "RemoteDesktopTransport", "VNCBackend",
            ],
            path: "Packages/AppleScreenSharing/Tests/AppleScreenSharingTests"
        ),
        .testTarget(
            name: "MiniBookKitTests",
            dependencies: [
                "TailRemoteBackend", "MiniBookKit", "RemoteDesktopCore", "RemoteDesktopSimulated", "RemoteDesktopInteraction",
                "RemoteDesktopRender", "RemoteDesktopTransport", "SwiftSSH2TestSupport",
            ],
            path: "Packages/MiniBookKit/Tests/MiniBookKitTests"
        ),
        // The app and its widgets compile these files themselves; this is for their tests.
        .target(name: "MiniBookIntents", dependencies: ["MiniBookDirectory"], path: "App/MiniBook/Intents/Shared"),
        .testTarget(
            name: "MiniBookIntentsTests",
            dependencies: ["MiniBookIntents", "MiniBookDirectory"],
            path: "Packages/MiniBookKit/Tests/MiniBookIntentsTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
