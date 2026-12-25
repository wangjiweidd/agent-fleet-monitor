#!/usr/bin/env python3
"""Offline navigation checks with isolated, inert agent processes on private PTYs."""
import os
import pathlib
import plistlib
import pty
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BUILD = pathlib.Path(subprocess.check_output(["swift", "build", "--show-bin-path"], cwd=ROOT, text=True).strip())
UUID = "11111111-2222-4333-8444-555555555555"
OTHER = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee"

with tempfile.TemporaryDirectory(prefix="fleet-navigation-check-") as directory:
    folder = pathlib.Path(directory)
    locks = folder / ".codex-cay/thread-writer-locks"
    locks.mkdir(parents=True)
    (folder / ".claude/sessions").mkdir(parents=True)
    for identifier in (UUID, OTHER):
        (locks / (identifier + ".lock")).touch()
    source = folder / "hold.c"
    source.write_text('#include <fcntl.h>\n#include <unistd.h>\nint main(int argc,char **argv) { if(argc>1 && open(argv[1],O_RDONLY)<0) return 2; sleep(60); return 0; }\n')
    children, terminals = [], []
    try:
        for name, lock in [("codex", UUID), ("claude", OTHER)]:
            binary = folder / name
            subprocess.run(["clang", str(source), "-o", str(binary)], check=True)
            master, slave = pty.openpty()
            terminals.extend([master, slave])
            def attach_terminal():
                os.setsid()
                import fcntl, termios
                fcntl.ioctl(0, termios.TIOCSCTTY, 0)
            child = subprocess.Popen([str(binary), str(locks / (lock + ".lock"))],
                                     stdin=slave, stdout=slave, stderr=slave, preexec_fn=attach_terminal)
            children.append((child, os.ttyname(slave)))
        child, claude_tty = children[1]
        native_start = subprocess.check_output(["/bin/ps", "-p", str(child.pid), "-o", "lstart="], text=True, env={**os.environ, "TZ": "UTC", "LC_ALL": "C"}).strip()
        command = ["swiftc", "-parse-as-library", "-I", str(BUILD / "Modules"),
                   str(ROOT / "Tests/Fixtures/TaskNavigationCheck.swift"),
                   str(ROOT / "Sources/FleetApp/TaskNavigation.swift")]
        command += [str(p) for p in (BUILD / "FleetCore.build").glob("*.swift.o")]
        command += ["-o", str(folder / "check")]
        subprocess.run(command, cwd=ROOT, check=True)
        subprocess.run([str(folder / "check"), str(folder), str(child.pid), children[0][1], claude_tty, native_start], check=True, timeout=30)
        # Compile both native selection scripts without executing them or requesting automation.
        navigation = (ROOT / "Sources/FleetApp/TaskNavigation.swift").read_text()
        for name in ("iTermScript", "terminalScript"):
            script = navigation.split('static let ' + name + ' = """', 1)[1].split('"""', 1)[0]
            subprocess.run(["/usr/bin/osacompile", "-o", str(folder / (name + ".scpt")), "-e", script], check=True)
        info = plistlib.loads((ROOT / "packaging/Info.plist").read_bytes())
        assert info.get("NSAppleEventsUsageDescription")
        print("PASS native iTerm/Terminal script compilation and packaged automation description")
        command = ["swiftc", "-parse-as-library", "-I", str(BUILD / "Modules"),
                   str(ROOT / "Tests/Fixtures/TaskNavigationClickCheck.swift")]
        command += [str(p) for p in (ROOT / "Sources/FleetApp").glob("*.swift") if p.name != "FleetMonitorApp.swift"]
        command += [str(p) for module in ("FleetCore", "FleetAdapters") for p in (BUILD / (module + ".build")).glob("*.swift.o")]
        command += ["-o", str(folder / "click-check")]
        subprocess.run(command, cwd=ROOT, check=True)
        subprocess.run([str(folder / "click-check")], cwd=ROOT, check=True, timeout=30)
    finally:
        for child, _ in children:
            if child.poll() is None:
                child.terminate(); child.wait(timeout=5)
        for fd in terminals:
            os.close(fd)
