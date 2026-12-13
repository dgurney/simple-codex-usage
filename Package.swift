// swift-tools-version: 6.2
import PackageDescription

let package = Package(
	name: "simple-codex-usage",
	platforms: [.macOS(.v26)],
	targets: [
		.executableTarget(
			name: "CodexUsage",
			path: "Sources/CodexUsage"),
		.testTarget(
			name: "CodexUsageTests",
			dependencies: ["CodexUsage"],
			path: "Tests/CodexUsageTests"),
	]
)
