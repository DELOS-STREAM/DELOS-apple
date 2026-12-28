// swift-tools-version: 6.2
// The code of DELOS for Apple below the app target. One module per layer; the dependency direction is
// App → DelosUI → DelosData → DelosHost → DelosCore, and DelosMedia and DelosInput depend only on DelosCore
// (docs/ARCHITECTURE.md). Nothing below DelosUI imports SwiftUI.
import PackageDescription

let strict: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .treatAllWarnings(as: .error),
]

/// The core's own checks (`LC_DEBUG`: assertions, and every frame waits for a parity packet and rebuilds a dropped one) cost
/// latency, and the debug builds are the ones played on devices: they are an explicit choice, `DELOS_CORE_CHECKS=1` in the
/// environment of `swift test` or `xcodebuild` (docs/BUILDING.md).
let coreChecks: CSetting = Context.environment["DELOS_CORE_CHECKS"] == "1" ? .define("LC_DEBUG") : .define("NDEBUG")

let package = Package(
    name: "DelosKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v18), .tvOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "DelosUI", targets: ["DelosUI"]),
        .library(name: "DelosData", targets: ["DelosData"]),
        .library(name: "DelosHost", targets: ["DelosHost"]),
        .library(name: "DelosCore", targets: ["DelosCore"]),
        .library(name: "DelosMedia", targets: ["DelosMedia"]),
        .library(name: "DelosInput", targets: ["DelosInput"]),
        .library(name: "DelosPlayStation", targets: ["DelosPlayStation"]),
        // The recent games of the Apple TV Top Shelf, shared by the app and its Top Shelf extension (Foundation only)
        .library(name: "DelosShelf", targets: ["DelosShelf"]),
    ],
    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/OpenSSL-Package", exact: "3.6.3000"),
    ],
    targets: [
        .target(name: "DelosCore", dependencies: ["CDelosCommon"], swiftSettings: strict),
        // The C streaming core. `core` is a symlink to the submodule ThirdParty/delos-common-c, because SwiftPM only
        // builds sources inside the package directory; the file list and defines follow the core's CMakeLists.txt.
        .target(
            name: "CDelosCommon",
            dependencies: [.product(name: "OpenSSL", package: "OpenSSL-Package")],
            sources: [
                "DelosLog.c",
                "DelosHdr.c",
                "DelosEncryption.c",
                "core/src",
                "core/enet/callbacks.c",
                "core/enet/compress.c",
                "core/enet/host.c",
                "core/enet/list.c",
                "core/enet/packet.c",
                "core/enet/peer.c",
                "core/enet/protocol.c",
                "core/enet/unix.c",
                "core/nanors/rs.c",
                "core/nanors/deps/obl/oblas_common.c",
                "core/nanors/deps/obl/oblas_lite.c",
            ],
            cSettings: [
                .headerSearchPath("core/src"),
                .headerSearchPath("core/enet/include"),
                .headerSearchPath("core/nanors"),
                .headerSearchPath("core/nanors/deps"),
                .headerSearchPath("core/nanors/deps/obl"),
                .define("HAS_SOCKLEN_T"),
                .define("__APPLE_USE_RFC_3542"),
                coreChecks,
                // One log line a second about ENet's throttle while motion sensors are sent
                .define("LC_INPUT_DIAGNOSTICS", .when(configuration: .debug)),
                // The core is built warning-free by its own CMake flags; Apple's toolchain adds this check. Optimized in debug
                // builds too, as DelosMedia below.
                .unsafeFlags(["-Wno-shorten-64-to-32", "-O2"]),
            ]
        ),
        // libopus, floating-point build. `opus` is a symlink to the submodule ThirdParty/opus; the file list follows
        // its opus_sources.mk, celt_sources.mk and silk_sources.mk, config/config.h replaces the generated config.
        .target(
            name: "COpus",
            exclude: [
                "opus/src/opus_demo.c",
                "opus/src/opus_compare.c",
                "opus/src/qext_compare.c",
                "opus/src/repacketizer_demo.c",
                "opus/celt/arm",
                "opus/celt/x86",
                "opus/celt/mips",
                "opus/celt/tests",
                "opus/celt/dump_modes",
                "opus/celt/opus_custom_demo.c",
                "opus/celt/mini_kfft.c",
                "opus/silk/arm",
                "opus/silk/x86",
                "opus/silk/mips",
                "opus/silk/xtensa",
                "opus/silk/tests",
                "opus/silk/fixed",
                "opus/silk/float/x86",
                "opus/src/meson.build",
                "opus/celt/meson.build",
                "opus/silk/meson.build",
            ],
            sources: ["opus/src", "opus/celt", "opus/silk", "neon", "delos_opus_ctl.c"],
            cSettings: [
                .headerSearchPath("config"),
                .headerSearchPath("opus"),
                .headerSearchPath("opus/include"),
                .headerSearchPath("opus/celt"),
                .headerSearchPath("opus/silk"),
                .headerSearchPath("opus/silk/float"),
                .headerSearchPath("opus/silk/fixed"),
                .define("OPUS_BUILD"),
                .define("HAVE_CONFIG_H"),
                // Third-party code: Apple's 64-to-32 check. Optimized in debug builds too: it decodes every audio packet.
                .unsafeFlags(["-Wno-shorten-64-to-32", "-Wno-#pragma-messages", "-O2"]),
            ]
        ),
        .target(name: "DelosHost", dependencies: ["DelosCore"], swiftSettings: strict),
        // PlayStation Remote Play: its own protocol next to the GameStream core (docs/PLAYSTATION.md)
        .target(name: "DelosPlayStation", dependencies: ["DelosCore", "CSecp256k1"], swiftSettings: strict),
        // bitcoin-core/secp256k1 for the PlayStation session's ECDH (no Apple API has the curve). `secp256k1` is a symlink to
        // the submodule ThirdParty/secp256k1 at v0.8.0; only the library core and the ECDH module are built.
        .target(
            name: "CSecp256k1",
            sources: ["secp256k1/src/secp256k1.c", "secp256k1/src/precomputed_ecmult.c", "secp256k1/src/precomputed_ecmult_gen.c"],
            cSettings: [
                .headerSearchPath("secp256k1"),
                .define("ENABLE_MODULE_ECDH", to: "1"),
                .unsafeFlags(["-Wno-shorten-64-to-32", "-Wno-unused-function"]),
            ]
        ),
        // The stream's media pipeline is optimized in Debug builds too: the debug builds are the ones played on devices, and an
        // unoptimized DELOS Tide camera fit took 15 ms on the drawing thread (0.2 ms optimized), a dropped refresh on every fast
        // pair during a camera turn (iPad, 2026-12-11). The last -O wins over Xcode's -Onone.
        // Nacre, DELOS Pearl's net: its weights are copied byte for byte (DELOS for Android's assets/delos/nacre.json).
        .target(
            name: "DelosMedia", dependencies: ["DelosCore", "COpus"], resources: [.copy("Resources/nacre.json")],
            swiftSettings: strict + [.unsafeFlags(["-O"])]
        ),
        .target(name: "DelosInput", dependencies: ["DelosCore", "CDelosIOKit"], swiftSettings: strict),
        // IOKitLib.h for Swift on iPhone and iPad (the iOS SDK has no IOKit module): DELOS's Kishi haptics driver connection
        .target(name: "CDelosIOKit", linkerSettings: [.linkedFramework("IOKit", .when(platforms: [.iOS]))]),
        .target(name: "DelosShelf", swiftSettings: strict),
        .target(name: "DelosData", dependencies: ["DelosHost", "DelosMedia", "DelosInput", "DelosPlayStation"], swiftSettings: strict),
        .target(
            name: "DelosUI",
            dependencies: ["DelosData", "DelosInput", "DelosMedia", "DelosPlayStation", "DelosShelf"],
            // The bundled artwork of DELOS's own entries is copied as it is (`process` would flatten the four folders of the same file names)
            resources: [.process("Resources"), .copy("Artwork")],
            swiftSettings: strict,
            // Apple TV's `UIWindow.avDisplayManager` (StreamDisplay) is an Objective-C category of AVKit: calling it references no
            // AVKit symbol, so the autolink of `import AVKit` was dropped and the process ran without AVKit, and the first
            // stream start ended in "-[UIWindow avDisplayManager]: unrecognized selector" (DELOS-apple#96, #97). iOS links
            // AVKit through Picture in Picture's symbols anyway.
            linkerSettings: [.linkedFramework("AVKit", .when(platforms: [.tvOS]))]
        ),
        .testTarget(name: "DelosCoreTests", dependencies: ["DelosCore", "CDelosCommon"], swiftSettings: strict),
        .testTarget(name: "DelosDataTests", dependencies: ["DelosData"], swiftSettings: strict),
        .testTarget(
            name: "DelosMediaTests", dependencies: ["DelosMedia", "COpus"], resources: [.copy("Fixtures")], swiftSettings: strict
        ),
        .testTarget(name: "DelosHostTests", dependencies: ["DelosHost"], swiftSettings: strict),
        .testTarget(
            name: "DelosPlayStationTests", dependencies: ["DelosPlayStation"], resources: [.copy("Fixtures")], swiftSettings: strict
        ),
        .testTarget(name: "DelosInputTests", dependencies: ["DelosInput"], swiftSettings: strict),
        .testTarget(name: "DelosShelfTests", dependencies: ["DelosShelf"], swiftSettings: strict),
        .testTarget(name: "DelosUITests", dependencies: ["DelosUI", "DelosShelf"], exclude: ["Fixtures"], swiftSettings: strict),
    ]
)
