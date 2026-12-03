// swift-tools-version: 5.9
import PackageDescription

let package = Package(name: "PhotoCrop", platforms: [.iOS(.v17)], products: [.library(name: "PhotoCrop", targets: ["PhotoCrop"])], targets: [.target(name: "PhotoCrop")])
