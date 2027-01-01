"""Use synthetic GitHub metadata and a disposable Mac build directory."""

from hashlib import sha256
from io import BytesIO
from itertools import count
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts import retain_releases as policy


LATEST = "v1.16.0"
ids = count(1)


def pair(version, arch):
    name = f"Lantern-{version}-{arch}.zip"
    data = name.encode()
    return {name: data, name + ".sha256": f"{sha256(data).hexdigest()}  {name}\n".encode()}


def asset(name, data):
    return dict(id=next(ids), name=name, size=len(data), state="uploaded",
                digest="sha256:" + sha256(data).hexdigest())


def release(version, **flags):
    assets = [asset(name, data) for arch in ("Intel", "AppleSilicon")
              for name, data in pair(version, arch).items()]
    return dict(id=next(ids), tag_name="v" + version, assets=assets,
                draft=False, prerelease=False, immutable=False) | flags


class RetentionTests(unittest.TestCase):
    def setUp(self):
        self.stable = [release(f"1.{minor}.0") for minor in (16, 15, 14, 13)]

    def test_numeric_order_legacy_filenames_and_unrelated_assets(self):
        old = [asset(name, data) for name, data in pair("1.9", "Intel").items()]
        extra = [asset("notes.txt", b"text"), asset("Lantern-1.16.0-Intel.zip", b"other tag")]
        history = [release("1.9.0", assets=old + extra), *reversed(self.stable)]
        kept, victims = policy.select(history, LATEST)
        self.assertEqual(kept, self.stable[:3])
        self.assertCountEqual(victims, old + self.stable[-1]["assets"])

    def test_skip_unpublished_preview_immutable_and_non_version_releases(self):
        other = [release("2.0.0", draft=True), release("1.18.0", prerelease=True),
                 release("1.12.0", immutable=True), release("nightly"), release("1.11.0", assets=[])]
        kept, victims = policy.select(other + self.stable, LATEST)
        self.assertEqual(kept, self.stable[:3])
        self.assertCountEqual(victims, self.stable[-1]["assets"])

    def test_require_three_complete_versions_and_current_latest(self):
        with self.assertRaises(ValueError):
            policy.select(self.stable[:2], LATEST)
        with self.assertRaises(ValueError):
            policy.select(self.stable, "v1.15.0")
        for index in range(3):
            for missing in (0, 1, 2, 3):
                with self.subTest(index=index, missing=missing), self.assertRaises(ValueError):
                    broken = self.stable[index]["assets"].copy()
                    broken.pop(missing)
                    history = self.stable.copy()
                    history[index] = history[index] | {"assets": broken}
                    policy.select(history, LATEST)
        self.stable[2]["assets"][0]["digest"] = "sha256:bad"
        with self.assertRaises(ValueError):
            policy.select(self.stable, LATEST)

    def test_local_pruning_keeps_both_latest_archives_and_ignores_unsafe_pairs(self):
        with tempfile.TemporaryDirectory() as directory:
            build = Path(directory)

            def write(version, arch="Intel"):
                files = pair(version, arch)
                for name, data in files.items():
                    (build / name).write_bytes(data)
                return [build / name for name in files]

            latest, _ = write("1.16.0")
            write("1.16.0", "AppleSilicon")
            old = write("1.15.0")
            write("1.10.0")  # Unpublished
            self.stable.append(release("1.12.0", assets=[]))
            write("1.12.0")  # Private rebuild after the published files retired
            write("1.15.0", "AppleSilicon")[1].unlink()
            write("1.14.0")[0].write_bytes(b"changed")
            write("1.14.0", "AppleSilicon")[1].write_text("incorrect\n")
            link, _ = write("1.13.0")
            target = link.rename(build / "other.zip")
            link.symlink_to(target)
            _, link = write("1.13.0", "AppleSilicon")
            target = link.rename(build / "other.sha256")
            link.symlink_to(target)
            before = set(build.iterdir())
            self.assertCountEqual(policy.local_files(build, self.stable, LATEST), old)
            self.assertEqual(set(build.iterdir()), before)
            latest.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                policy.local_files(build, self.stable, LATEST)

    def test_only_prune_after_verifying_both_architectures_on_three_versions(self):
        downloads = {}
        for version in ("1.16.0", "1.15.0", "1.14.0"):
            for arch in ("Intel", "AppleSilicon"):
                downloads.update(pair(version, arch))

        def download(url, timeout):
            return BytesIO(downloads[url.rsplit("/", 1)[-1]])

        with (patch.object(policy, "inventory", return_value=(self.stable, LATEST)) as inventory,
              patch.object(policy, "api") as api,
              patch("urllib.request.urlopen", side_effect=download) as fetch,
              patch("builtins.print")):
            policy.run()
            api.assert_not_called()
            fetch.assert_not_called()
            with self.assertRaises(ValueError):
                policy.run(apply="v1.15.0")
            api.assert_not_called()
            policy.run(apply=LATEST)
            self.assertEqual(fetch.call_count, 12)
            ids = [a["id"] for a in self.stable[-1]["assets"]]
            self.assertCountEqual([c.args[0] for c in api.call_args_list],
                                  [f"/releases/assets/{i}" for i in ids])
            self.assertTrue(all(c.kwargs == {"delete": True} for c in api.call_args_list))

            api.reset_mock()
            inventory.side_effect = [(self.stable, LATEST), ([release("1.17.0"), *self.stable], "v1.17.0")]
            with self.assertRaises(ValueError):
                policy.run(apply=LATEST)
            api.assert_not_called()
            inventory.side_effect = None
            downloads["Lantern-1.14.0-Intel.zip"] = b"broken"
            with self.assertRaises(ValueError):
                policy.run(apply=LATEST)
            api.assert_not_called()
