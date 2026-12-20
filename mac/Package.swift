// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KatTodoCore",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "KatTodoCore", targets: ["KatTodoCore"]),
    ],
    targets: [
        .target(
            name: "KatTodoCore",
            path: "KatTodo/Core"
        ),
        .testTarget(
            name: "KatTodoCoreTests",
            dependencies: ["KatTodoCore"],
            path: "KatTodoTests"
        ),
    ]
)
