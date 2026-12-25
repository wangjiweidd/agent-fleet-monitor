import Foundation

/// Resolve resources from a packaged app without relying on the build directory.
enum FleetResources {
    static let bundle: Bundle? = {
        let name = "AgentFleetMonitor_FleetApp.bundle"
        for base in [Bundle.main.resourceURL, Bundle.main.bundleURL].compactMap({ $0 }) {
            if let bundle = Bundle(url: base.appendingPathComponent(name)) { return bundle }
        }
        return nil
    }()

    static func url(_ name: String, _ ext: String) -> URL? {
        bundle?.url(forResource: name, withExtension: ext, subdirectory: "Resources")
    }
}
