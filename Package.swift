// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacNotepad",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "NotepadCore"),
        .executableTarget(name: "MacNotepad", dependencies: ["NotepadCore"]),
        // A plain executable, so the checks run without Xcode's XCTest.
        .executableTarget(name: "SelfTest", dependencies: ["NotepadCore"]),
    ]
)
