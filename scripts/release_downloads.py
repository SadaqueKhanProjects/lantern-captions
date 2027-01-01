"""Sync Mac download links and labels after retention. Preview by default."""

import argparse
import re

from scripts import retain_releases as policy

LATEST = f"https://github.com/{policy.REPO}/releases/latest"
BEGIN = "<!-- lantern-downloads -->"
END = "<!-- /lantern-downloads -->"
PLATFORMS = (
    ("Intel", "Intel Mac", "**Processor** says Intel, such as Core i5 or i7"),
    ("AppleSilicon", "Apple silicon Mac", "**Chip** says Apple M1, M2, M3 or another M-series chip"),
)


def notes(body):
    """Replace only our leading block. Never swallow a hand-edited release note."""
    if BEGIN not in body and END not in body:
        return body
    if not body.startswith(BEGIN) or body.count(BEGIN) != 1 or body.count(END) != 1:
        raise ValueError("Unexpected Mac download markers")
    return body.partition(END)[2].lstrip("\r\n")


def presentation(release, latest, available):
    tag = release["tag_name"]
    version = tag[1:]
    title = release["name"]
    build = re.search(r" \(build [0-9]+\)$", title)
    suffix = build[0] if build else ""
    labels = {}
    if available:
        heading = "Intel & Apple silicon Macs"
        assets = {a["name"]: a for a in policy.required(release)}
        lines = [
            "## Download for your Mac",
            "",
            "Open **Apple menu → About This Mac**. Choose one ZIP for macOS Sonoma 14 or later.",
            "",
            "| What you see | Download |",
            "| --- | --- |",
        ]
        for arch, mac, clue in PLATFORMS:
            name = f"Lantern-{version}-{arch}.zip"
            size = round(assets[name]["size"] / 1_000_000)
            url = f"{policy.DOWNLOADS}/{tag}/{name}"
            lines.append(f"| {clue} | **[Download for {mac}]({url})** · ZIP, {size} MB |")
            labels[name] = f"{mac} · Lantern {version} (.zip)"
            labels[name + ".sha256"] = f"SHA-256 checksum · {mac} (.sha256)"
        lines += ["", "The .sha256 files verify downloads. Source code is for developers."]
        if tag != latest:
            lines += ["", f"This is an older version. [Get the latest Mac downloads]({LATEST})."]
    else:
        heading = "Notes only · Intel & Apple silicon Macs"
        lines = [f"**Archived release.** The app downloads for this version have been retired. "
                 f"[Download the latest Lantern for Intel or Apple silicon]({LATEST})."]

    body = f"{BEGIN}\n" + "\n".join(lines) + f"\n{END}\n\n" + notes(release["body"] or "")
    return f"Lantern {version} · {heading}{suffix}", body, labels


def changes(releases, latest):
    kept, _ = policy.select(releases, latest)
    available = {r["id"] for r in kept}
    for release in policy.stable(releases):
        active = release["id"] in available
        if release.get("immutable") or not (release["name"] or "").startswith("Lantern "):
            continue
        # Only retire a managed block once its downloads are actually gone.
        if not active:
            archives = policy.archives(release["tag_name"])
            if BEGIN not in (release["body"] or "") or any(a["name"] in archives for a in release["assets"]):
                continue
        title, body, labels = presentation(release, latest, active)
        if (release["name"], release["body"]) != (title, body):
            yield f"/releases/{int(release['id'])}", dict(name=title, body=body)
        for asset in release["assets"]:
            label = labels.get(asset["name"])
            if label and asset.get("label") != label:
                yield f"/releases/assets/{int(asset['id'])}", dict(label=label)


def run(apply=None):
    releases, latest = policy.inventory()
    if apply is not None and apply != latest:
        raise ValueError("Requested tag does not match the latest Mac release")
    updates = list(changes(releases, latest))
    for path, fields in updates:
        print("Update" if apply else "Preview", path, fields.get("name") or fields.get("label"))
        if apply:
            if "body" in fields:
                current = policy.api(path)
                original = next(r for r in releases if r["id"] == current["id"])
                if any(original[k] != current[k] for k in ("name", "body", "tag_name", "draft", "prerelease")):
                    raise ValueError(f"Release changed during update: {path}")
            changed = policy.api(path, patch=fields)
            if any(changed[key] != value for key, value in fields.items()):
                raise ValueError(f"GitHub did not apply the expected metadata for {path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--apply", metavar="TAG", help="Update metadata only for the current release inventory")
    run(**vars(parser.parse_args()))
