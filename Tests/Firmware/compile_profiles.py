#!/usr/bin/env python3
"""Compile Arduino firmware for every hardware profile without flashing a device."""

import argparse
import json
from pathlib import Path
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--arduino-cli", default="arduino-cli", help="Path or name of arduino-cli")
    parser.add_argument("--output-dir", required=True, type=Path)
    parser.add_argument("--profile", action="append", help="Board ID (repeatable); default all")
    args = parser.parse_args()
    firmware = Path(__file__).resolve().parents[2] / "Firmware"
    profiles = {board["id"]: board for board in json.loads((firmware / "boards.json").read_text())}
    targets = args.profile or profiles.keys()
    unknown = set(targets) - profiles.keys()
    if unknown:
        parser.error(f"unknown profile: {', '.join(sorted(unknown))}")

    for target in targets:
        board = profiles[target]
        print(f"Compiling {target}", flush=True)
        subprocess.run(
            [
                args.arduino_cli,
                "compile",
                "--fqbn",
                board["fqbn"],
                "--build-property",
                f"compiler.cpp.extra_flags={board['buildFlags']}",
                "--output-dir",
                args.output_dir.resolve() / target,
                firmware / "AIScreen",
            ],
            check=True,
        )


if __name__ == "__main__":
    main()
