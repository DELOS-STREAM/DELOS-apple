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

/// XBOX console play, and its cloud gaming, are parts of their own that a build can be without (docs/XBOX.md). `DELOS_XBOX` and
/// `DELOS_XBOX_CLOUD` in the environment of `swift` or `xcodebuild`: `1` builds the part in every configuration, `0` in none; without
/// the variable a Debug build has it and a Release build does not.
let xboxSwitch = Context.environment["DELOS_XBOX"]
let xboxCloudSwitch = Context.environment["DELOS_XBOX_CLOUD"]
/// With `0` not even the targets are in the package: nothing of them is compiled.
let xbox = xboxSwitch != "0"

func part(_ name: String, _ chosen: String?) -> [SwiftSetting] {
    switch chosen {
    case "0": []
    case "1": [.define(name)]
    default: [.define(name, .when(configuration: .debug))]
    }
}

/// What the code sees: `#if DELOS_XBOX`, and `#if DELOS_XBOX_CLOUD` inside it.
let xboxParts = xbox ? part("DELOS_XBOX", xboxSwitch) + part("DELOS_XBOX_CLOUD", xboxCloudSwitch) : []

/// The secured transport of an XBOX stream: DELOS's own C core over libdatachannel (WebRTC) with its libjuice, libSRTP and usrsctp, all
/// from the submodule ThirdParty/libdatachannel at v0.25.0 and with the app's own OpenSSL. The file lists and defines follow the
/// projects' CMakeLists.txt, without WebSocket. They are optimized in Debug builds too, as the streaming core.
let xboxTargets: [Target] = !xbox ? [] : [
    .target(
        name: "CJuice",
        sources: ["libjuice/src"],
        cSettings: [
            .headerSearchPath("libjuice/include"),
            .headerSearchPath("libjuice/include/juice"),
            .headerSearchPath("libjuice/src"),
            .define("JUICE_STATIC"),
            .define("RELEASE", to: "1"),
            .define("USE_NETTLE", to: "0"),
            .unsafeFlags(["-w", "-O2"]),
        ]
    ),
    .target(
        name: "CSrtp",
        dependencies: [.product(name: "OpenSSL", package: "OpenSSL-Package")],
        sources: [
            "libsrtp/srtp/srtp.c",
            "libsrtp/crypto/cipher/cipher.c",
            "libsrtp/crypto/cipher/cipher_test_cases.c",
            "libsrtp/crypto/cipher/null_cipher.c",
            "libsrtp/crypto/cipher/aes_icm_ossl.c",
            "libsrtp/crypto/cipher/aes_gcm_ossl.c",
            "libsrtp/crypto/hash/auth.c",
            "libsrtp/crypto/hash/auth_test_cases.c",
            "libsrtp/crypto/hash/null_auth.c",
            "libsrtp/crypto/hash/hmac_ossl.c",
            "libsrtp/crypto/kernel/alloc.c",
            "libsrtp/crypto/kernel/crypto_kernel.c",
            "libsrtp/crypto/kernel/err.c",
            "libsrtp/crypto/kernel/key.c",
            "libsrtp/crypto/math/datatypes.c",
            "libsrtp/crypto/replay/rdb.c",
            "libsrtp/crypto/replay/rdbx.c",
        ],
        cSettings: [
            // config/config.h replaces the generated configuration
            .headerSearchPath("config"),
            .headerSearchPath("libsrtp/include"),
            .headerSearchPath("libsrtp/crypto/include"),
            .define("HAVE_CONFIG_H"),
            .unsafeFlags(["-w", "-O2"]),
        ]
    ),
    .target(
        name: "CUsrsctp",
        exclude: [
            "usrsctp/usrsctplib/CMakeLists.txt",
            "usrsctp/usrsctplib/Makefile.am",
            "usrsctp/usrsctplib/Makefile.nmake",
            "usrsctp/usrsctplib/meson.build",
            "usrsctp/usrsctplib/netinet/meson.build",
            "usrsctp/usrsctplib/netinet6/meson.build",
        ],
        sources: ["usrsctp/usrsctplib"],
        cSettings: [
            .headerSearchPath("usrsctp/usrsctplib"),
            .define("__Userspace__"),
            .define("__APPLE_USE_RFC_2292"),
            .define("SCTP_SIMPLE_ALLOCATOR"),
            .define("SCTP_PROCESS_LEVEL_LOCKS"),
            .define("SCTP_DEBUG"),
            .define("HAVE_NETINET_IP_ICMP_H", .when(platforms: [.macOS])),
            .define("HAVE_NET_ROUTE_H", .when(platforms: [.macOS])),
            .define("HAVE_SA_LEN"),
            .define("HAVE_SIN_LEN"),
            .define("HAVE_SIN6_LEN"),
            .define("HAVE_SCONN_LEN"),
            .define("HAVE_STDATOMIC_H"),
            .define("HAVE_SYS_QUEUE_H"),
            // Without modules: its own `struct inpcb` stands beside the system's
            .unsafeFlags(["-w", "-O2", "-fno-modules"]),
        ]
    ),
    .target(
        name: "CDataChannel",
        dependencies: ["CJuice", "CSrtp", "CUsrsctp", .product(name: "OpenSSL", package: "OpenSSL-Package")],
        sources: ["libdatachannel/src"],
        cxxSettings: [
            .headerSearchPath("libdatachannel/include"),
            .headerSearchPath("libdatachannel/include/rtc"),
            .headerSearchPath("libdatachannel/src"),
            .headerSearchPath("libdatachannel/deps/plog/include"),
            .headerSearchPath("libdatachannel/deps/libjuice/include"),
            .headerSearchPath("libdatachannel/deps/libsrtp/include"),
            .headerSearchPath("libdatachannel/deps/libsrtp/crypto/include"),
            .headerSearchPath("libdatachannel/deps/usrsctp/usrsctplib"),
            .define("JUICE_STATIC"),
            .define("RTC_STATIC"),
            .define("RTC_EXPORTS"),
            .define("RTC_ENABLE_MEDIA", to: "1"),
            .define("RTC_ENABLE_WEBSOCKET", to: "0"),
            .define("RTC_SYSTEM_JUICE", to: "0"),
            .define("RTC_SYSTEM_SRTP", to: "0"),
            .define("USE_GNUTLS", to: "0"),
            .define("USE_NICE", to: "0"),
            .define("NDEBUG"),
            .unsafeFlags(["-w", "-O2"]),
        ]
    ),
    // `core` holds the files of DELOS for Android's app/src/main/jni/xbox-transport byte for byte (tools/xbox/check_core.py).
    .target(
        name: "CDelosXbox",
        dependencies: ["CDataChannel"],
        exclude: ["core/tests"],
        sources: ["core"],
        cSettings: [.unsafeFlags(["-O2", "-Wall", "-Wextra"])],
        cxxSettings: [
            .headerSearchPath("../CDataChannel/libdatachannel/include"),
            .define("RTC_STATIC"),
            .define("RTC_ENABLE_MEDIA", to: "1"),
            .define("RTC_ENABLE_WEBSOCKET", to: "0"),
            .unsafeFlags(["-O2", "-Wall", "-Wextra"]),
        ]
    ),
    // XBOX (docs/XBOX.md): its own protocol beside the PlayStation's, and its cloud's library
    .target(
        name: "DelosXbox", dependencies: ["DelosCore", "DelosData", "DelosHost", "DelosInput", "DelosMedia", "CDelosXbox"],
        // The licences of the libraries under CDelosXbox go wherever these are linked
        resources: [.copy("Licenses")],
        swiftSettings: strict + xboxParts,
        // A Release build without the variable has the C targets in its package and calls none of them: the linker drops them
        linkerSettings: xboxSwitch == nil ? [.unsafeFlags(["-Xlinker", "-dead_strip"], .when(configuration: .release))] : []
    ),
    .testTarget(name: "DelosXboxTests", dependencies: ["DelosXbox"], swiftSettings: strict + xboxParts),
]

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
    ] + (xbox ? [.library(name: "DelosXbox", targets: ["DelosXbox"])] : []),
    dependencies: [
        .package(url: "https://github.com/krzyzanowskim/OpenSSL-Package", exact: "4.1.1000"),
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
        .target(name: "DelosData", dependencies: ["DelosHost", "DelosMedia", "DelosInput", "DelosPlayStation"], swiftSettings: strict + xboxParts),
        // The liquid focus border's drops and mesh, worked out 60 times a second while a border runs: optimized in Debug builds too, as the media
        // pipeline is (a settings row's took 2.4 ms unoptimized, 0.04 ms optimized).
        .target(name: "DelosMercury", swiftSettings: strict + [.unsafeFlags(["-O"])]),
        .target(
            name: "DelosUI",
            dependencies: ["DelosData", "DelosInput", "DelosMedia", "DelosMercury", "DelosPlayStation", "DelosShelf"] + (xbox ? ["DelosXbox"] : []),
            // The bundled artwork of DELOS's own entries is copied as it is (`process` would flatten the four folders of the same file names)
            resources: [.process("Resources"), .copy("Artwork")],
            swiftSettings: strict + xboxParts,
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
        .testTarget(name: "DelosUITests", dependencies: ["DelosUI", "DelosShelf"], exclude: ["Fixtures"], swiftSettings: strict + xboxParts),
    ] + xboxTargets,
    cxxLanguageStandard: .cxx17
)
