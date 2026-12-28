// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "PuristCore",
	platforms: [.macOS(.v15)],
	products: [.library(name: "PuristCore", targets: ["PuristCore"])],
	targets: [
		.target(name: "PuristCore"),
		.testTarget(name: "PuristCoreTests", dependencies: ["PuristCore"]),
	],
	swiftLanguageModes: [.v5]
)
