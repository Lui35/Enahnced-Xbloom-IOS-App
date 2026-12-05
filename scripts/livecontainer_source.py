"""Generate LiveContainer's AltStore-style feed from a published IPA release."""

import argparse
import json
import plistlib
import zipfile
from pathlib import Path


def make_source(ipa, release, repository):
    asset = next(a for a in release["assets"] if a["name"] == ipa.name)
    if asset["size"] != ipa.stat().st_size:
        raise ValueError("Published IPA size does not match the local IPA")
    with zipfile.ZipFile(ipa) as archive:
        # Only the main app, never an embedded extension's Info.plist.
        infos = [n for n in archive.namelist()
                 if n.startswith("Payload/") and n.count("/") == 2
                 and n.endswith(".app/Info.plist")]
        if len(infos) != 1:
            raise ValueError("Expected exactly one main app in the IPA")
        info = plistlib.loads(archive.read(infos[0]))

    website = f"https://github.com/{repository}"
    source_url = f"{website}/releases/download/livecontainer-source/apps.json"
    icon_url = f"{website}/releases/download/livecontainer-source/icon.png"
    build = str(info["CFBundleVersion"])
    version = {
        "version": info["CFBundleShortVersionString"],
        "buildVersion": build,
        # LiveContainer reads buildNumber; AltStore uses buildVersion.
        "buildNumber": build,
        "date": release["published_at"],
        "localizedDescription": release.get("body") or release["name"],
        "downloadURL": asset["browser_download_url"],
        "size": asset["size"],
        "minOSVersion": info["MinimumOSVersion"],
    }
    return {
        "name": "xBloom Native",
        "identifier": f"{info['CFBundleIdentifier']}.source",
        "sourceURL": source_url,
        "website": website,
        "iconURL": icon_url,
        "apps": [{
            "name": info.get("CFBundleDisplayName", "xBloom"),
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": repository.split("/")[0],
            "localizedDescription": "Unofficial iPhone companion for xBloom Studio. "
                                    "Recipes, bean inventory and Bluetooth machine tools.",
            "iconURL": icon_url,
            "versions": [version],
        }],
        "news": [],
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ipa", type=Path, required=True)
    parser.add_argument("--release", type=Path, required=True)
    parser.add_argument("--repository", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    source = make_source(args.ipa, json.loads(args.release.read_text()), args.repository)
    args.output.write_text(json.dumps(source, indent=2) + "\n")
