"""Offline accuracy checks with invented captions and no model downloads."""
from contextlib import redirect_stdout
from io import StringIO
from types import SimpleNamespace
import unittest
from unittest.mock import patch

from Tests.evaluate_speech import evaluate
from Tests.video import score


class SpeechScoringTests(unittest.TestCase):
    @patch("engine.worker.phrases", return_value=[SimpleNamespace(samples=b"")])
    @patch("engine.worker.Models")
    def test_english_benchmark_scores_recognition_only(self, models, _phrases):
        for language, text, errors in [
            ("en", "We’re ready.", 0),
            ("zh", "We're ready.", 2),
            ("ko", "We're ready.", 2),
        ]:
            with self.subTest(language=language):
                models.return_value.caption.return_value = dict(sourceLanguage=language, english=text)
                output = StringIO()
                with redirect_stdout(output):
                    evaluate([("We're ready.", "test", 180, b"\x00\x00", True)])
                self.assertIn(f"{errors} edits across 2 reference words", output.getvalue())

    def test_video_scoring_uses_the_reading_for_each_source(self):
        captions = [
            dict(sourceLanguage="ko", chinese="谢谢。", english="Thanks."),
            dict(sourceLanguage="zh", chinese="不客气。", english="You're welcome."),
        ]
        self.assertEqual(score.recognized_text(captions, "zh"), "不客气。")
        self.assertEqual(score.recognized_text(captions, "ko", korean="감사합니다"), "감사합니다")

    def test_partial_audio_block_ends_at_the_last_sample(self):
        worker = SimpleNamespace(BATCH=2, RATE=4)
        raw = bytes(range(6))
        self.assertEqual(list(score.blocks(raw, worker)),
                         [(raw[:4], 0.5, False), (raw[4:], 0.75, True)])
