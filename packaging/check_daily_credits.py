#!/usr/bin/env python3
"""Offline daily claim state-machine checks; Command Line Tools only, no accounts or network."""
import pathlib, subprocess, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BUILD = ROOT / ".build/arm64-apple-macosx/debug"
with tempfile.TemporaryDirectory(prefix="fleet-daily-check-") as tmp:
    command = ["swiftc", "-parse-as-library", "-I", str(BUILD / "Modules"),
               str(ROOT / "Tests/Fixtures/DailyCreditsCheck.swift")]
    for module in ("FleetCore", "FleetAdapters"):
        command += [str(x) for x in (BUILD / (module + ".build")).glob("*.swift.o")]
    command += ["-o", tmp + "/check"]
    subprocess.run(command, check=True, cwd=ROOT)
    subprocess.run([tmp + "/check"], check=True, cwd=ROOT)
