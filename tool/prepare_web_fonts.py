"""Keep reader fonts in the web bundle without loading them all at startup."""

import json
from pathlib import Path
import sys


def prepare_fonts(assets: Path) -> None:
    manifest = assets / "FontManifest.json"
    fonts = json.loads(manifest.read_text(encoding="utf-8"))
    # Keep this list in sync with BundledReaderFonts.initialFamilies.
    initial_families = {
        "Inter",
        "Merriweather",
        "Roboto",
        "Roboto Mono",
        "MaterialIcons",
        "packages/cupertino_icons/CupertinoIcons",
    }
    eager = []
    lazy = {}
    for family in fonts:
        if family["family"] in initial_families:
            eager.append(family)
        else:
            paths = [font["asset"] for font in family["fonts"]]
            for path in paths:
                if not (assets / path).is_file():
                    raise FileNotFoundError(assets / path)
            lazy[family["family"]] = paths
    if not lazy or not {"Inter", "Merriweather", "MaterialIcons"}.issubset(
        family["family"] for family in eager
    ):
        raise ValueError("Unexpected web font manifest")
    (assets / "ReaderFonts.json").write_text(json.dumps(lazy), encoding="utf-8")
    manifest.write_text(json.dumps(eager), encoding="utf-8")


if __name__ == "__main__":
    prepare_fonts(Path(sys.argv[1]))
