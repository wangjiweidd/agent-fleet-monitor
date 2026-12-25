import Foundation

@main struct Check {
    static func main() throws {
        let file = URL(fileURLWithPath: CommandLine.arguments[1])
        let scenario = CommandLine.arguments[2]
        do {
            let bridge = try WorkBuddyDesktopBridge(descriptorFile: file)
            if scenario == "allowlist" {
                do { _ = try bridge.request("/v2/user/purchase"); fatalError("Unexpected write path accepted") }
                catch WorkBuddyDesktopBridge.Failure.untrusted { print("PASS endpoint allowlist"); return }
            }
            let response = try bridge.request("/billing/meter/get-user-resource-summary")
            guard scenario == "valid", response.status == 200,
                  String(data: response.data, encoding: .utf8) == "fixture" else { fatalError("Unexpected broker success") }
            let status = try bridge.request("/v2/billing/meter/checkin-activity-status")
            precondition(status.status == 200)
            print("PASS authenticated broker, partial frames, sequential requests on one connection")
        } catch {
            precondition(scenario != "valid" && scenario != "allowlist", "Unexpected broker failure")
            switch (scenario, error) {
            case ("proof", WorkBuddyDesktopBridge.Failure.authentication),
                 ("revoke", WorkBuddyDesktopBridge.Failure.authentication),
                 ("id", WorkBuddyDesktopBridge.Failure.protocolChanged),
                 ("oversize", WorkBuddyDesktopBridge.Failure.protocolChanged),
                 ("permissions", WorkBuddyDesktopBridge.Failure.untrusted),
                 ("symlink", WorkBuddyDesktopBridge.Failure.untrusted): print("PASS \(scenario) rejected")
            default: fatalError("Wrong broker failure classification")
            }
        }
    }
}
