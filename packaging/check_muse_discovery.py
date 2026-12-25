#!/usr/bin/env python3
"""Exercise discovery failures with an isolated URLSession protocol; no accounts or network."""
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix="fleet-muse-discovery-") as directory:
    executable = pathlib.Path(directory) / "check"
    subprocess.run(["rtk", "swiftc", "-parse-as-library",
                    str(ROOT / "Sources/FleetAdapters/MuseActionDiscovery.swift"),
                    str(ROOT / "Tests/Fixtures/MuseDiscoveryCheck.swift"),
                    "-o", str(executable)], cwd=ROOT, check=True)
    subprocess.run([str(executable)], cwd=ROOT, check=True, timeout=15)
