#!/usr/bin/env python3
"""Offline native Claude App credential selection; fake tokens only, no keychain queries."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = r'''import Foundation
@main struct Check {
    static func main() {
        let account = "11111111-1111-4111-8111-111111111111"
        let client = "22222222-2222-4222-8222-222222222222"
        let org = "33333333-3333-4333-8333-333333333333"
        let now = Date(timeIntervalSince1970: 1000)
        let key = "acct:\(account)|\(client):\(org):https://api.anthropic.com:user:profile"
        let entry: [String:Any] = ["token":"fake-profile-token", "expiresAt":2_000_000.0, "identityChecked":true]
        func selected(_ cache:[String:Any], _ id:String = account) -> ClaudeDesktopOAuthSession.Credential? {
            ClaudeDesktopOAuthSession.select(cache:cache, account:id, now:now)
        }
        precondition(selected([key:entry])?.token == "fake-profile-token")
        precondition(selected([key:entry])?.organization.uuidString.lowercased() == org)
        precondition(selected([key:entry], "44444444-4444-4444-8444-444444444444") == nil)
        precondition(selected([key:entry], "bad-account") == nil)
        var expired = entry; expired["expiresAt"] = 1_000_000.0
        precondition(selected([key:expired]) == nil)
        var unchecked = entry; unchecked["identityChecked"] = false
        precondition(selected([key:unchecked]) == nil)
        var invalid = entry; invalid["token"] = "fake\nheader"
        precondition(selected([key:invalid]) == nil)
        precondition(selected([key.replacingOccurrences(of:"api.anthropic.com",with:"other.example"):entry]) == nil)
        precondition(selected([key.replacingOccurrences(of:"user:profile",with:"user:inference"):entry]) == nil)
        var broader = entry; broader["token"] = "fake-broader-token"
        let broaderKey = key + " user:inference"
        precondition(selected([broaderKey:broader,key:entry])?.token == "fake-profile-token")
        precondition(selected([broaderKey:broader])?.token == "fake-broader-token")
        let otherOrgKey = key.replacingOccurrences(of:org,with:"55555555-5555-4555-8555-555555555555")
        precondition(selected([key:entry,otherOrgKey:entry]) == nil)
        print("PASS Claude App native auth: account binding, expiry, identity, origin, scope and profile preference")
    }
}
'''
with tempfile.TemporaryDirectory(prefix="fleet-claude-auth-check-") as directory:
    file = Path(directory) / "Check.swift"
    binary = Path(directory) / "check"
    file.write_text(source)
    sources = [root / "Sources/FleetAdapters" / name for name in [
        "ClaudeDesktopOAuthSession.swift", "ClaudeDesktopSession.swift", "ChromiumCookieCipher.swift"]]
    subprocess.run(["swiftc", "-parse-as-library", str(file), *map(str,sources), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
