"""Exercise the public download selector without calling GitHub."""

import unittest
from unittest.mock import patch

from scripts import release_downloads as downloads
from Tests.test_retention import LATEST, release


def example(number):
    return release(number, name=f"Lantern {number} for Mac (build 21)", body="## Changes\n\nKeep these notes.")


class DownloadTests(unittest.TestCase):
    def setUp(self):
        self.live = [example(f"1.{n}.0") for n in (16, 15, 14)]

    def test_architectures_labels_and_versions_match_real_filenames(self):
        changes = dict(downloads.changes(self.live, LATEST))
        for item in self.live:
            meta = changes[f"/releases/{item['id']}"]
            self.assertIn("Intel & Apple silicon Macs (build 21)", meta["name"])
            self.assertTrue(meta["body"].endswith(item["body"]))
            self.assertEqual(downloads.LATEST in meta["body"], item["tag_name"] != LATEST)
            for a in item["assets"]:
                label = changes[f"/releases/assets/{a['id']}"]
                self.assertEqual(list(label), ["label"])
                mac = "Intel Mac" if "-Intel.zip" in a["name"] else "Apple silicon Mac"
                self.assertIn(mac, label["label"])
                if a["name"].endswith(".zip"):
                    url = f"{downloads.policy.DOWNLOADS}/{item['tag_name']}/{a['name']}"
                    self.assertIn(f"[Download for {mac}]({url})", meta["body"])
                else:
                    self.assertIn("checksum", label["label"])
                    self.assertNotIn(a["name"], meta["body"])

    def test_second_pass_is_empty_and_retired_links_disappear_only_after_pruning(self):
        for item in self.live:
            title, body, labels = downloads.presentation(item, LATEST, True)
            item.update(name=title, body=body)
            for a in item["assets"]:
                a["label"] = labels[a["name"]]
        self.assertEqual(list(downloads.changes(self.live, LATEST)), [])
        old = self.live[-1]
        new = [example("1.17.0"), *self.live]
        key = f"/releases/{old['id']}"
        self.assertNotIn(key, dict(downloads.changes(new, "v1.17.0")))
        old["assets"] = [dict(name="credits.txt")]
        retired = dict(downloads.changes(new, "v1.17.0"))[key]
        self.assertIn("Notes only", retired["name"])
        self.assertIn(downloads.LATEST, retired["body"])
        self.assertNotIn(".zip", retired["body"])
        self.assertEqual(downloads.notes(retired["body"]), "## Changes\n\nKeep these notes.")

    def test_skip_previews_unmanaged_history_and_unrelated_assets(self):
        extra = dict(name="credits.txt", id=12345)
        self.live[0]["assets"].append(extra)
        history = [*self.live, example("1.13.0"), example("1.18.0") | dict(prerelease=True),
                   example("1.19.0") | dict(draft=True), example("1.12.0") | dict(immutable=True)]
        self.assertEqual(len(list(downloads.changes(history, LATEST))), 15)
        with self.assertRaises(ValueError):
            downloads.notes(downloads.BEGIN + "incomplete")

    def test_preview_wrong_tag_and_concurrent_edits_cannot_write(self):
        with (patch.object(downloads.policy, "inventory", return_value=(self.live, LATEST)),
              patch.object(downloads.policy, "api") as api, patch("builtins.print")):
            downloads.run()
            with self.assertRaises(ValueError):
                downloads.run("v1.10.0")
            api.assert_not_called()
            api.return_value = self.live[0] | dict(body="New notes")
            with self.assertRaisesRegex(ValueError, "changed"):
                downloads.run(LATEST)
            api.assert_called_once_with(f"/releases/{self.live[0]['id']}")
