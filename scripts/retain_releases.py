"""Keep three Mac releases online or one locally. Preview unless --apply TAG is given."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import urllib.request

REPO = "SadaqueKhanProjects/lantern-captions"
API = f"https://api.github.com/repos/{REPO}"
DOWNLOADS = f"https://github.com/{REPO}/releases/download"
BUILD = Path(__file__).resolve().parents[1] / ".build"
STABLE = re.compile(r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
KEEP = 3


def api(path, *, delete=False, patch=None):
    headers = {"Accept": "application/vnd.github+json"}
    token = os.environ.get("GH_TOKEN")
    if (delete or patch is not None) and not token:
        raise ValueError("Set GH_TOKEN to change release metadata or assets")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if patch is not None:
        headers["Content-Type"] = "application/json"
        request = urllib.request.Request(API + path, data=json.dumps(patch).encode(), headers=headers, method="PATCH")
    else:
        request = urllib.request.Request(API + path, headers=headers, method="DELETE" if delete else "GET")
    with urllib.request.urlopen(request, timeout=45) as response:
        if not delete:
            return json.load(response)
        if response.status != 204:
            raise ValueError(f"Unexpected response for {path}: {response.status}")


def inventory():
    releases = []
    page = 1
    while True:
        batch = api(f"/releases?per_page=100&page={page}")
        releases.extend(batch)
        if len(batch) < 100:
            return releases, api("/releases/latest")["tag_name"]
        page += 1


def stable(releases):
    numbered = {}
    for release in releases:
        match = STABLE.fullmatch(release["tag_name"])
        if match and not release["draft"] and not release["prerelease"]:
            key = tuple(map(int, match.groups()))
            if key in numbered:
                raise ValueError("Duplicate release in inventory. Refresh before pruning.")
            numbered[key] = release
    return [numbered[key] for key in sorted(numbered, reverse=True)]


def archives(tag):
    return [f"Lantern-{tag[1:]}-{arch}.zip" for arch in ("AppleSilicon", "Intel")]


def older_archives(tag):
    yield from archives(tag)
    # The original Intel packages through 1.11 dropped the patch zero.
    if re.fullmatch(r"v1\.(?:[0-9]|10|11)\.0", tag):
        yield f"Lantern-{tag[1:-2]}-Intel.zip"


def required(release):
    assets = {a["name"]: a for a in release["assets"]}
    tag = release["tag_name"]
    for archive in archives(tag):
        for name in (archive, archive + ".sha256"):
            a = assets.get(name)
            if (not a or a["state"] != "uploaded" or a["size"] <= 0
                    or not re.fullmatch("sha256:[a-f0-9]{64}", a.get("digest") or "")):
                raise ValueError(f"Missing or invalid download for {tag}: {name}")
            yield a


def select(releases, latest):
    ordered = stable(releases)
    if len(ordered) < KEEP or ordered[0]["tag_name"] != latest:
        raise ValueError("Need three stable versions with the highest marked latest")
    kept = ordered[:KEEP]
    protected = {a["id"] for release in kept for a in required(release)}
    victims = []
    for release in ordered[KEEP:]:
        if release.get("immutable"):
            continue
        assets = {a["name"]: a for a in release["assets"]}
        for archive in older_archives(release["tag_name"]):
            for name in (archive, archive + ".sha256"):
                asset = assets.get(name)
                if asset and asset["id"] not in protected and asset["state"] == "uploaded":
                    victims.append(asset)
    return kept, victims


def checksum(data, name):
    digest, filename = data.decode("ascii").split()
    if filename != name or not re.fullmatch("[a-f0-9]{64}", digest):
        raise ValueError(f"Invalid checksum for {name}")
    return digest


def verify_downloads(releases):
    """Stream each public ZIP, without sending credentials to download hosts."""
    for release in releases:
        tag = release["tag_name"]
        assets = {a["name"]: a for a in required(release)}
        for name in archives(tag):
            url = f"{DOWNLOADS}/{tag}/{name}"
            with urllib.request.urlopen(url + ".sha256", timeout=60) as response:
                data = response.read(1024)
            expected = checksum(data, name)
            if ("sha256:" + hashlib.sha256(data).hexdigest() != assets[name + ".sha256"]["digest"]
                    or "sha256:" + expected != assets[name]["digest"]):
                raise ValueError(f"Published checksums disagree for {name}")
            with urllib.request.urlopen(url, timeout=180) as response:
                if hashlib.file_digest(response, "sha256").hexdigest() != expected:
                    raise ValueError(f"Corrupt download: {name}")
            print(f"Verified {name}", flush=True)


def local_files(build, releases, latest):
    """Consider only direct file pairs from known stable tags in this checkout."""
    if build.is_symlink() or not build.is_dir():
        raise ValueError("Expected a local .build directory")
    kept, _ = select(releases, latest)
    for asset in required(kept[0]):
        path = build / asset["name"]
        if path.is_symlink() or not path.is_file():
            raise ValueError(f"Missing regular file: {path.name}")
        with path.open("rb") as stream:
            if "sha256:" + hashlib.file_digest(stream, "sha256").hexdigest() != asset["digest"]:
                raise ValueError(f"Local file differs from GitHub: {path.name}")

    victims = []
    for release in stable(releases)[1:]:
        published = {a["name"]: a.get("digest") for a in release["assets"]}
        for name in older_archives(release["tag_name"]):
            archive = build / name
            sums = build / (name + ".sha256")
            if any(p.is_symlink() or not p.is_file() for p in (archive, sums)):
                continue
            # Preserve private rebuilds and anything we can no longer
            # compare with the published hashes, even under a familiar name.
            if name not in published or sums.name not in published or sums.stat().st_size > 1024:
                continue
            data = sums.read_bytes()
            if published[sums.name] != "sha256:" + hashlib.sha256(data).hexdigest():
                continue
            expected = checksum(data, name)
            if published[name] != "sha256:" + expected:
                continue
            with archive.open("rb") as stream:
                if hashlib.file_digest(stream, "sha256").hexdigest() != expected:
                    continue
            victims.extend((archive, sums))
    return victims


def run(*, local=False, apply=None):
    releases, latest = inventory()
    if apply is not None and apply != latest:
        raise ValueError(f"Requested tag does not match latest ({latest})")
    kept, assets = select(releases, latest)
    if local:
        kept = kept[:1]
        files = local_files(BUILD, releases, latest)
        names = [p.name for p in files]
    else:
        names = [a["name"] for a in assets]
    print("Keep", ", ".join(r["tag_name"] for r in kept))
    print("Local files" if local else "Public assets", len(names))
    for name in names:
        print("  ", name)
    if apply is None:
        print("Preview only")
        return

    verify_downloads(kept)
    # Ignore counters such as download_count. Stop if releases or candidates
    # changed while the public downloads were being checked.
    fresh, current = inventory()
    current_kept, current_assets = select(fresh, current)

    def identity(items):
        return [(a["id"], a["name"], a.get("digest")) for a in items]

    def retained(items):
        return [(r["tag_name"], identity(required(r))) for r in items]

    if (latest != current or retained(kept) != retained(current_kept[:len(kept)])
            or identity(assets) != identity(current_assets)):
        raise ValueError("Release inventory changed. Rerun the preview.")
    if local:
        if files != local_files(BUILD, fresh, latest):
            raise ValueError("Local inventory changed")
        for path in files:
            path.unlink()
    else:
        for asset in assets:
            api(f"/releases/assets/{int(asset['id'])}", delete=True)
    print(f"Removed {len(names)} files")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local", action="store_true", help="Only consider ZIPs and checksums under .build")
    parser.add_argument("--apply", metavar="TAG", help="Verify downloads and prune only if TAG is still latest")
    run(**vars(parser.parse_args()))
