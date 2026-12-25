#!/usr/bin/env python3
"""Real AppKit lifecycle checks plus native menu-popover regression; isolated views/preferences."""
import pathlib, plistlib, shutil, subprocess, tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
subprocess.run(["swift", "build", "--product", "fleet-monitor"], cwd=ROOT, check=True)
BUILD = pathlib.Path(subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip())
with tempfile.TemporaryDirectory(prefix="fleet-window-check-") as tmp:
    # Keep the existing full-view lifecycle checks, with packaged resources and an isolated defaults domain.
    app = pathlib.Path(tmp) / "WindowCheck.app"
    binary = app / "Contents/MacOS/window-check"
    binary.parent.mkdir(parents=True)
    (app / "Contents/Info.plist").write_bytes(plistlib.dumps({
        "CFBundleIdentifier": "app.agentfleetmonitor.window-check",
        "CFBundleExecutable": "window-check", "CFBundlePackageType": "APPL", "LSUIElement": True,
    }))
    shutil.copytree(BUILD / "AgentFleetMonitor_FleetApp.bundle", app / "Contents/Resources/AgentFleetMonitor_FleetApp.bundle")
    sources = [str(p) for p in (ROOT / "Sources/FleetApp").glob("*.swift") if p.name != "FleetMonitorApp.swift"]
    objects = [str(p) for module in ("FleetCore", "FleetAdapters", "FleetOrchestration") for p in (BUILD / (module + ".build")).glob("*.swift.o")]
    subprocess.run(["swiftc", "-I", str(BUILD / "Modules"), "-parse-as-library", "-o", str(binary)] + sources + [
        str(ROOT / "Tests/FleetUI/WindowBehaviorCheck.swift"),
    ] + objects, cwd=ROOT, check=True)
    subprocess.run([str(binary)], check=True, timeout=30)

    # Exercise real status-bar clicks and app activation; this fixture does not touch UserDefaults at all.
    command = ["swiftc", "-parse-as-library", str(ROOT / "Tests/Fixtures/WindowPresentationCheck.swift")]
    command += [str(ROOT / "Sources/FleetApp" / name) for name in (
        "StatusItemController.swift", "FloatingPanelController.swift", "SettingsPanelController.swift", "FleetPanelLayout.swift")]
    command += ["-o", tmp + "/check"]
    subprocess.run(command, check=True, cwd=ROOT)
    subprocess.run([tmp + "/check"], check=True, cwd=ROOT, timeout=30)
