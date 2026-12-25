#!/usr/bin/env python3
"""从本机 Claude.app / ChatGPT.app 的 .icns 提取 128px logo PNG。

输出到 Sources/FleetApp/Resources/（SPM target resources，LogoAssets.swift 读取）。
只用标准库。package.sh 会在需要时自动调用，也可以手动跑：
    python3 packaging/extract_logos.py
"""
import struct
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
OUT = REPO / "Sources" / "FleetApp" / "Resources"
OUT.mkdir(parents=True, exist_ok=True)

SOURCES = {
    "claude.png": Path("/Applications/Claude.app/Contents/Resources/electron.icns"),
    "codex.png": Path("/Applications/ChatGPT.app/Contents/Resources/app.icns"),
}

# icns 里的 128x128 PNG 元素
WANT = "ic07"
PNG_MAGIC = b"\x89PNG\r\n\x1a\n"


def extract_png(icns_path: Path) -> bytes:
    data = icns_path.read_bytes()
    if data[:4] != b"icns":
        raise ValueError(f"not an icns file: {icns_path}")
    off = 8
    while off + 8 <= len(data):
        typ = data[off:off + 4].decode("ascii", errors="replace")
        ln = struct.unpack(">I", data[off + 4:off + 8])[0]
        if ln < 8:
            break
        if typ == WANT:
            payload = data[off + 8:off + ln]
            if not payload.startswith(PNG_MAGIC):
                raise ValueError(f"{WANT} in {icns_path} is not PNG")
            return payload
        off += ln
    raise ValueError(f"{WANT} not found in {icns_path}")


def main() -> None:
    for name, src in SOURCES.items():
        if not src.exists():
            print(f"跳过 {name}：找不到 {src}")
            continue
        png = extract_png(src)
        dest = OUT / name
        dest.write_bytes(png)
        print(f"wrote {dest} ({len(png)} bytes)")


if __name__ == "__main__":
    main()
