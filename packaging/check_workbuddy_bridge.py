#!/usr/bin/env python3
"""Offline native broker checks. Only a temporary Unix socket; no real client or accounts."""
import base64, hashlib, hmac, json, os, pathlib, secrets, socket, subprocess, tempfile, threading

ROOT = pathlib.Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix="fb-", dir="/tmp") as tmp:
    binary = tmp + "/check"
    subprocess.run(["swiftc", "-parse-as-library", str(ROOT / "Sources/FleetAdapters/WorkBuddyDesktopBridge.swift"),
                    str(ROOT / "Tests/Fixtures/WorkBuddyBridgeCheck.swift"), "-o", binary], check=True)
    for scenario in ("valid", "allowlist", "proof", "revoke", "id", "oversize", "permissions", "symlink"):
        directory = pathlib.Path(tmp) / scenario / "wbipc"
        directory.mkdir(parents=True, mode=0o700)
        endpoint = str(directory / "b-deadbeef.sock")
        ticket = secrets.token_urlsafe(32)
        descriptor = directory / "endpoint.json"
        descriptor.write_text(json.dumps({"endpoint": endpoint, "ticket": ticket}))
        descriptor.chmod(0o600)
        errors = []
        server = socket.socket(socket.AF_UNIX)
        server.bind(endpoint); os.chmod(endpoint, 0o600); server.listen(1); server.settimeout(5)
        def run_server():
            try:
                connection, _ = server.accept()
                with connection:
                    connection.settimeout(5)
                    stream = connection.makefile("rb")
                    def read(): return json.loads(stream.readline(1000000))
                    def send(value):
                        data = (json.dumps(value) + "\n").encode()
                        # Fragment frames to verify the Swift client doesn't assume one recv per message.
                        for i in range(0, len(data), 19): connection.sendall(data[i:i+19])
                    hello = read(); nonce = hello["client_nonce"]; sn = secrets.token_urlsafe(16)
                    assert hello["ticket_id"] == hashlib.sha256(ticket.encode()).hexdigest()[:16]
                    def proof(side):
                        transcript = b""
                        for value in [side, "1", endpoint, nonce, sn]:
                            data = value.encode(); transcript += len(data).to_bytes(4, "big") + data
                        return base64.urlsafe_b64encode(hmac.new(ticket.encode(), transcript, hashlib.sha256).digest()).decode().rstrip("=")
                    send({"type": "session_challenge", "protocol": 1, "server_nonce": sn,
                          "server_proof": "invalid" if scenario == "proof" else proof("wbipc-s")})
                    if scenario == "proof": return
                    assert read()["client_proof"] == proof("wbipc-c")
                    send({"type": "session_hello_ack", "protocol": 1, "pipes": ["wb.request"]})
                    rpc = read(); assert rpc["method"] == "broker/GetPipe"
                    send({"id": rpc["id"], "result": {"channel": "c:wb.request", "methods": ["http.fetch"]}})
                    if scenario == "allowlist":
                        assert stream.readline() == b""  # Forbidden endpoint wasn't sent to the broker.
                        return
                    for path in ["/billing/meter/get-user-resource-summary", "/v2/billing/meter/checkin-activity-status"]:
                        rpc = read(); assert rpc["method"] == "c:wb.request/http.fetch"
                        assert rpc["mode"] == "call" and rpc["params"]["path"] == path
                        if scenario == "oversize":
                            connection.sendall(b"x" * 1000001); return
                        if scenario == "revoke":
                            send({"id": rpc["id"], "error": {"code": "E_REVOKED"}}); return
                        send({"id": rpc["id"] + (1 if scenario == "id" else 0), "result": {
                            "status": 200, "headers": {}, "body_b64": base64.b64encode(b"fixture").decode()}})
                        if scenario == "id": return
            except (BrokenPipeError, ConnectionResetError):
                if scenario not in ("proof", "id", "oversize"): errors.append("unexpected disconnect")
            except Exception as error: errors.append(repr(error))
        if scenario == "permissions": descriptor.chmod(0o644)
        if scenario == "symlink":
            real = directory / "real.json"; descriptor.rename(real); descriptor.symlink_to(real)
        thread = None
        if scenario not in ("permissions", "symlink"):
            thread = threading.Thread(target=run_server); thread.start()
        subprocess.run([binary, str(descriptor), scenario], check=True, timeout=10)
        if thread: thread.join(6); assert not thread.is_alive()
        server.close()
        assert not errors, errors
