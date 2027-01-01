"""Verify upgrades of reused development bundles without loading real weights."""
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts import models


class ModelBundleTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name) / "cache"
        self.bundle = Path(temporary.name) / "bundle"
        self.current = self.root / "qingyi" / "model.bin"
        self.current.parent.mkdir(parents=True)
        self.current.write_bytes(b"new")
        self.old = self.bundle / "korean" / "model.bin"
        self.old.parent.mkdir(parents=True)
        self.old.write_bytes(b"old")
        sha = lambda data: hashlib.sha256(data).hexdigest()
        self.enterContext(patch.multiple(
            models, install=lambda path: None, X_ASR_FILES={}, ARGOS_MODELS={},
            HUB_MODELS={"qingyi": ("", {"model.bin": sha(b"new")})},
            RETIRED={"korean/model.bin": sha(b"old")},
        ))

    def test_replaces_verified_previous_assets_only_in_the_bundle(self):
        models.bundle(self.root, self.bundle)
        self.assertFalse(self.old.exists())
        self.assertEqual((self.bundle / "qingyi/model.bin").read_bytes(), b"new")
        with self.assertRaises(ValueError):
            models.bundle(self.root, self.root)
        self.assertEqual(self.current.read_bytes(), b"new")

    def test_bad_new_assets_leave_previous_files_alone(self):
        self.current.write_bytes(b"incomplete")
        with self.assertRaises(ValueError):
            models.bundle(self.root, self.bundle)
        self.assertEqual(self.old.read_bytes(), b"old")

    def test_modified_or_unexpected_assets_block_cleanup(self):
        unknown = self.bundle / "notes"
        unknown.write_text("keep")
        with self.assertRaises(ValueError):
            models.bundle(self.root, self.bundle)
        self.assertTrue(self.old.exists())
        self.assertEqual(unknown.read_text(), "keep")
        unknown.unlink()
        self.old.write_bytes(b"custom")
        with self.assertRaises(ValueError):
            models.bundle(self.root, self.bundle)
        self.assertEqual(self.old.read_bytes(), b"custom")

    def test_never_follow_a_symlink_to_a_previous_model(self):
        self.old.unlink()
        self.old.symlink_to(self.current)
        with self.assertRaises(ValueError):
            models.bundle(self.root, self.bundle)
        self.assertEqual(self.current.read_bytes(), b"new")
