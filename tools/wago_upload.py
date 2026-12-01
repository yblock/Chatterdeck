"""Uploads a built release zip to Wago Addons (addons.wago.io), for the Wago app.

    python tools/wago_upload.py <version>            upload dist/Chatterdeck-<version>.zip
    python tools/wago_upload.py <version> --dry-run  show what would be sent, send nothing
    python tools/wago_upload.py <version> --beta     (or --alpha) upload as a test release

Needs:
  - the API token: the WAGO_API_TOKEN environment variable, or the file ~/.wago-api-token
    (C:\\Users\\<you>\\.wago-api-token), which holds the token and nothing else. Make it at
    addons.wago.io/account/apikeys. It is kept out of the project folder on purpose.
  - the project's ID: "## X-Wago-ID: <id>" in Chatterdeck/Chatterdeck.toc (shown on the Wago
    developer dashboard).

Sends the zip, its version as the label, the game version (Forever's current patch, from Wago's own
list) and the version's entry from CHANGELOG.md. Same request as the BigWigs packager makes.
"""
import json, os, re, sys, zipfile

import requests

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
TOC = os.path.join(ROOT, "Chatterdeck", "Chatterdeck.toc")
TOKEN_FILE = os.path.join(os.path.expanduser("~"), ".wago-api-token")
if not os.path.exists(TOKEN_FILE) and os.path.exists(TOKEN_FILE + ".txt"):
    TOKEN_FILE += ".txt"  # Notepad adds .txt
API = "https://addons.wago.io/api"


def token():
    t = os.environ.get("WAGO_API_TOKEN", "").strip()
    if not t and os.path.exists(TOKEN_FILE):
        t = open(TOKEN_FILE, encoding="utf-8-sig").read().strip()
    return t


def toc_field(text, name):
    m = re.search(r"^## %s:\s*(\S+)" % re.escape(name), text, re.M)
    return m.group(1) if m else None


def changelog_entry(version):
    s = open(os.path.join(ROOT, "CHANGELOG.md"), encoding="utf-8").read()
    m = re.search(r"^## %s\s*\n(.*?)(?=^## |\Z)" % re.escape(version), s, re.M | re.S)
    if not m:
        sys.exit("no '## %s' entry in CHANGELOG.md" % version)
    return m.group(1).strip()


def forever_patch():
    data = requests.get(API + "/data/game", timeout=30).json()
    live = data.get("live_patches", {}).get("supported_forever_patches")
    if live:
        return live
    patches = data.get("patches", {}).get("forever") or []
    if not patches:
        sys.exit("Wago's game list has no Forever patches: " + API + "/data/game")
    return patches[0]


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    flags = {a for a in sys.argv[1:] if a.startswith("--")}
    if len(args) != 1:
        sys.exit(__doc__)
    version = args[0]
    stability = "alpha" if "--alpha" in flags else "beta" if "--beta" in flags else "stable"
    dry = "--dry-run" in flags

    archive = os.path.join(ROOT, "dist", "Chatterdeck-%s.zip" % version)
    if not os.path.exists(archive):
        sys.exit("no zip: " + archive)
    with zipfile.ZipFile(archive) as z:
        inside = z.read("Chatterdeck/Chatterdeck.toc").decode("utf-8-sig")
    if toc_field(inside, "Version") != version:
        sys.exit("the zip's TOC says version %s, not %s" % (toc_field(inside, "Version"), version))
    if toc_field(inside, "Interface") is None or not toc_field(inside, "Interface").startswith("16"):
        sys.exit("the zip's TOC isn't a Forever TOC (## Interface: 16xxx)")

    project = toc_field(open(TOC, encoding="utf-8-sig").read(), "X-Wago-ID")
    tok = token()
    metadata = {
        "label": version,
        "supported_forever_patches": [forever_patch()],
        "stability": stability,
        "changelog": changelog_entry(version),
    }
    print("zip:      ", archive, "(%d KB)" % (os.path.getsize(archive) // 1024))
    print("project:  ", project or "MISSING (add '## X-Wago-ID: <id>' to Chatterdeck.toc)")
    print("token:    ", "found" if tok else "MISSING (WAGO_API_TOKEN or %s)" % TOKEN_FILE)
    print("metadata: ", json.dumps(metadata, indent=1, ensure_ascii=False))
    if dry:
        print("dry run: nothing sent")
        return 0
    if not project or not tok:
        return 1

    with open(archive, "rb") as f:
        r = requests.post(
            "%s/projects/%s/version" % (API, project),
            headers={"authorization": "Bearer " + tok, "accept": "application/json"},
            files={"metadata": (None, json.dumps(metadata)),
                   "file": (os.path.basename(archive), f, "application/zip")},
            allow_redirects=False, timeout=300)
    if r.status_code in (200, 201):
        print("uploaded: https://addons.wago.io/addons/%s" % project)
        return 0
    reason = {302: "redirected: the token was probably not accepted", 403: "forbidden: check the token",
              404: "no Wago project with ID %s" % project}.get(r.status_code, "")
    print("upload failed: HTTP %d %s" % (r.status_code, reason))
    if r.status_code not in (302,) and r.text:
        print(r.text[:2000])
    return 1


if __name__ == "__main__":
    sys.exit(main())
