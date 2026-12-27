"""Run from the repository root with python3 -m unittest Tests.test_dictionary."""

import hashlib
import io
import sqlite3
import tempfile
import unittest
from contextlib import closing
from pathlib import Path
from unittest.mock import patch

from scripts import dictionary


class DictionaryTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        Path(".build").mkdir(exist_ok=True)

    def test_mark_placement_and_neutral_tone(self):
        examples = {
            "Bei3 Jing1": "běi jīng",
            "xie4 xie5": "xiè xie",
            "liu2 shui3": "liú shuǐ",
            "nu:3 er2": "nǚ ér",
            "lu:e4": "lüè",
            "dou1": "dōu",
            "na3 r5": "nǎr",
            "yi1 hui4 r5": "yī huìr",
            "xx5": "",
        }
        for raw, expected in examples.items():
            with self.subTest(reading=raw):
                self.assertEqual(dictionary.tone_marks(raw), expected)

    def test_simplified_readings_prioritise_speech_and_preserve_alternatives(self):
        rows = list(dictionary.entries([
            "# export metadata",
            "行 行 [hang2] /trade/",
            "行 行 [xing2] /to walk; to go/",
            "行 行 [xing2] /to walk/all right/",
            "行 行 [Xing2] /surname Xing/",
            "行 行 [xing4] /(literary) variant of 形[xing2]/",
            "銀行 银行 [yin2 hang2] /bank/CL:家[jia1]/see also 銀|银[yin2]/",
        ]))
        self.assertEqual(rows, [
            ("行", "xíng", "to walk / to go / all right"),
            ("行", "háng", "trade"),
            ("银行", "yín háng", "bank"),
        ])

    def test_clean_metadata_without_losing_particles_or_names(self):
        rows = list(dictionary.entries([
            "咖啡 咖啡 [ka1 fei1] /(loanword) coffee (CL:杯[bei1])/",
            "了 了 [le5] /(completed action marker)/",
            "中國 中国 [Zhong1 guo2] /China/",
            "大學 大学 [Da4 xue2] /title of a book/",
            "大學 大学 [da4 xue2] /university/",
            "一點兒 一点儿 [yi1 dian3 r5] /erhua variant of 一點|一点[yi1 dian3]/",
            "一點 一点 [yi1 dian3] /a bit/",
        ]))
        self.assertIn(("咖啡", "kā fēi", "coffee"), rows)
        self.assertIn(("了", "le", "completed action marker"), rows)
        self.assertIn(("中国", "zhōng guó", "China"), rows)
        self.assertIn(("大学", "dà xué", "university"), rows)
        self.assertNotIn(("大学", "dà xué", "title of a book"), rows)
        self.assertIn(("一点儿", "yī diǎnr", "a bit"), rows)

    def test_verify_download_and_reuse_cache_offline(self):
        data = b"test snapshot"
        with tempfile.TemporaryDirectory(dir=".build") as tmp, \
                patch.object(dictionary, "DIGEST", hashlib.sha256(data).hexdigest()), \
                patch.object(dictionary, "urlopen", return_value=io.BytesIO(data)) as download:
            cache = Path(tmp) / "source"
            self.assertEqual(dictionary.snapshot(cache), data)
            self.assertEqual(dictionary.snapshot(cache), data)
            download.assert_called_once()

    def test_bad_source_cannot_replace_existing_database(self):
        with tempfile.TemporaryDirectory(dir=".build") as tmp, \
                patch.object(dictionary, "urlopen", return_value=io.BytesIO(b"unverified")):
            target = Path(tmp) / "Dictionary.sqlite3"
            target.write_bytes(b"original")
            with self.assertRaisesRegex(ValueError, "checksum"):
                dictionary.build(target, Path(tmp) / "source")
            self.assertEqual(target.read_bytes(), b"original")

    @unittest.skipUnless(dictionary.CACHE.is_file(), "Build the pinned dictionary to run this offline integration test")
    def test_build_offline_and_query_index(self):
        with tempfile.TemporaryDirectory(dir=".build") as tmp, \
                patch.object(dictionary, "urlopen", side_effect=AssertionError("unexpected network request")):
            path = Path(tmp) / "Dictionary.sqlite3"
            self.assertGreater(dictionary.build(path), 100_000)
            with closing(sqlite3.connect(path)) as db:
                self.assertEqual(db.execute("PRAGMA quick_check").fetchone(), ("ok",))
                sql = "SELECT pinyin, gloss FROM entries WHERE word = ? ORDER BY rowid"
                self.assertEqual(db.execute(sql, ("音乐",)).fetchone(), ("yīn yuè", "music"))
                plan = db.execute("EXPLAIN QUERY PLAN " + sql, ("银行",)).fetchone()[-1]
                self.assertIn("entries_word", plan)
