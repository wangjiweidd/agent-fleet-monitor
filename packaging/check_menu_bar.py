#!/usr/bin/env python3
"""Menu-bar status fixtures, without reading credentials or querying providers."""
import pathlib, subprocess, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BUILD = pathlib.Path(subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip())
with tempfile.TemporaryDirectory(prefix="fleet-menu-check-") as tmp:
    binary = pathlib.Path(tmp) / "check"
    subprocess.run(["swiftc", "-parse-as-library", "-I", str(BUILD / "Modules"),
                    str(ROOT / "Sources/FleetApp/MenuBarPresentation.swift"),
                    str(ROOT / "Tests/Fixtures/MenuBarPresentationCheck.swift"),
                    *map(str, (BUILD / "FleetCore.build").glob("*.swift.o")), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True, timeout=10)
