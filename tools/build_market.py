#!/usr/bin/env python3
"""Package the Market fork with its own WoW addon folder and SavedVariables."""

import argparse
import re
import shutil
import tempfile
import zipfile
from pathlib import Path

from forever_tools.embed import pinned_version, transform

ROOT = Path(__file__).resolve().parents[1]
FOLDER = "SkillUpForeverMarket"
VERSION = "0.1.1"


def build(core: Path, destination: Path) -> Path:
    destination.mkdir(parents=True, exist_ok=True)
    archive = destination / f"{FOLDER}-{VERSION}.zip"
    with (
        tempfile.TemporaryDirectory(prefix="skillup-market-build-") as tmp,
        tempfile.TemporaryDirectory(prefix=".skillup-market-zip-", dir=destination) as zip_dir,
    ):
        staging = Path(tmp)
        addon = staging / FOLDER
        addon.mkdir()
        for folder in ("Core", "Data", "Integrations", "Locales", "UI", "media"):
            shutil.copytree(
                ROOT / folder,
                addon / folder,
                ignore=shutil.ignore_patterns("phrases.txt", "README.md", "icon.svg", "icon-400.png"),
            )
        for name in ("LICENSE", "README.md", "THIRD_PARTY.md"):
            shutil.copyfile(ROOT / name, addon / name)
        toc = addon / f"{FOLDER}.toc"
        shutil.copyfile(ROOT / "SkillUpForever.toc", toc)
        for path in addon.rglob("*"):
            if path.suffix in {".lua", ".xml", ".toc"}:
                content = path.read_bytes()
                content = (
                    content.replace(b"SkillUpForever", FOLDER.encode())
                    .replace(b'ns.TITLE = "SkillUp Forever"', b'ns.TITLE = "SkillUp Forever Market"')
                    .replace(b"SKILLUPFOREVER", FOLDER.upper().encode())
                    .replace(b"/skillup", b"/sumarket")
                    .replace(b"/sumarket-forever", b"/skillup-forever")
                )
                path.write_bytes(content)
        toc.write_text(
            re.sub(r"^## Version: .+$", f"## Version: {VERSION}", toc.read_text(), flags=re.MULTILINE),
            encoding="utf-8",
        )
        transform(addon, core, pinned_version(ROOT))
        temp_zip = Path(zip_dir) / archive.name
        with zipfile.ZipFile(temp_zip, "w", compression=zipfile.ZIP_DEFLATED) as package:
            for path in sorted(addon.rglob("*")):
                if path.is_file():
                    package.write(path, path.relative_to(staging))
        temp_zip.replace(archive)
    return archive


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--core", required=True, type=Path, help="checkout of the ForeverCore tag in tools/forever-core.txt"
    )
    parser.add_argument("--output", type=Path, default=ROOT / ".release")
    args = parser.parse_args()
    print(build(args.core.resolve(), args.output.resolve()))
