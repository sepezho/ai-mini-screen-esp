#!/usr/bin/env python3
"""Build the real sketch and Adafruit GFX natively; compare synthetic USB fixtures.

Requires a C++17 compiler, Pillow and Adafruit GFX (goldens use 1.12.6).
Run: python3 Tests/Firmware/screenshots.py --gfx /path/to/Adafruit_GFX_Library
After reviewing an intentional design change, pass --update to replace the images.
"""

import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile

from PIL import Image, ImageChops

HERE = Path(__file__).resolve().parent
SKETCH = HERE.parents[1] / "Firmware" / "AIScreen"
GOLDENS = HERE / "Goldens"
VIEWS = "roster idle working attention completion counts clock message standby".split()
EDGES = "message-limit mascot-off clock-12h clock-24h clock-locale counts-wide field-limits roster-page-two compact limits usage".split()
SIZE = (240, 240)
FRAME_BYTES = 240 * 240 * 3
POSTER_FRAME = 4


def find_gfx(configured):
    candidates = [configured, os.getenv("ADAFRUIT_GFX"),
                  Path.home() / "Documents/Arduino/libraries/Adafruit_GFX_Library",
                  Path.home() / "Arduino/libraries/Adafruit_GFX_Library"]
    for path in candidates:
        if path and (Path(path) / "Adafruit_GFX.cpp").is_file():
            return Path(path).resolve()
    raise SystemExit("Supply the installed Adafruit GFX library directory with --gfx.")


def build_capture(gfx, temp):
    # GFX includes BusIO by default. Its RAM canvas uses neither bus.
    for header in ("Print", "SPI", "Adafruit_I2CDevice", "Adafruit_SPIDevice"):
        (temp / f"{header}.h").write_text('#include "Arduino.h"\n')
    binary = temp / "capture"
    compiler = [os.getenv("CXX", "c++"), "-std=c++17", "-O2", "-DARDUINO=108",
                "-I", HERE / "host", "-I", temp, "-I", gfx, "-I", SKETCH,
                HERE / "capture.cpp", *sorted(SKETCH.glob("*.cpp")),
                gfx / "Adafruit_GFX.cpp", "-o", binary]
    subprocess.run(compiler, check=True)
    subprocess.run([binary, temp], check=True)
    # Exercise both rectangular orientations and a canvas larger than one run.
    for profile in (1, 8, 9):
        subprocess.run([*compiler, f"-DAI_SCREEN_BOARD={profile}"], check=True)
        subprocess.run([binary, "--rotation-only"], check=True)


def read_frame(path, index):
    with path.open("rb") as stream:
        stream.seek(index * FRAME_BYTES)
        return Image.frombytes("RGB", SIZE, stream.read(FRAME_BYTES))


def tile(images, columns):
    gap = 8
    rows = (len(images) + columns - 1) // columns
    surface = Image.new("RGB", (columns * 240 + (columns - 1) * gap,
                                rows * 240 + (rows - 1) * gap), (47, 52, 63))
    for i, image in enumerate(images):
        surface.paste(image, (i % columns * (240 + gap), i // columns * (240 + gap)))
    return surface


def check_png(name, actual, update):
    path = GOLDENS / f"{name}.png"
    if update:
        actual.save(path, optimize=True)
    with Image.open(path) as stored:
        if stored.size != actual.size or ImageChops.difference(stored.convert("RGB"), actual).getbbox():
            raise SystemExit(f"Screenshot differs: {path}")


def filmstrip(temp, update):
    path = GOLDENS / "motion.gif"
    scenes = ["roster", "working", "attention", "completion"]
    frames = [tile([read_frame(temp / f"{v}.rgb", i) for v in scenes], 2) for i in range(64)]
    if update:
        colors = sorted({rgb for frame in frames for _, rgb in frame.getcolors(256)})
        palette = Image.new("P", (1, 1))
        palette.putpalette([v for color in colors for v in color] + [0] * (768 - 3 * len(colors)))
        indexed = [im.quantize(palette=palette, dither=Image.Dither.NONE) for im in frames]
        indexed[0].save(path, save_all=True, append_images=indexed[1:], duration=80,
                        loop=0, disposal=1, optimize=False)
    with Image.open(path) as animation:
        if animation.info.get("loop") != 0:
            raise SystemExit(f"Animation loop differs: {path}")
        logical_frame = 0
        for frame in range(animation.n_frames):
            animation.seek(frame)
            duration = animation.info["duration"]
            samples, remainder = divmod(duration, 80)
            if remainder or samples < 1 or logical_frame + samples > len(frames):
                raise SystemExit(f"Animation duration differs at {frame}: {path}")
            actual = animation.convert("RGB")
            for expected in frames[logical_frame:logical_frame + samples]:
                if ImageChops.difference(actual, expected).getbbox():
                    raise SystemExit(f"Animation frame {frame} differs: {path}")
            logical_frame += samples
        if logical_frame != len(frames):
            raise SystemExit(f"Animation length differs: {path}")


def verify_adaptive(temp, update):
    manifest = json.loads((SKETCH.parent / "boards.json").read_text())
    compiled_profiles = (temp / "profiles.txt").read_text().splitlines()
    assert compiled_profiles == [f"{board['id']} {board['width']} {board['height']}" for board in manifest]
    for index, board in enumerate(manifest):
        assert board["buildFlags"] == f"-DAI_SCREEN_BOARD={index}"
    sizes = {(board["width"], board["height"]) for board in manifest}
    for width, height in sorted(sizes):
        for view in ("roster", "limits", "usage"):
            name = f"adaptive-{view}-{width}x{height}"
            pixels = (temp / f"{name}.rgb").read_bytes()
            assert len(pixels) == width * height * 3
            check_png(name, Image.frombytes("RGB", (width, height), pixels), update)
    print(f"{len(manifest)} hardware profiles across {len(sizes)} adaptive geometries.")


def verify(temp, update):
    if update:
        GOLDENS.mkdir(exist_ok=True)
    digests = {}
    posters = []
    for name in VIEWS + EDGES:
        path = temp / f"{name}.rgb"
        count = 64 if name in VIEWS else 1
        if path.stat().st_size != count * FRAME_BYTES:
            raise SystemExit(f"Incomplete RGB capture: {name}")
        image = read_frame(path, POSTER_FRAME if count > 1 else 0)
        check_png(name, image, update)
        if name in VIEWS:
            posters.append(image)
            digests[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    check_png("overview", tile(posters, 4), update)
    expected = GOLDENS / "motion-sha256.json"
    if update:
        expected.write_text(json.dumps(digests, indent=2) + "\n")
    if json.loads(expected.read_text()) != digests:
        raise SystemExit("RGB565 animation regression in one or more views")
    filmstrip(temp, update)
    verify_adaptive(temp, update)
    print(f"{len(VIEWS + EDGES)} screenshots, overview, 64 GIF samples and {len(VIEWS)} motion hashes passed.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gfx", help="Installed Adafruit GFX library directory")
    parser.add_argument("--update", action="store_true", help="Replace approved baselines")
    args = parser.parse_args()
    gfx_path = find_gfx(args.gfx)
    with tempfile.TemporaryDirectory(prefix="aiscreen-screenshots-") as work:
        build_capture(gfx_path, Path(work))
        verify(Path(work), args.update)
