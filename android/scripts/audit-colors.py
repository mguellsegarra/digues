#!/usr/bin/env python3
"""Check exact accent pixels on default-theme PNGs. Requires Pillow in the audit environment."""
from argparse import ArgumentParser
from pathlib import Path
from PIL import Image

ACCENTS = {"light": (169, 48, 154), "dark": (216, 96, 196)}
LEGACY = {(22, 138, 205), (54, 143, 206), (81, 162, 232), (95, 163, 222)}


def check(path, mode, check_legacy):
    with Image.open(path) as image:
        if image.format != "PNG":
            raise ValueError(f"{path} is not a PNG")
        counts = image.convert("RGB").getcolors(image.width * image.height)
        colors = {color: count for count, color in counts}
    accent = colors.get(ACCENTS[mode], 0)
    old = sum(colors.get(color, 0) for color in LEGACY)
    print(f"{mode:5} {path.name}  accent={accent}  blue={old}")
    return accent > 0 and not (check_legacy and old)


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("--light", type=Path, nargs="+", required=True)
    parser.add_argument("--dark", type=Path, nargs="+", required=True)
    parser.add_argument("--reject-blue", action="store_true", help="for controls without photos or custom colors")
    args = parser.parse_args()
    passed = [check(path, mode, args.reject_blue) for mode in ACCENTS for path in getattr(args, mode)]
    if not all(passed):
        raise SystemExit("Some screenshots did not contain the expected accent or used an unexpected color")


if __name__ == "__main__":
    main()
