#!/usr/bin/env python3
import argparse
import datetime
import hashlib
import json
import plistlib
import struct
import sys
import zipfile

ICON = "https://sidestore.io/apps-v2.json/apps/sidestore/icon.png"
IGNORED_ENTITLEMENTS = {
    "application-identifier",
    "com.apple.developer.team-identifier",
    "keychain-access-groups",
}


def app_files(ipa):
    names = ipa.namelist()
    app = next(n.split("/")[1] for n in names if n.startswith("Payload/") and n.split("/")[1].endswith(".app"))
    info = plistlib.loads(ipa.read(f"Payload/{app}/Info.plist"))
    binary = ipa.read(f"Payload/{app}/{info['CFBundleExecutable']}")
    return info, binary


def thin_slices(data):
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic in (0xCAFEBABE, 0xCAFEBABF):
        count = struct.unpack_from(">I", data, 4)[0]
        wide = magic == 0xCAFEBABF
        for i in range(count):
            if wide:
                _, _, offset, size = struct.unpack_from(">iiQQ", data, 8 + i * 32)[:4]
            else:
                _, _, offset, size = struct.unpack_from(">iiII", data, 8 + i * 20)[:4]
            yield data[offset:offset + size]
    else:
        yield data


def entitlements(binary):
    for macho in thin_slices(binary):
        ncmds = struct.unpack_from("<I", macho, 16)[0]
        offset = 32
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", macho, offset)
            if cmd == 0x1D:
                sig = struct.unpack_from("<I", macho, offset + 8)[0]
                count = struct.unpack_from(">I", macho, sig + 8)[0]
                for i in range(count):
                    blob = struct.unpack_from(">I", macho, sig + 16 + i * 8)[0]
                    magic, length = struct.unpack_from(">II", macho, sig + blob)
                    if magic == 0xFADE7171:
                        return plistlib.loads(macho[sig + blob + 8:sig + blob + length])
            offset += size
    return {}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--download-url", required=True)
    parser.add_argument("--repo", required=True)
    parser.add_argument("--notes", default="")
    parser.add_argument("--out", required=True)
    args = parser.parse_args()

    raw = open(args.ipa, "rb").read()
    with zipfile.ZipFile(args.ipa) as ipa:
        info, binary = app_files(ipa)

    ents = entitlements(binary)
    ent_names = sorted(k for k in ents if k not in IGNORED_ENTITLEMENTS)
    privacy = sorted(k for k in info if k.endswith("UsageDescription"))

    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    version = info["CFBundleShortVersionString"]
    release = {
        "version": version,
        "buildVersion": info.get("CFBundleVersion"),
        "date": now,
        "localizedDescription": args.notes or f"Build {version}",
        "downloadURL": args.download_url,
        "size": len(raw),
        "sha256": hashlib.sha256(raw).hexdigest(),
        "minOSVersion": info.get("MinimumOSVersion"),
    }
    release = {k: v for k, v in release.items() if v is not None}

    app = {
        "name": "SideStore",
        "bundleIdentifier": info["CFBundleIdentifier"],
        "developerName": "SideStore Team & 3devann-lab",
        "subtitle": "SideStore with WireGuard and SideInstaller features.",
        "localizedDescription": "SideStore built from github.com/" + args.repo + ".",
        "iconURL": ICON,
        "tintColor": "A405FA",
        "screenshotURLs": [],
        "version": release["version"],
        "date": release["date"],
        "downloadURL": release["downloadURL"],
        "size": release["size"],
        "sha256": release["sha256"],
        "releaseChannels": [{"track": "stable", "releases": [release]}],
        "appPermissions": {
            "entitlements": [{"name": n} for n in ent_names],
            "privacy": [{"name": n, "usageDescription": str(info[n])} for n in privacy],
        },
    }

    source = {
        "version": 2,
        "name": "SideStore (" + args.repo.split("/")[-1] + ")",
        "identifier": "com.SideStore.SideStore",
        "sourceURL": f"https://github.com/{args.repo}/releases/latest/download/source.json",
        "website": f"https://github.com/{args.repo}",
        "iconURL": ICON,
        "tintColor": "A405FA",
        "apps": [app],
        "news": [],
    }

    with open(args.out, "w") as f:
        json.dump(source, f, indent=2)
    print(json.dumps(release, indent=2))


if __name__ == "__main__":
    sys.exit(main())
