// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MurmurKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [
        .library(name: "MurmurCore", targets: ["MurmurCore"]),
        .library(name: "SpeechCore", targets: ["SpeechCore"]),
        .library(name: "AudioCapture", targets: ["AudioCapture"]),
        .library(name: "TextInjection", targets: ["TextInjection"]),
        .library(name: "HotkeyEngine", targets: ["HotkeyEngine"]),
        .library(name: "Vault", targets: ["Vault"]),
        .library(name: "MurmurUI", targets: ["MurmurUI"]),
        .library(name: "MarkdownKit", targets: ["MarkdownKit"]),
        .library(name: "Refinery", targets: ["Refinery"]),
        .library(name: "MediaControl", targets: ["MediaControl"]),
        .library(name: "Dictation", targets: ["Dictation"]),
        .library(name: "SettingsKit", targets: ["SettingsKit"]),
        .library(name: "CalendarKit", targets: ["CalendarKit"]),
        .library(name: "Intelligence", targets: ["Intelligence"]),
        .library(name: "MurmurMCP", targets: ["MurmurMCP"]),
        .executable(name: "murmur-mcp", targets: ["murmur-mcp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.15.7")
    ],
    targets: [
        .target(name: "MurmurCore"),
        .target(name: "SpeechCore", dependencies: [
            "MurmurCore", .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .target(name: "AudioCapture", dependencies: [
            "MurmurCore", .product(name: "FluidAudio", package: "FluidAudio")
        ]),
        .target(name: "TextInjection", dependencies: ["MurmurCore"]),
        .target(name: "HotkeyEngine", dependencies: ["MurmurCore"]),
        .target(name: "Vault", dependencies: ["MurmurCore"]),
        .target(name: "MurmurUI", dependencies: ["MurmurCore", "MarkdownKit"]),
        .target(name: "MarkdownKit"),
        .target(name: "MediaControl", dependencies: ["MurmurCore"]),
        .target(name: "Refinery", dependencies: ["MurmurCore"]),
        .target(name: "Dictation", dependencies: [
            "MurmurCore", "SpeechCore", "AudioCapture",
            "TextInjection", "HotkeyEngine", "Vault", "MurmurUI", "MediaControl", "Refinery",
        ]),
        .target(name: "SettingsKit", dependencies: ["MurmurCore", "Refinery"]),
        .target(name: "CalendarKit", dependencies: ["MurmurCore"]),
        .target(name: "Intelligence", dependencies: ["MurmurCore"]),
        .target(name: "MurmurMCP", dependencies: ["MurmurCore", "Vault"]),
        .executableTarget(name: "murmur-mcp", dependencies: ["MurmurMCP", "Vault"]),
        .testTarget(name: "MurmurCoreTests", dependencies: ["MurmurCore"]),
        .testTarget(name: "SpeechCoreTests", dependencies: ["SpeechCore"]),
        .testTarget(name: "AudioCaptureTests", dependencies: ["AudioCapture"]),
        .testTarget(name: "TextInjectionTests", dependencies: ["TextInjection"]),
        .testTarget(name: "HotkeyEngineTests", dependencies: ["HotkeyEngine"]),
        .testTarget(name: "VaultTests", dependencies: ["Vault"]),
        .testTarget(name: "MurmurUITests", dependencies: ["MurmurUI"]),
        .testTarget(name: "MarkdownKitTests", dependencies: ["MarkdownKit"]),
        .testTarget(name: "MediaControlTests", dependencies: ["MediaControl"]),
        .testTarget(name: "RefineryTests", dependencies: ["Refinery"]),
        .testTarget(name: "DictationTests", dependencies: ["Dictation"]),
        .testTarget(name: "SettingsKitTests", dependencies: ["SettingsKit"]),
        .testTarget(name: "CalendarKitTests", dependencies: ["CalendarKit"]),
        .testTarget(name: "MurmurMCPTests", dependencies: ["MurmurMCP", "Vault"]),
        .testTarget(name: "IntelligenceTests", dependencies: ["Intelligence", "Vault", "CalendarKit"]),
    ]
)
