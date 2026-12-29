"""Read, bump and check Lantern releases using the Mac bundle as the source of truth."""

import argparse
from pathlib import Path
import plistlib
import re
import subprocess
from typing import NamedTuple


ROOT = Path(__file__).resolve().parents[1]
INFO = ROOT / "Resources/Info.plist"
NUMBER = "CFBundleShortVersionString"
BUILD = "CFBundleVersion"
ARCHIVES = {"x86_64": "Intel", "arm64": "AppleSilicon"}
PARTS = ("major", "minor", "patch")


class Version(NamedTuple):
    number: str
    build: int

    @property
    def tag(self):
        return f"v{self.number}"

    @property
    def archive(self):
        return self.archive_for("x86_64")

    def archive_for(self, arch):
        return f"Lantern-{self.number}-{ARCHIVES[arch]}.zip"

    def bumped(self, part):
        values = list(map(int, self.number.split(".")))
        index = PARTS.index(part)
        values[index] += 1
        for i in range(index + 1, len(values)):
            values[i] = 0
        return Version(".".join(map(str, values)), self.build + 1)


def parse(info, *, legacy=False):
    number = info.get(NUMBER)
    build = info.get(BUILD)
    # Through v1.11.0 the app omitted the trailing zero present in Git tags.
    if legacy and isinstance(number, str) and number.count(".") == 1:
        number += ".0"
    parts = number.split(".") if isinstance(number, str) else []
    if len(parts) != 3 or not all(re.fullmatch(r"0|[1-9][0-9]*", part) for part in parts):
        raise ValueError(f"{NUMBER} must be major.minor.patch without leading zeroes")
    if not isinstance(build, str) or not re.fullmatch(r"[1-9][0-9]*", build):
        raise ValueError(f"{BUILD} must be a positive decimal string")
    return Version(number, int(build))


def read(path=INFO):
    return parse(plistlib.loads(path.read_bytes()))


def bump(part, path=INFO):
    info = plistlib.loads(path.read_bytes())
    updated = parse(info, legacy=True).bumped(part)
    info[NUMBER], info[BUILD] = updated.number, str(updated.build)
    path.write_bytes(plistlib.dumps(info, sort_keys=False))
    return updated


def check(version, *, base=None, tag=None, app=None):
    # Ordinary PRs leave both fields alone. A release advances them together.
    if base and (version != base or tag is not None):
        if version not in [base.bumped(part) for part in PARTS]:
            raise ValueError(f"Expected one release bump from {base.number} (build {base.build})")
    if tag is not None and tag != version.tag:
        raise ValueError(f"Expected tag {version.tag}, got {tag}")
    if app is not None and read(app / "Contents/Info.plist") != version:
        raise ValueError(f"{app} does not match {version.number} (build {version.build})")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("tag", help="print the Git tag")
    archive = commands.add_parser("archive", help="print the portable ZIP filename")
    archive.add_argument("--arch", choices=ARCHIVES, default="x86_64")
    commands.add_parser("bump", help="advance the version and build in Info.plist").add_argument("part", choices=PARTS)
    verify = commands.add_parser("check", help="validate the source and optional release inputs")
    verify.add_argument("--base", help="Git revision to compare against")
    verify.add_argument("--tag", help="expected release tag")
    verify.add_argument("--app", type=Path, help="built Lantern.app")
    args = parser.parse_args()
    try:
        if args.command == "bump":
            version = bump(args.part)
        else:
            version = read()
            if args.command in ("tag", "archive"):
                print(version.tag if args.command == "tag" else version.archive_for(args.arch))
                return
            base = None
            if args.base:
                source = f"{args.base}:{INFO.relative_to(ROOT)}"
                data = subprocess.check_output(["git", "show", "--end-of-options", source], cwd=ROOT)
                base = parse(plistlib.loads(data), legacy=True)
            check(version, base=base, tag=args.tag, app=args.app)
        print(f"Lantern {version.number} (build {version.build})")
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Version check failed: {error}\n")


if __name__ == "__main__":
    main()
