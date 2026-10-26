import Foundation

// Only compiled by the standalone hosted test target. SwiftPM provides its
// own Bundle.module in the ordinary package tests.
private final class Stage4BundleAnchor: NSObject {}

extension Bundle {
    static var module: Bundle { Bundle(for: Stage4BundleAnchor.self) }
}
