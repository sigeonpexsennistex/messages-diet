#!/usr/bin/env python3
"""Builds the styled Messages Diet DMG (background + icon positions) with dmgbuild.

    python3 scripts/build_dmg.py STAGE_DIR OUTPUT.dmg

`dmgbuild` is a Python package (pip install dmgbuild). This project has it in
.build/pydmg for local builds.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("stage", help="folder with Messages Diet.app, the installer and Read Me")
    parser.add_argument("output", help="output .dmg path")
    args = parser.parse_args()

    sys.path.insert(0, os.path.join(ROOT, ".build", "pydmg"))
    try:
        from dmgbuild import build_dmg
    except ImportError:
        sys.exit("dmgbuild not found. Run: python3 -m pip install dmgbuild")

    stage = os.path.abspath(args.stage)
    out = os.path.abspath(args.output)
    if os.path.exists(out):
        os.unlink(out)

    background = os.path.join(ROOT, "Resources", "DMG-Background.png")
    settings = {
        "volume_name": "Messages Diet",
        "format": "UDZO",
        "files": [
            (os.path.join(stage, "Messages Diet.app"), "Messages Diet.app"),
            (os.path.join(stage, "Install Messages Diet.command"), "Install Messages Diet.command"),
            (os.path.join(stage, "READ ME FIRST.txt"), "READ ME FIRST.txt"),
        ],
        "symlinks": {},
        "background": background,
        # Only the installer is visible in the DMG window.
        "hide": ["Messages Diet.app", "READ ME FIRST.txt"],
        "icon_locations": {
            "Install Messages Diet.command": (345, 240),
        },
        "window_rect": ((220, 140), (690, 470)),
        "icon_size": 88.0,
        "text_size": 13.0,
        "show_status_bar": False,
        "show_tab_view": False,
        "show_toolbar": False,
        "show_pathbar": False,
        "show_sidebar": False,
        "default_view": "icon-view",
        "include_icon_view_settings": True,
        "include_list_view_settings": False,
        "arrange_by": "none",
    }

    build_dmg(out, "Messages Diet", settings=settings, lookForHiDPI=True)
    print("wrote", out)


if __name__ == "__main__":
    main()
