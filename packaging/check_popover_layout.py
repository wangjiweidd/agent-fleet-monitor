#!/usr/bin/env python3
"""Render real SwiftUI popover views against isolated data, without accounts or network calls."""
import pathlib
import argparse
import shutil
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BUILD = pathlib.Path(subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip())
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--output", type=pathlib.Path, help="Keep selected previews at this path; otherwise screenshots are temporary")
parser.add_argument("--width", type=int, help="Isolated viewport width; does not change production screen settings")
parser.add_argument("--reduce-transparency", action="store_true", help="Exercise the opaque fallback in isolated source copies")
parser.add_argument("--recent-tasks", action="store_true", help="Render the recent task scope using an isolated view copy")
args = parser.parse_args()
OUTPUT = args.output.resolve() if args.output is not None else None
with tempfile.TemporaryDirectory(prefix="fleet-layout-check-") as directory:
    target = pathlib.Path(directory)
    output = OUTPUT if OUTPUT is not None else target / "screenshots"
    shutil.copytree(BUILD / "AgentFleetMonitor_FleetApp.bundle", target / "AgentFleetMonitor_FleetApp.bundle")
    names = ["MenuBarView.swift", "QuotaCardView.swift", "QuotaCardRow.swift", "InlineTaskSummary.swift", "DailyCreditButton.swift",
             "FleetPanelLayout.swift", "FleetGlass.swift", "FleetMark.swift", "LogoAssets.swift", "FleetResources.swift", "Format.swift", "TaskNavigation.swift"]
    command = ["swiftc", "-parse-as-library", "-I", str(BUILD / "Modules"), str(ROOT / "Tests/Fixtures/SingleRowPopoverCheck.swift")]
    for name in names:
        source = ROOT / "Sources/FleetApp" / name
        content = source.read_text()
        isolated = False
        if name == "FleetPanelLayout.swift" and args.width is not None:
            import re
            content, replaced = re.subn(r"static var width: CGFloat \{[^\n]+\}", f"static var width: CGFloat {{ {args.width} }}", content)
            assert replaced == 1
            isolated = True
        if args.reduce_transparency and "@Environment(\\.accessibilityReduceTransparency) private var reduceTransparency" in content:
            content = content.replace("@Environment(\\.accessibilityReduceTransparency) private var reduceTransparency", "private let reduceTransparency = true")
            isolated = True
        if args.recent_tasks and name == "InlineTaskSummary.swift":
            assert "@State var showRecent = false" in content
            content = content.replace("@State var showRecent = false", "@State var showRecent = true")
            isolated = True
        if isolated:
            source = target / name
            source.write_text(content)
        command.append(str(source))
    command += [str(path) for path in (BUILD / "FleetCore.build").glob("*.swift.o")]
    command += ["-o", str(target / "check")]
    subprocess.run(command, cwd=ROOT, check=True)
    subprocess.run([str(target / "check"), str(output)], cwd=ROOT, check=True, timeout=30)
