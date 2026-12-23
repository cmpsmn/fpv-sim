// swift-tools-version: 5.9

// FPV Scan: the simulator's iPhone companion app. Open this folder (FPVScan.swiftpm) in
// Xcode 15 or newer, pick your Apple ID team under Signing & Capabilities, plug in a
// LiDAR iPhone or iPad and press Run. See ../README.md.

import PackageDescription
import AppleProductTypes

let package = Package(
    name: "FPV Scan",
    platforms: [
        .iOS("17.0")
    ],
    products: [
        .iOSApplication(
            name: "FPV Scan",
            targets: ["AppModule"],
            bundleIdentifier: "com.campeistudio.fpvscan",
            teamIdentifier: "",
            displayVersion: "1.0",
            bundleVersion: "1",
            appIcon: .placeholder(icon: .camera),
            accentColor: .presetColor(.orange),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait
            ],
            capabilities: [
                .camera(purposeString: "FPV Scan uses the camera and LiDAR to measure your room, its furniture and the things lying around, so the simulator can rebuild it as a map.")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: "Sources"
        )
    ]
)
