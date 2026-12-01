# Releasing Chatterdeck

A version is released only when it is on **every** platform below, with the
same zip and the same changelog. Never upload a version to one place and not
the others.

| Platform | Where | ID |
|---|---|---|
| GitHub | github.com/yblock/Chatterdeck (releases, and `main` for the installer) | yblock/Chatterdeck |
| GitHub container registry | ghcr.io/yblock/chatterdeck (the voice service) | built by Actions |
| CurseForge | authors.curseforge.com/#/projects/1845491 | 1845491 |
| Wago Addons | addons.wago.io/addons/chatterdeck | EGPaM5N1 (`## X-Wago-ID` in the TOC) |

## Steps

1. **Version:** bump `## Version` in `Chatterdeck/Chatterdeck.toc`. Never
   reuse a version that was ever uploaded anywhere.
2. **Changelog:** add a `## <version>` entry at the top of `CHANGELOG.md`.
   GitHub, CurseForge and Wago all show this entry.
3. **Check:** `python tools/check_lua.py`, `python tools/test_signals.py`,
   `python tools/test_matcher.py "<game>/_forever_"`; after service changes,
   `bash tools/test_clips_on_deck.sh deck@<deck>` once the new image is out.
4. **Build the zip:** `python tools/build_zip.py` writes
   `dist/Chatterdeck-<version>.zip`. It refuses to overwrite.
5. **GitHub:** commit (author yblock only), `git tag -a v<version>`, push
   `main` and the tag, then
   `gh release create v<version> --title "Chatterdeck <version>" --latest`
   with `installer/Chatterdeck-Installer.desktop`,
   `installer/Chatterdeck-Uninstaller.desktop` and the zip, notes from the
   changelog entry. If `service/` changed, wait for the "Voice service image"
   workflow to finish before telling anyone to update: the installer pulls
   `ghcr.io/yblock/chatterdeck:latest`.
6. **CurseForge:** Files > Add File: the zip, game version **1.60.1 (WoW
   Forever)**, Release, the changelog entry.
7. **Wago Addons:** `python -X utf8 tools/wago_upload.py <version>`
   (`--dry-run` first if unsure). The token is in `~/.wago-api-token.txt`.
8. **Check all:** the release on GitHub, the file on CurseForge's Files tab,
   and addons.wago.io/addons/chatterdeck/versions.
9. **Page text:** if a feature was added, changed or removed, update
   `README.md`, `CURSEFORGE.md`, and the descriptions on CurseForge and Wago
   (Wago takes `CURSEFORGE.md`'s description as Markdown, `###` as `##`).
   New screenshots: `/chatter demo` views, `tools/make_collage.py`.
