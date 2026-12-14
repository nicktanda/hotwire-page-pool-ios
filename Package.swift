// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "HotwirePagePool",
    platforms: [.iOS(.v15)],
    products: [
        .library(name: "HotwirePagePool", targets: ["HotwirePagePool"])
    ],
    dependencies: [
        .package(url: "https://github.com/hotwired/hotwire-native-ios", exact: "1.2.2")
    ],
    targets: [
        .target(
            name: "HotwirePagePool",
            dependencies: [.product(name: "HotwireNative", package: "hotwire-native-ios")],
            resources: [.process("Resources")]
        ),
        .testTarget(
            name: "HotwirePagePoolTests",
            dependencies: ["HotwirePagePool"]
        )
    ]
)
