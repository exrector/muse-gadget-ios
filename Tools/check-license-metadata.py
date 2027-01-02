#!/usr/bin/env python3
"""Verify explicit file-level license coverage without sending code to a service."""
from __future__ import annotations

import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CUSTOM = "LicenseRef-PalAgain-NC-NoAI-1.0"
MEDIA = "LicenseRef-PalAgain-Media-Rights-Notice"
META_PORTS = {
    f"App/Sources/Protocol/{name}.swift"
    for name in ("MuseCallJoin", "MuseH264", "MuseMediaSession", "MuseSRTP", "MuseSTUN")
}
MEDIA_SUFFIXES = {".png", ".jpg", ".jpeg", ".gif", ".mp4", ".mov", ".wav", ".webp", ".svg", ".mp3"}
VALID = {
    CUSTOM, MEDIA, "Apache-2.0", "Apache-2.0 OR ISC OR MIT"
}
EXEMPT = {
    "LICENSE", "Vendor/mlkem-native-v6/upstream/LICENSE",
    "Vendor/muse-gadget-sdk",
}
LICENSE_DIR = "LICENSES/"


def main() -> int:
    entries = subprocess.check_output(["git", "ls-files", "-z"], cwd=ROOT).decode().split("\0")
    tracked = {p for p in entries if p}
    manifest = tomllib.loads((ROOT / "REUSE.toml").read_text(encoding="utf-8"))
    assert manifest["version"] == 1
    mapped: dict[str, str] = {}
    errors: list[str] = []
    for row in manifest["annotations"]:
        paths = row["path"] if isinstance(row["path"], list) else [row["path"]]
        expression = row["SPDX-License-Identifier"]
        if expression not in VALID:
            errors.append(f"unexpected license expression: {expression}")
        if not row.get("SPDX-FileCopyrightText"):
            errors.append(f"missing copyright metadata: {paths}")
        for p in paths:
            if p in mapped:
                errors.append(f"duplicate annotation: {p}")
            if any(char in p for char in "*?[]"):
                errors.append(f"explicit path required: {p}")
            mapped[p] = expression
    expected = {p for p in tracked if p not in EXEMPT and not p.startswith(LICENSE_DIR)}
    errors.extend(f"unclassified file: {p}" for p in sorted(expected - mapped.keys()))
    errors.extend(f"stale annotation: {p}" for p in sorted(mapped.keys() - expected))
    for p in sorted(expected & mapped.keys()):
        if p.startswith("Vendor/mlkem-native-v6/upstream/"):
            wanted = "Apache-2.0 OR ISC OR MIT"
        elif p in META_PORTS or p.startswith("Vendor/mlkem-native-v6/"):
            wanted = "Apache-2.0"
        elif p in {"App/Diagnostics/TinyASR/LICENSE", "App/Diagnostics/TinyASR/tinyasr.h"}:
            wanted = "Apache-2.0"
        elif p == "App/Sources/Services/DebugSyntheticInputFixture.swift" or Path(p).suffix.lower() in MEDIA_SUFFIXES:
            wanted = MEDIA
        else:
            # Mixed/provenance-sensitive files may have an explicit separate
            # rights notice or an upstream license; never infer ownership.
            continue
        if mapped[p] != wanted:
            errors.append(f"scope mismatch: {p}: expected {wanted}")
    if (ROOT / "LICENSE").read_bytes() != (ROOT / "LICENSES" / f"{CUSTOM}.txt").read_bytes():
        errors.append("canonical Pal Again license and root LICENSE differ")
    for ident in (CUSTOM, MEDIA, "Apache-2.0", "MIT", "ISC"):
        if not (ROOT / "LICENSES" / f"{ident}.txt").is_file():
            errors.append(f"missing license text: {ident}")
    if errors:
        print("\n".join(errors), file=sys.stderr)
        return 1
    print(f"License metadata: {len(mapped)} explicitly classified files; "
          f"{sum(v == MEDIA for v in mapped.values())} media rights notices; "
          "canonical license and upstream boundaries verified.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
