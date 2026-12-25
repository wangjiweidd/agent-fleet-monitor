"""Exercise fleet-run's local supervision without calling either hosted service."""

import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


BINARY = Path(sys.argv[1] if len(sys.argv) > 1 else ".build/debug/fleet-run").resolve()


def wait_for_event(run_directory):
    deadline = time.monotonic() + 5
    while time.monotonic() < deadline:
        path = next(run_directory.glob("*/progress.json"), None)
        if path and json.loads(path.read_text())["tasks"][0].get("nativeSessionID"):
            return path
        time.sleep(0.05)
    raise AssertionError("mock executor did not start")


def assert_phases(path, expected):
    tasks = json.loads(path.read_text())["tasks"]
    assert [task["phase"] for task in tasks] == expected, tasks
    assert tasks[0]["attemptID"]
    assert "attemptID" not in tasks[1]


def check(case):
    with tempfile.TemporaryDirectory(prefix=f"fleet-{case}-") as folder:
        root = Path(folder)
        executable = root / "codex"
        release = root / "release"
        launches = root / "starts"
        executable.write_text(
            f"#!{sys.executable}\n"
            "import json, os, signal, time\n"
            "from pathlib import Path\n"
            "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n"
            "with Path('starts').open('a') as handle: handle.write('start\\n')\n"
            "print(json.dumps({'type': 'thread.started', 'thread_id': 'fixture'}), flush=True)\n"
            "for _ in range(100):\n"
            "    if Path('release').exists(): break\n"
            "    time.sleep(.1)\n"
        )
        executable.chmod(0o700)
        manifest = root / "workflow.json"
        manifest.write_text(json.dumps({
            "workspace": folder,
            "timeoutSeconds": 1 if case == "timeout" else 20,
            "tasks": [
                {"id": "owner", "executor": "codex", "prompt": "fixture"},
                {"id": "dependent", "executor": "codex", "prompt": "fixture", "dependencies": ["owner"]},
            ],
        }))
        runs = root / "runs"
        environment = dict(os.environ, PATH=f"{folder}:{os.environ['PATH']}")
        with subprocess.Popen(
            [str(BINARY), str(manifest), str(runs)],
            env=environment,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ) as runner:
            try:
                path = wait_for_event(runs)
                reconcile = [str(BINARY), "--reconcile", str(path)]
                if case == "crash":
                    assert subprocess.run(reconcile, capture_output=True, timeout=5).returncode != 0
                    runner.kill()
                    runner.wait(timeout=5)
                    subprocess.run(reconcile, check=True, capture_output=True, timeout=5)
                    assert_phases(path, ["unknown", "blocked"])
                    original = path.read_bytes()
                    subprocess.run(reconcile, check=True, capture_output=True, timeout=5)
                    assert path.read_bytes() == original
                else:
                    if case == "cancel":
                        runner.send_signal(signal.SIGINT)
                    assert runner.wait(timeout=8) != 0
                    expected = ["timedOut", "blocked"] if case == "timeout" else ["cancelled", "cancelled"]
                    assert_phases(path, expected)
                assert launches.read_text().splitlines() == ["start"]
            finally:
                release.touch()
                if runner.poll() is None:
                    runner.kill()
                    runner.wait(timeout=5)
        print(f"PASS {case}")


for scenario in ("timeout", "cancel", "crash"):
    check(scenario)
