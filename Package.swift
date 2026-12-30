// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "YuanFTP",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "YuanFTPCore",
            targets: ["YuanFTPCore"]
        ),
        .executable(
            name: "YuanFTP",
            targets: ["YuanFTPApp"]
        )
    ],
    targets: [
        .target(
            name: "CShim",
            path: "Sources/CShim",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags([
                    "-I/opt/homebrew/opt/libssh2/include",
                    "-I/opt/homebrew/opt/openssl@3/include"
                ])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L/opt/homebrew/opt/libssh2/lib",
                    "-L/opt/homebrew/opt/openssl@3/lib"
                ]),
                .linkedLibrary("ssh2"),
                .linkedLibrary("ssl"),
                .linkedLibrary("crypto"),
                .linkedLibrary("z")
            ]
        ),
        .target(
            name: "YuanFTPCore",
            dependencies: ["CShim"],
            path: "Sources/YuanFTPCore",
            swiftSettings: [
                .unsafeFlags([
                    "-I/opt/homebrew/opt/libssh2/include",
                    "-I/opt/homebrew/opt/openssl@3/include"
                ])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L/opt/homebrew/opt/libssh2/lib",
                    "-L/opt/homebrew/opt/openssl@3/lib"
                ]),
                .linkedLibrary("ssh2"),
                .linkedLibrary("ssl"),
                .linkedLibrary("crypto"),
                .linkedLibrary("z"),
                .linkedFramework("CoreServices")
            ]
        ),
        .executableTarget(
            name: "YuanFTPApp",
            dependencies: ["YuanFTPCore"],
            path: "Sources/YuanFTPApp",
            swiftSettings: [
                .unsafeFlags([
                    "-I/opt/homebrew/opt/libssh2/include",
                    "-I/opt/homebrew/opt/openssl@3/include"
                ])
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L/opt/homebrew/opt/libssh2/lib",
                    "-L/opt/homebrew/opt/openssl@3/lib"
                ]),
                .linkedLibrary("ssh2"),
                .linkedLibrary("ssl"),
                .linkedLibrary("crypto"),
                .linkedLibrary("z"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "YuanFTPTests",
            dependencies: ["YuanFTPCore"],
            path: "Tests/YuanFTPTests",
            swiftSettings: [
                .unsafeFlags([
                    "-I/opt/homebrew/opt/libssh2/include",
                    "-I/opt/homebrew/opt/openssl@3/include"
                ])
            ]
        )
    ]
)
