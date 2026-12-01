"""Builds dist/Chatterdeck-<version>.zip for addon sites (CurseForge): just
the Chatterdeck addon folder, forward-slash paths, version from the TOC.
Refuses to overwrite an existing zip: a released version is never rebuilt.

    python tools/build_zip.py
"""
import hashlib
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ADDON = ROOT / "Chatterdeck"
version = re.search(r"^## Version:\s*(\S+)", (ADDON / "Chatterdeck.toc").read_text(), re.M).group(1)
out = ROOT / "dist" / f"Chatterdeck-{version}.zip"
if out.exists():
    sys.exit(f"{out.name} already exists; bump the version in Chatterdeck.toc first")
out.parent.mkdir(exist_ok=True)
files = sorted(p for p in ADDON.rglob("*") if p.is_file())
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for p in files:
        z.write(p, "Chatterdeck/" + p.relative_to(ADDON).as_posix())
with zipfile.ZipFile(out) as z:
    for p in files:
        name = "Chatterdeck/" + p.relative_to(ADDON).as_posix()
        assert hashlib.sha256(z.read(name)).digest() == hashlib.sha256(p.read_bytes()).digest(), name
print(f"wrote {out.relative_to(ROOT)} ({len(files)} files, checked)")
