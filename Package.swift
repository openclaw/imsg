// swift-tools-version: 6.1
import PackageDescription

let package = Package(
  name: "imsg",
  platforms: [.macOS(.v14)],
  products: [
    .library(name: "IMsgCore", targets: ["IMsgCore"]),
    .library(name: "IMsgRPC", targets: ["IMsgRPC"]),
    .executable(name: "imsg", targets: ["imsg"]),
  ],
  dependencies: [
    .package(url: "https://github.com/steipete/Commander.git", from: "0.3.0"),
    .package(url: "https://github.com/stephencelis/SQLite.swift.git", from: "0.17.0"),
    .package(url: "https://github.com/stephencelis/CSQLite", from: "3.50.4"),
    .package(url: "https://github.com/PhoneNumberKit/PhoneNumberKit.git", from: "5.0.13"),
  ],
  targets: {
    var targets: [Target] = [
      .target(
        name: "IMsgCore",
        dependencies: [
          .product(name: "SQLite", package: "SQLite.swift"),
          .product(
            name: "SQLiteSwiftCSQLite", package: "CSQLite", condition: .when(platforms: [.linux])),
          .product(name: "PhoneNumberKit", package: "PhoneNumberKit"),
        ],
        linkerSettings: [
          .linkedFramework("ScriptingBridge", .when(platforms: [.macOS])),
          .linkedFramework("Contacts", .when(platforms: [.macOS])),
        ]
      ),
      .target(
        name: "IMsgRPC",
        dependencies: [
          "IMsgCore"
        ],
        linkerSettings: [
          .linkedFramework("ImageIO", .when(platforms: [.macOS])),
          .linkedFramework("LinkPresentation", .when(platforms: [.macOS])),
          .linkedFramework("UniformTypeIdentifiers", .when(platforms: [.macOS])),
        ]
      ),
      .executableTarget(
        name: "imsg",
        dependencies: [
          "IMsgCore",
          "IMsgRPC",
          .product(name: "Commander", package: "Commander"),
        ],
        exclude: [
          "Resources/Info.plist"
        ],
        linkerSettings: [
          .linkedFramework("ImageIO", .when(platforms: [.macOS])),
          .linkedFramework("LinkPresentation", .when(platforms: [.macOS])),
          .linkedFramework("UniformTypeIdentifiers", .when(platforms: [.macOS])),
          .unsafeFlags(
            [
              "-Xlinker", "-sectcreate",
              "-Xlinker", "__TEXT",
              "-Xlinker", "__info_plist",
              "-Xlinker", "Sources/imsg/Resources/Info.plist",
            ],
            .when(platforms: [.macOS])
          ),
        ]
      ),
    ]

    targets.append(.testTarget(name: "IMsgRPCTests", dependencies: ["IMsgRPC"]))

    #if os(macOS)
      targets.append(contentsOf: [
        .testTarget(
          name: "IMsgCoreTests",
          dependencies: [
            "IMsgCore"
          ],
          resources: [.copy("Fixtures")]
        ),
        .testTarget(
          name: "imsgTests",
          dependencies: [
            "imsg",
            "IMsgCore",
            "IMsgRPC",
          ],
          exclude: [
            "README-live.md"
          ]
        ),
      ])
    #else
      targets.append(
        .testTarget(
          name: "IMsgLinuxTests",
          dependencies: [
            "imsg",
            "IMsgCore",
            "IMsgRPC",
            .product(name: "SQLite", package: "SQLite.swift"),
          ],
          path: "TestsLinux"
        ))
    #endif

    return targets
  }()
)
